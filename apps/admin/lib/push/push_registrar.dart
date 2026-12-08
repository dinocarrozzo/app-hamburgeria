import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/role_provider.dart';
import 'push_token_source.dart';

abstract class PushBackend {
  Future<void> register({required String token, required String platform, required String app});
  Future<void> unregister(String token);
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
}

/// Registra il token del dispositivo per lo staff/admin che ha fatto accesso.
/// Gli errori non bloccano mai l'app e il token non viene mai scritto nei log.
///
/// `unregister_push_token` richiede la sessione dell'utente e cancella solo i
/// token di `auth.uid()`: va chiamato PRIMA di `signOut` (vedi
/// `signOutWithPushCleanup`). Se fallisce (rete, timeout) o se la sessione è
/// già finita (scadenza, uscita remota, cambio utente) il token resta legato
/// all'ultimo utente (staff) finché la prossima `register_push_token` su quel
/// dispositivo ne sposta la proprietà; il trigger sul cambio ruolo rimuove i
/// token di chi perde il ruolo staff. Lo stato locale viene comunque azzerato.
/// Anche `start` è limitato dal timeout, così un collegamento bloccato non
/// ferma la coda del ciclo di vita.
class PushRegistrar {
  PushRegistrar({
    required this.backend,
    required this.source,
    void Function(String message)? log,
    this.timeout = const Duration(seconds: 5),
  }) : _log = log ?? ((m) => debugPrint(m));

  static const app = 'staff';

  final PushBackend backend;
  final PushTokenSource source;
  final Duration timeout;
  final void Function(String message) _log;

  String? _startedFor;
  String? _lastToken;
  // Registrazione in corso: serve a `unregister` per non lasciare un token
  // registrato dopo l'uscita.
  Future<bool>? _inFlight;
  String? _inFlightToken;
  StreamSubscription<String>? _refreshSub;
  int _generation = 0;

  Future<void> start(Profile profile) async {
    if (profile.role == AppRole.customer) return;
    if (_startedFor == profile.id) return;
    _startedFor = profile.id;
    final generation = ++_generation;
    _cancelRefresh();
    try {
      _refreshSub = source.onTokenRefresh().listen(
        (token) => _register(token, generation),
        onError: (Object e) => _log('Token push: errore sul rinnovo (${e.runtimeType})'),
      );
      final token = await source.currentToken().timeout(timeout);
      if (token != null && token.isNotEmpty) await _register(token, generation);
    } catch (e) {
      _log('Token push: lettura non riuscita (${e.runtimeType})');
    }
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
      return true;
    } catch (e) {
      _log('Token push: registrazione non riuscita (${e.runtimeType})');
      return false;
    }
  }

  /// Da chiamare PRIMA di `signOut`: il dispositivo smette di ricevere gli avvisi.
  /// Limitato dal [timeout]; idempotente; non lancia mai.
  Future<void> unregister() async {
    final inFlight = _inFlight;
    final inFlightToken = _inFlightToken;
    _generation++;
    _startedFor = null;
    _cancelRefresh();
    final lastToken = _lastToken;
    _lastToken = null;
    _inFlight = null;
    _inFlightToken = null;
    try {
      await _unregisterTokens(inFlight, inFlightToken, lastToken).timeout(timeout);
    } on TimeoutException {
      _log('Token push: cancellazione scaduta');
    } catch (e) {
      _log('Token push: cancellazione non riuscita (${e.runtimeType})');
    }
  }

  Future<void> _unregisterTokens(
    Future<bool>? inFlight,
    String? inFlightToken,
    String? lastToken,
  ) async {
    final tokens = <String>{?lastToken};
    if (inFlight != null && inFlightToken != null) {
      if (await inFlight) tokens.add(inFlightToken);
    }
    for (final token in tokens) {
      try {
        await backend.unregister(token);
      } catch (e) {
        _log('Token push: cancellazione non riuscita (${e.runtimeType})');
      }
    }
  }

  void dispose() {
    _generation++;
    _cancelRefresh();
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

final pushRegistrarProvider = Provider<PushRegistrar>((ref) {
  final registrar = PushRegistrar(
    backend: ref.watch(pushBackendProvider),
    source: ref.watch(pushTokenSourceProvider),
    timeout: ref.watch(pushTimeoutProvider),
  );
  ref.onDispose(registrar.dispose);
  return registrar;
});
