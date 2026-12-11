import 'dart:async';

/// Flusso di dati "vivi": un caricamento completo all'ascolto, a ogni segnale di [changes]
/// (Realtime) e, di riserva, ogni [pollInterval] (se la Realtime non arriva). Le risposte
/// arrivate dopo una più recente sono scartate (contatore di sequenza); gli errori diventano
/// errori dello stream, che continua. Alla cancellazione si fermano timer e sottoscrizioni.
class LiveFeed<T> {
  LiveFeed({
    required this.fetch,
    required this.changes,
    this.pollInterval = const Duration(seconds: 30),
  }) {
    _controller = StreamController<T>(onListen: _start, onCancel: _stop);
  }

  final Future<T> Function() fetch;
  final Stream<void> changes;
  final Duration pollInterval;

  late final StreamController<T> _controller;
  StreamSubscription<void>? _changesSub;
  Timer? _poll;
  bool _active = false;
  int _seq = 0;
  int _applied = 0;

  Stream<T> get stream => _controller.stream;

  void _start() {
    _active = true;
    _changesSub = changes.listen((_) => refresh(), onError: (Object _) {});
    _poll = Timer.periodic(pollInterval, (_) => refresh());
    refresh();
  }

  void _stop() {
    _active = false;
    _poll?.cancel();
    _poll = null;
    unawaited(_changesSub?.cancel());
    _changesSub = null;
  }

  /// Avvia un caricamento (nulla se nessuno ascolta).
  void refresh() {
    if (!_active) return;
    final mine = ++_seq;
    Future.sync(fetch).then((value) {
      if (!_active || mine <= _applied) return;
      _applied = mine;
      _controller.add(value);
    }, onError: (Object error, StackTrace stack) {
      if (!_active || mine <= _applied) return;
      _applied = mine;
      _controller.addError(error, stack);
    });
  }
}
