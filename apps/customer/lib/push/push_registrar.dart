// Copiato da apps/admin/lib/push/push_registrar.dart (piano Fase 2, D1); adattato:
// app = 'customer', avvio per QUALUNQUE utente registrato (id utente, non profilo staff).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'push_error.dart';
import 'push_token_source.dart';

abstract class PushBackend {
  Future<void> register({required String token, required String platform, required String app});
  Future<void> unregister(String token);

  /// Notifica di prova ai soli telefoni dell'utente collegato (`send_test_push`, 0031).
  Future<void> sendTest();
}

/// Esito dell'ultimo tentativo di registrazione (schermata «Stato notifiche»). Mai il token.
enum PushAttemptResult {
  registered,

  /// Il telefono non ha restituito nessun token.
  tokenMissing,

  /// Lettura del token fallita (Firebase, Google Play Services, rete, timeout).
  tokenError,

  /// Token letto ma `register_push_token` fallita.
  serverError,
}

class PushAttempt {
  const PushAttempt(this.result, this.at, {this.errorCode});

  final PushAttemptResult result;
  final DateTime at;
  final String? errorCode;
}

class SupabasePushBackend implements PushBackend {
  SupabasePushBackend(this._client);

  final SupabaseClient _client;

  @override
  Future<void> register({
    required String token,
    required String platform,
    required String app,
  }) async {
    await _client.rpc('register_push_token', params: {
      'p_token': token,
      'p_platform': platform,
      'p_app': app,
      'p_marketing_consent': null,
    });
  }

  @override
  Future<void> unregister(String token) async {
    await _client.rpc('unregister_push_token', params: {'p_token': token});
  }

  @override
  Future<void> sendTest() async {
    await _client.rpc('send_test_push');
  }
}

/// Registra il token del telefono per l'utente che ha fatto accesso (`app = 'customer'`,
/// consenso marketing sempre `null`: il consenso passa solo da `set_marketing_consent`, D8).
/// Gli errori non bloccano mai l'app e il token non viene mai scritto nei log.
///
/// `unregister_push_token` richiede la sessione dell'utente e cancella solo i token di
/// `auth.uid()`: va chiamato PRIMA di `signOut` (vedi `signOutWithPushCleanup`), così il
/// telefono smette di ricevere le notifiche di chi esce. Se fallisce (rete, timeout) o se la
/// sessione è già finita (scadenza, uscita remota) il token resta legato all'ultimo utente
/// finché la prossima `register_push_token` sul dispositivo ne sposta la proprietà; lo stato
/// locale viene comunque azzerato. Anche `start` è limitato dal timeout.
///
/// **Ritenti:** se la lettura del token o `register_push_token` falliscono si ritenta dopo
/// [retryDelays] (30 s, 2 min, 10 min, 10 min: [maxAttempts] tentativi in tutto) finché resta
/// collegato lo stesso utente. `unregister`, il cambio utente e `dispose` annullano il
/// ritento; un rinnovo del token riparte da capo; un successo azzera lo stato. Finché la
/// registrazione manca, [retryIfNeeded] (app in primo piano, permesso concesso) riprova subito
/// senza aspettare l'attesa in corso: con l'app in background i timer sono fermi.
///
/// La lettura del token ha un tempo più lungo ([tokenTimeout]): al primo avvio Firebase deve
/// registrare l'installazione e su rete mobile può superare i 5 s.
class PushRegistrar {
  PushRegistrar({
    required this.backend,
    required this.source,
    void Function(String message)? log,
    this.timeout = const Duration(seconds: 5),
    this.tokenTimeout = const Duration(seconds: 20),
    this._clock = DateTime.now,
    Timer Function(Duration delay, void Function() callback)? timer,
  })  : _log = log ?? ((m) => debugPrint(m)),
        _timer = timer ?? Timer.new;

  static const app = 'customer';

  /// Attese prima del 2°, 3°, 4° e 5° tentativo.
  static const retryDelays = [
    Duration(seconds: 30),
    Duration(minutes: 2),
    Duration(minutes: 10),
    Duration(minutes: 10),
  ];
  static const maxAttempts = 5;

  final PushBackend backend;
  final PushTokenSource source;
  final Duration timeout;
  final Duration tokenTimeout;
  final DateTime Function() _clock;

  /// Ultimo tentativo concluso (null = nessuno, o utente uscito).
  final ValueNotifier<PushAttempt?> lastAttempt = ValueNotifier(null);
  final void Function(String message) _log;
  final Timer Function(Duration delay, void Function() callback) _timer;

