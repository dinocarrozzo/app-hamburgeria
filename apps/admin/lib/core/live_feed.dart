import 'dart:async';

/// Tipo di segnale Realtime: [full] ricarica tutto, [partial] chiede solo un aggiornamento
/// parziale (per esempio le posizioni dei rider) se [LiveFeed.patch] è disponibile.
enum FeedSignal { full, partial }

/// Flusso di dati "vivi" (decisions §18 e §19, I2):
/// - un caricamento completo all'ascolto, a ogni segnale di [changes] (Realtime) e, di riserva,
///   ogni [pollInterval];
/// - **mai due caricamenti insieme** e al massimo uno ogni [minInterval]: i segnali arrivati nel
///   frattempo si raggruppano in un solo caricamento successivo (un completo prevale su un
///   parziale). «Aggiorna» ([refresh]) non aspetta la pausa minima;
/// - [visible] falso (sezione nascosta nella shell): niente caricamenti, polling né canale
///   Realtime; tornando visibile riapre il canale e ricarica;
/// - un segnale parziale applica [patch] all'ultimo valore valido; senza valore (dopo un errore)
///   o se il patch fallisce si fa un caricamento completo;
/// - gli errori del caricamento completo diventano errori dello stream, che continua.
/// [changes] è una fabbrica: ogni chiamata apre un nuovo canale (riaperto dopo una pausa).
class LiveFeed<T> {
  LiveFeed({
    required this.fetch,
    required this.changes,
    this.patch,
    this.pollInterval = const Duration(seconds: 30),
    this.minInterval = const Duration(milliseconds: 2500),
  }) {
    _controller = StreamController<T>(onListen: _start, onCancel: _stop);
  }

  final Future<T> Function() fetch;
  final Future<T> Function(T current)? patch;
  final Stream<FeedSignal> Function() changes;
  final Duration pollInterval;
  final Duration minInterval;

  late final StreamController<T> _controller;
  StreamSubscription<FeedSignal>? _changesSub;
  Timer? _poll;
  Timer? _cooldown;
  bool _listening = false;
  bool _visible = true;
  bool _inFlight = false;
  FeedSignal? _pending;
  T? _last;
  bool _hasLast = false;

  Stream<T> get stream => _controller.stream;

  bool get _running => _listening && _visible;

  /// Sezione visibile o no (nella shell: `Visibility.of(context)`).
  bool get visible => _visible;
  set visible(bool value) {
    if (value == _visible) return;
    _visible = value;
    if (!_listening) return;
    if (value) {
      _resume();
    } else {
      _pause();
    }
  }

  void _start() {
    _listening = true;
    if (_visible) _resume();
  }

  void _stop() {
    _listening = false;
    _pause();
  }

  void _resume() {
    _changesSub = changes().listen(_request, onError: (Object _) {});
    _poll = Timer.periodic(pollInterval, (_) => _request(FeedSignal.full));
    refresh();
  }

  void _pause() {
    _poll?.cancel();
    _poll = null;
    _cooldown?.cancel();
    _cooldown = null;
    _pending = null;
    unawaited(_changesSub?.cancel());
    _changesSub = null;
  }

  /// Caricamento completo subito (se nessuno è in corso; altrimenti appena finisce).
  void refresh() {
    if (!_running) return;
    _cooldown?.cancel();
    _cooldown = null;
    _request(FeedSignal.full);
  }

  void _request(FeedSignal signal) {
    if (!_running) return;
    _pending = (_pending == FeedSignal.full || signal == FeedSignal.full) ? FeedSignal.full : FeedSignal.partial;
    _pump();
  }

  void _pump() {
    if (!_running || _inFlight || (_cooldown?.isActive ?? false)) return;
    final kind = _pending;
    if (kind == null) return;
    _pending = null;
    _inFlight = true;
    _cooldown = Timer(minInterval, _pump);
    final p = patch;
    final partial = kind == FeedSignal.partial && p != null && _hasLast;
    Future.sync(() => partial ? p(_last as T) : fetch()).then((value) {
      _inFlight = false;
      if (!_listening) return;
      _last = value;
      _hasLast = true;
      _controller.add(value);
      _pump();
    }, onError: (Object error, StackTrace stack) {
      _inFlight = false;
      if (!_listening) return;
      if (partial) {
        _request(FeedSignal.full);
        return;
      }
      _last = null;
      _hasLast = false;
      _controller.addError(error, stack);
      _pump();
    });
  }
}
