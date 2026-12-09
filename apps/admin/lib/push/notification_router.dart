import 'dart:async';
import 'dart:collection';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Richieste "apri ordine" (tap su una notifica push).
///
/// Ascoltano la shell (torna alla sezione Ordini) e la pagina Ordini (apre l'ordine).
/// Se nessuno ascolta (tap ad app chiusa, prima dell'accesso o dopo l'uscita) la richiesta
/// resta IN ATTESA: al massimo [maxPending] (le più recenti), ognuna valida per [ttl]
/// secondo [clock]. Quando arriva il primo ascoltatore, le richieste ancora valide sono
/// consegnate in un microtask, così le ricevono tutti quelli che si iscrivono nello stesso
/// passaggio (la shell e la pagina Ordini al login), e poi si scartano: chi arriva dopo
/// non le rivede.
///
/// Scelta (documentata nel README): una richiesta in attesa si consegna al PROSSIMO accesso
/// di qualunque utente staff/admin entro [ttl], anche se diverso da chi era collegato al
/// momento della notifica: l'avviso riguarda il tablet del negozio, non una persona. Se
/// l'ordine non è visibile al nuovo utente (altra sede) la pagina mostra "Ordine non
/// trovato" dopo la breve attesa già prevista.
class NotificationRouter {
  NotificationRouter({
    DateTime Function()? clock,
    this.maxPending = 5,
    this.ttl = const Duration(minutes: 2),
  }) : _clock = clock ?? DateTime.now {
    _controller = StreamController<String>.broadcast(onListen: _scheduleReplay);
  }

  final DateTime Function() _clock;
  final int maxPending;
  final Duration ttl;
  late final StreamController<String> _controller;
  final Queue<({String orderId, DateTime at})> _pending = Queue();
  bool _replayScheduled = false;

  Stream<String> get openOrderRequests => _controller.stream;

  void openOrder(String orderId) {
    if (_controller.isClosed) return;
    if (_controller.hasListener && !_replayScheduled) {
      _controller.add(orderId);
      return;
    }
    _pending.removeWhere((p) => p.orderId == orderId);
    _pending.addLast((orderId: orderId, at: _clock()));
    while (_pending.length > maxPending) {
      _pending.removeFirst();
    }
  }

  void _scheduleReplay() {
    if (_pending.isEmpty || _replayScheduled) return;
    _replayScheduled = true;
    scheduleMicrotask(_replay);
  }

  void _replay() {
    _replayScheduled = false;
    if (_controller.isClosed) return;
    final now = _clock();
    _pending.removeWhere((p) => now.difference(p.at) > ttl);
    // Se nel frattempo tutti hanno smesso di ascoltare, le richieste restano in attesa
    // (con il loro orario originale) per il prossimo ascoltatore.
    if (!_controller.hasListener) return;
    final valid = [for (final p in _pending) p.orderId];
    _pending.clear();
    for (final id in valid) {
      _controller.add(id);
    }
  }

  void dispose() {
    _pending.clear();
    _controller.close();
  }
}

final notificationRouterProvider = Provider<NotificationRouter>((ref) {
  final router = NotificationRouter();
  ref.onDispose(router.dispose);
  return router;
});