  String? _startedFor;
  String? _lastToken;
  // Registrazione in corso: serve a `unregister` per non lasciare un token
  // registrato dopo l'uscita.
  Future<bool>? _inFlight;
  String? _inFlightToken;
  StreamSubscription<String>? _refreshSub;
  int _generation = 0;
  // Ritento: ogni nuovo lavoro (avvio, rinnovo) incrementa [_retrySeq], così un
  // tentativo vecchio ancora in volo non ripianifica nulla.
  Timer? _retryTimer;
  int _retrySeq = 0;
  Future<bool>? _running;

  /// Avvia la registrazione per [userId] (qualunque utente registrato). Idempotente per lo
  /// stesso utente.
  Future<void> start(String userId) async {
    if (userId.isEmpty) return;
    if (_startedFor == userId) return;
    _startedFor = userId;
    final generation = ++_generation;
    _running = null;
    _lastToken = null;
    lastAttempt.value = null;
    _cancelRefresh();
    _cancelRetry();
    try {
      _refreshSub = source.onTokenRefresh().listen(
        (token) => unawaited(_withRetry(generation, () => _register(token, generation))),
        onError: (Object e) => _log('Token push: errore sul rinnovo (${e.runtimeType})'),
      );
    } catch (e) {
      _log('Token push: rinnovo non disponibile (${e.runtimeType})');
    }
    await _withRetry(generation, () => _readAndRegister(generation));
  }

  void _record(int generation, PushAttemptResult result, {String? errorCode}) {
    if (generation == _generation) lastAttempt.value = PushAttempt(result, _clock(), errorCode: errorCode);
  }

  /// true = fatto (anche senza push su questa piattaforma); false = da ritentare.
  Future<bool> _readAndRegister(int generation) async {
    String? token;
    try {
      token = await source.currentToken().timeout(tokenTimeout);
    } catch (e) {
      _log('Token push: lettura non riuscita (${pushErrorCode(e)})');
      _record(generation, PushAttemptResult.tokenError, errorCode: pushErrorCode(e));
      return false;
    }
    if (token == null || token.isEmpty) {
      _record(generation, PushAttemptResult.tokenMissing);
      return source.platform == 'web'; // web o Firebase assente: niente da ritentare
    }
    return _register(token, generation);
  }

  Future<void> _withRetry(int generation, Future<bool> Function() job) {
    if (generation != _generation) return Future.value();
    _cancelRetry();
    final seq = ++_retrySeq;
    return _attempt(generation, seq, 1, job);
  }

  Future<void> _attempt(int generation, int seq, int attempt, Future<bool> Function() job) async {
    final running = job();
    _running = running;
    final ok = await running;
    if (identical(_running, running)) _running = null;
    if (ok || generation != _generation || seq != _retrySeq) return;
    if (attempt >= maxAttempts) {
      _log('Token push: registrazione abbandonata dopo $maxAttempts tentativi');
      return;
    }
    final delay = retryDelays[attempt - 1];
    _log('Token push: nuovo tentativo tra ${delay.inSeconds} s');
    _retryTimer = _timer(delay, () {
      _retryTimer = null;
      if (generation != _generation || seq != _retrySeq) return;
      unawaited(_attempt(generation, seq, attempt + 1, job));
    });
  }

  /// Riprova subito se il token non è ancora registrato (app di nuovo in primo piano, permesso
  /// appena concesso), anche con un ritento in programma o dopo la rinuncia: tentativi azzerati.
  /// Nessun effetto se è registrato, se un tentativo è in corso, prima di `start` o dopo
  /// `unregister`. Non lancia mai.
  Future<void> retryIfNeeded() async {
    if (_lastToken != null || _running != null || _startedFor == null) return;
    final generation = _generation;
    _log('Token push: nuovo tentativo');
    await _withRetry(generation, () => _readAndRegister(generation));
  }

  /// «Riprova registrazione ora»: rilegge il token e lo registra anche se risulta già
  /// registrato (la riga può mancare sul server). Un tentativo in corso si attende. Non lancia mai.
  Future<void> registerNow(String userId) async {
    if (_startedFor != userId) return start(userId);
    final running = _running;
    if (running != null) {
      await running;
      return;
    }
    final generation = _generation;
    await _withRetry(generation, () => _readAndRegister(generation));
  }

