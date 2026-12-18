import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Polling di riserva del dettaglio ordine (oltre al segnale Realtime), solo con la
/// schermata visibile e l'ordine ancora aperto.
final orderPollIntervalProvider = Provider<Duration>((ref) => const Duration(seconds: 12));

/// Un caricamento alla volta: i segnali che arrivano durante un caricamento si
/// raggruppano in UNA rilettura successiva (versione ridotta del `LiveFeed` dell'admin).
/// Le letture sono in fila, quindi una risposta vecchia non può sovrascriverne una nuova.
class SerialRefresher {
  SerialRefresher(this._load);

  final Future<void> Function() _load;
  bool _running = false;
  bool _again = false;
  bool _disposed = false;

  bool get running => _running;

  Future<void> trigger() async {
    if (_disposed) return;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      do {
        _again = false;
        await _load();
      } while (_again && !_disposed);
    } finally {
      _running = false;
    }
  }

  void dispose() => _disposed = true;
}
