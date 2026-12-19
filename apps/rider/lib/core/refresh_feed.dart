// Ispirato a apps/admin/lib/core/live_feed.dart (piano Fase 3, C2), semplificato per il rider.
import 'dart:async';

/// Rilettura di una sezione dell'app (elenco consegne, turno, mie consegne):
/// - **un caricamento alla volta**: una richiesta mentre un altro è in corso si accoda e ne
///   scatta uno solo appena finisce;
/// - **risposte vecchie scartate**: [invalidate] (dopo una presa, un rilascio, un cambio di turno)
///   fa ignorare la risposta di un caricamento già partito e ne fa partire uno nuovo;
/// - **ricarico di riserva** ogni [interval] SOLO mentre [active] (schermata visibile e app in
///   primo piano) e solo se serve: se un caricamento è riuscito da meno di metà intervallo
///   (segnale Realtime, avviso push) il giro viene saltato;
/// - **segnali** (Realtime, avviso push): [trigger] rilegge subito, anche a schermata nascosta
///   (un solo caricamento: nessun ricarico di riserva in più);
/// - tornando [active] rilegge subito (ritorno in primo piano, cambio di scheda).
/// Gli errori vanno a [onError] e non fermano i giri successivi. Dopo [dispose] non succede più nulla.
class RefreshFeed<T> {
  RefreshFeed({
    required this.fetch,
    required this.onData,
    required this.onError,
    this.interval = const Duration(seconds: 12),
  });

  final Future<T> Function() fetch;
  final void Function(T value) onData;
  final void Function(Object error) onError;
  final Duration interval;

  Timer? _poll;
  Timer? _fresh;
  bool _active = false;
  bool _disposed = false;
  bool _inFlight = false;
  bool _again = false;
  int _generation = 0;

  /// Numero di caricamenti partiti (per i test).
  int started = 0;

  bool get active => _active;
  bool get inFlight => _inFlight;

  set active(bool value) {
    if (_disposed || value == _active) return;
    _active = value;
    if (value) {
      _poll = Timer.periodic(interval, (_) => _tick());
      trigger();
    } else {
      _poll?.cancel();
      _poll = null;
    }
  }

  void _tick() {
    if (!_active || _fresh != null) return; // riuscito da poco: niente giro di riserva
    trigger();
  }

  /// Rilegge adesso (o appena finisce quello in corso).
  void trigger() {
    if (_disposed) return;
    if (_inFlight) {
      _again = true;
      return;
    }
    _run();
  }

  /// I dati sono cambiati per un'azione nostra: la risposta in volo non vale più.
  void invalidate() {
    if (_disposed) return;
    _generation++;
    trigger();
  }

  void _run() {
    _inFlight = true;
    started++;
    final generation = _generation;
    Future.sync(fetch).then<void>(
      (value) {
        if (_disposed) return;
        _inFlight = false;
        if (generation == _generation) {
          _fresh?.cancel();
          _fresh = Timer(interval ~/ 2, () => _fresh = null);
          onData(value);
        } else {
          _again = true; // risposta vecchia: scartata, se ne chiede una nuova
        }
        _next();
      },
      onError: (Object error) {
        if (_disposed) return;
        _inFlight = false;
        if (generation == _generation) onError(error);
        _next();
      },
    );
  }

  void _next() {
    if (_again && !_disposed) {
      _again = false;
      _run();
    }
  }

  void dispose() {
    _disposed = true;
    _poll?.cancel();
    _fresh?.cancel();
  }
}