  void _cancelRetry() {
    _retrySeq++;
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  Future<bool> _register(String token, int generation) {
    if (token.isEmpty || generation != _generation) return Future.value(false);
    final future = _doRegister(token, generation);
    _inFlight = future;
    _inFlightToken = token;
    return future;
  }

  Future<bool> _doRegister(String token, int generation) async {
    try {
      await backend
          .register(token: token, platform: source.platform, app: app)
          .timeout(timeout);
      // Se nel frattempo c'è stato un unregister, il risultato tardivo non
      // lascia stato (l'unregister stesso cancella questo token).
      if (generation == _generation) _lastToken = token;
      _record(generation, PushAttemptResult.registered);
      return true;
    } catch (e) {
      _log('Token push: registrazione non riuscita (${pushErrorCode(e)})');
      _record(generation, PushAttemptResult.serverError, errorCode: pushErrorCode(e));
      return false;
    }
  }

  /// Da chiamare PRIMA di `signOut`: il telefono smette di ricevere le notifiche dell'utente.
  /// Annulla l'ultimo token registrato, quello di una registrazione in corso (attesa) o, se
  /// nessuno è noto, il token attuale del telefono. Limitato dal [timeout]; non lancia mai.
  Future<void> unregister() async {
    final inFlight = _inFlight;
    final inFlightToken = _inFlightToken;
    final generation = ++_generation;
    _startedFor = null;
    _running = null;
    lastAttempt.value = null;
    _cancelRefresh();
    _cancelRetry();
    final lastToken = _lastToken;
    _lastToken = null;
    _inFlight = null;
    _inFlightToken = null;
    try {
      await _unregisterTokens(generation, inFlight, inFlightToken, lastToken).timeout(timeout);
    } on TimeoutException {
      _log('Token push: cancellazione scaduta');
    } catch (e) {
      _log('Token push: cancellazione non riuscita (${e.runtimeType})');
    }
  }

  /// Ferma la registrazione SOLO in locale, senza alcuna chiamata al server: annulla rinnovi,
  /// ritenti e il risultato di una registrazione in corso. Serve all'eliminazione dell'account
  /// (la cascata di `auth.users` toglie già i token): annullare il token prima della RPC, se
  /// poi questa viene rifiutata (`open_orders`, rete), cancellerebbe la riga e con lei il
  /// consenso alle promozioni. Dopo un'eliminazione fallita basta `start(userId)`.
  void stopLocal() {
    _generation++;
    _startedFor = null;
    _running = null;
    lastAttempt.value = null;
    _cancelRefresh();
    _cancelRetry();
    _lastToken = null;
    _inFlight = null;
    _inFlightToken = null;
  }

  Future<void> _unregisterTokens(
    int generation,
    Future<bool>? inFlight,
    String? inFlightToken,
    String? lastToken,
  ) async {
    final tokens = <String>{?lastToken};
    if (inFlight != null && inFlightToken != null) {
      if (await inFlight) tokens.add(inFlightToken);
    }
    // Nessun token noto (registrazione fallita in questa sessione dell'app, o non ancora
    // partita): il telefono può essere ancora registrato da un avvio precedente, quindi si
    // legge il token attuale e si annulla comunque. `deleteToken()` non si usa: richiede
    // anch'esso la rete e forzerebbe un nuovo token a ogni uscita.
    if (tokens.isEmpty) {
      try {
        final current = await source.currentToken();
        if (current != null && current.isNotEmpty) tokens.add(current);
      } catch (e) {
        _log('Token push: lettura per la cancellazione non riuscita (${e.runtimeType})');
      }
    }
    for (final token in tokens) {
      // Annullamento in ritardo (oltre il timeout) quando un nuovo accesso ha già ripreso la
      // registrazione: cancellerebbe la riga appena creata, che resterebbe persa.
      if (generation != _generation) return;
      try {
        await backend.unregister(token);
      } catch (e) {
        _log('Token push: cancellazione non riuscita (${e.runtimeType})');
      }
    }
  }

  void dispose() {
    _generation++;
    _startedFor = null;
    _cancelRefresh();
    _cancelRetry();
  }

  // Non si attende la cancellazione: non può fallire in modo utile e non deve
  // mai ritardare l'uscita.
  void _cancelRefresh() {
    final sub = _refreshSub;
    _refreshSub = null;
    if (sub != null) unawaited(sub.cancel());
  }
}

/// Sovrascritto in `main.dart` (e nei test).
final pushBackendProvider = Provider<PushBackend>(
  (ref) => throw UnimplementedError('pushBackendProvider non sovrascritto'),
);

/// Tempo massimo per annullare la registrazione all'uscita (sovrascrivibile nei test).
final pushTimeoutProvider = Provider<Duration>((ref) => const Duration(seconds: 5));

/// Tempo massimo per leggere il token (al primo avvio può servire molto più di 5 s).
final pushTokenTimeoutProvider = Provider<Duration>((ref) => const Duration(seconds: 20));

final pushRegistrarProvider = Provider<PushRegistrar>((ref) {
  final registrar = PushRegistrar(
    backend: ref.watch(pushBackendProvider),
    source: ref.watch(pushTokenSourceProvider),
    timeout: ref.watch(pushTimeoutProvider),
    tokenTimeout: ref.watch(pushTokenTimeoutProvider),
  );
  ref.onDispose(registrar.dispose);
  return registrar;
});
