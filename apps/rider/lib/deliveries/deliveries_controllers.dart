import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/session.dart';
import '../core/errors.dart';
import '../core/refresh_feed.dart';
import '../core/visibility.dart';
import '../push/foreground_alarm.dart';
import '../push/push_open.dart';
import '../shift/shift_controller.dart';
import '../tracking/tracking_controller.dart';
import 'available_models.dart';
import 'deliveries_repository.dart';
import 'delivery_errors.dart';
import 'delivery_labels.dart';
import 'my_delivery_models.dart';

/// Ricarico di riserva delle consegne (decisions §33): 12 s, solo a schermata visibile.
const deliveriesPollInterval = Duration(seconds: 12);
final deliveriesPollIntervalProvider = Provider<Duration>((ref) => deliveriesPollInterval);

// ---------------------------------------------------------------------------------------------
// Consegne libere
// ---------------------------------------------------------------------------------------------

class AvailableState {
  const AvailableState({this.items = const [], this.loaded = false, this.error});

  final List<AvailableDelivery> items;

  /// Almeno un caricamento riuscito dal momento in cui il turno è aperto.
  final bool loaded;

  /// Ultimo errore di lettura (già in italiano). L'elenco precedente resta visibile.
  final String? error;
}

/// Elenco delle consegne libere (`available_deliveries`). Attivo (ricarico di riserva incluso) solo
/// con turno aperto e almeno una schermata delle consegne visibile; rilegge subito a ogni avviso
/// push, a ogni segnale Realtime e quando la schermata torna visibile.
class AvailableController extends Notifier<AvailableState> {
  RefreshFeed<List<AvailableDelivery>>? _feed;
  bool _firstLoadDone = false;

  @override
  AvailableState build() {
    final feed = RefreshFeed<List<AvailableDelivery>>(
      fetch: () => ref.read(deliveriesRepositoryProvider).available(),
      onData: _onData,
      onError: _onError,
      interval: ref.watch(deliveriesPollIntervalProvider),
    );
    _feed = feed;
    ref.onDispose(feed.dispose);
    ref.watch(authUserIdProvider); // un altro utente = elenco nuovo

    bool shouldRun() => ref.read(shiftControllerProvider).isOpen && ref.read(visibleScreensProvider).isNotEmpty;
    StreamSubscription<void>? signalSub;
    void sync() {
      final run = shouldRun();
      if (!run && feed.active) _reset();
      // Realtime come segnale: il canale è aperto solo mentre l'elenco è attivo.
      if (run && signalSub == null) {
        signalSub = ref.read(deliveriesSignalProvider).changes().listen((_) => feed.trigger(), onError: (Object _) {});
      } else if (!run) {
        unawaited(signalSub?.cancel());
        signalSub = null;
      }
      feed.active = run;
    }

    ref.onDispose(() => signalSub?.cancel());

    ref.listen(shiftControllerProvider, (prev, next) {
      if (prev?.isOpen != next.isOpen) sync();
    });
    ref.listen(visibleScreensProvider, (_, _) => sync());
    ref.listen<({RiderPush push, int seq})?>(riderPushSignalProvider, (_, next) {
      // Avviso push: rilettura immediata (anche se la schermata non è quella delle consegne).
      if (next != null && ref.read(shiftControllerProvider).isOpen) feed.trigger();
    });
    Future.microtask(sync);
    return const AvailableState();
  }

  void _reset() {
    _firstLoadDone = false;
    ref.read(foregroundAlarmProvider.notifier).listLoaded(const {}, quiet: true);
    state = const AvailableState();
  }

  void _onData(List<AvailableDelivery> items) {
    final minePending = ref.read(mineControllerProvider).items.any((d) => d.inProgress);
    // Primo caricamento «quieto»; e niente sirena a chi sta già portando una consegna (come il server).
    ref.read(foregroundAlarmProvider.notifier).listLoaded({
      for (final d in items) d.id,
    }, quiet: !_firstLoadDone || minePending);
    _firstLoadDone = true;
    state = AvailableState(items: items, loaded: true);
  }

  void _onError(Object error) {
    if (rpcErrorCode(error) == 'not_in_shift') {
      // Il turno è stato chiuso: l'elenco si svuota e il turno si rilegge.
      ref.read(shiftControllerProvider.notifier).reload();
      _firstLoadDone = false;
      ref.read(foregroundAlarmProvider.notifier).listLoaded(const {}, quiet: true);
      state = const AvailableState();
      return;
    }
    state = AvailableState(items: state.items, loaded: state.loaded, error: describeRiderError(error));
  }

  /// «Aggiorna» (tirando giù) e dopo ogni azione.
  void refresh() => _feed?.trigger();

  /// Dopo una presa o un rilascio: la risposta in volo non vale più.
  void invalidate() => _feed?.invalidate();

  /// Toglie subito una consegna dall'elenco (appena presa).
  void remove(String id) {
    state = AvailableState(
      items: [
        for (final d in state.items)
          if (d.id != id) d,
      ],
      loaded: state.loaded,
      error: state.error,
    );
  }
}

final availableControllerProvider = NotifierProvider<AvailableController, AvailableState>(AvailableController.new);

// ---------------------------------------------------------------------------------------------
// Le mie consegne
// ---------------------------------------------------------------------------------------------

class MineState {
  const MineState({this.items = const [], this.loaded = false, this.error});

  final List<MyDelivery> items;
  final bool loaded;
  final String? error;

  /// In corso, nell'ordine di presa (la prima è la «prossima»).
  List<MyDelivery> get inProgress => [
    for (final d in items)
      if (d.inProgress) d,
  ];

  /// Concluse o annullate (ultime 12 ore), dalla più recente.
  List<MyDelivery> get finished => [
    for (final d in items)
      if (!d.inProgress) d,
  ];

  MyDelivery? byId(String id) {
    for (final d in items) {
      if (d.id == id) return d;
    }
    return null;
  }
}

/// `my_deliveries()`: le consegne del rider. Si rilegge a schermata visibile (a prescindere dal
/// turno: dopo una chiusura forzata a 24 ore una consegna può restare in corso), a ogni avviso push
/// e dopo ogni azione.
class MineController extends Notifier<MineState> {
  RefreshFeed<List<MyDelivery>>? _feed;

  @override
  MineState build() {
    final feed = RefreshFeed<List<MyDelivery>>(
      fetch: () => ref.read(deliveriesRepositoryProvider).mine(),
      onData: (items) {
        state = MineState(items: items, loaded: true);
        _settleWaiters();
      },
      onError: (e) {
        state = MineState(items: state.items, loaded: state.loaded, error: describeRiderError(e));
        _settleWaiters();
      },
      interval: ref.watch(deliveriesPollIntervalProvider),
    );
    _feed = feed;
    ref.onDispose(feed.dispose);
    ref.watch(authUserIdProvider);
    StreamSubscription<void>? signalSub;
    void sync() {
      final run = ref.read(visibleScreensProvider).isNotEmpty;
      if (run && signalSub == null) {
        signalSub = ref.read(deliveriesSignalProvider).changes().listen((_) => feed.trigger(), onError: (Object _) {});
      } else if (!run) {
        unawaited(signalSub?.cancel());
        signalSub = null;
      }
      feed.active = run;
    }

    ref.onDispose(() => signalSub?.cancel());
    ref.listen(visibleScreensProvider, (_, _) => sync());
    ref.listen<({RiderPush push, int seq})?>(riderPushSignalProvider, (_, next) {
      if (next != null) feed.trigger();
    });
    Future.microtask(sync);
    return const MineState();
  }

  void refresh() => _feed?.trigger();

  void invalidate() => _feed?.invalidate();

  final List<Completer<void>> _waiters = [];

  void _settleWaiters() {
    final w = List.of(_waiters);
    _waiters.clear();
    for (final c in w) {
      if (!c.isCompleted) c.complete();
    }
  }

  /// Rilegge e aspetta la risposta (dopo una presa: la condivisione parte quando la consegna c'è).
  Future<void> reloadAndWait({Duration timeout = const Duration(seconds: 15)}) {
    final c = Completer<void>();
    _waiters.add(c);
    _feed?.invalidate();
    return c.future.timeout(timeout, onTimeout: () {});
  }
}

final mineControllerProvider = NotifierProvider<MineController, MineState>(MineController.new);

// ---------------------------------------------------------------------------------------------
// Prendere e rilasciare
// ---------------------------------------------------------------------------------------------

/// Esito di una presa o di un rilascio, per la schermata.
class ActionOutcome {
  const ActionOutcome.success([this.message]) : success = true, retryable = false, gone = false;
  const ActionOutcome.failure(this.message, {this.retryable = false, this.gone = false}) : success = false;

  final bool success;
  final String? message;

  /// Un nuovo tentativo ha senso (rete, risposta mancante); per «già presa» o «non più
  /// disponibile» no.
  final bool retryable;

  /// La consegna non è più in corso per il rider (annullata, riassegnata, chiusa dal locale): la
  /// schermata torna all'elenco.
  final bool gone;
}

/// Quale consegna ha un'azione in volo (null = nessuna): i pulsanti si bloccano.
class ActionState {
  const ActionState({this.busyId});

  final String? busyId;
}

/// Presa e rilascio. **Una sola chiamata alla volta**: un secondo tocco mentre la prima è in volo
/// non fa nulla (guardia interna, valida anche nello stesso frame). Esito incerto (rete persa dopo
/// l'invio, codice sconosciuto): si rilegge `my_deliveries()` e si decide da lì (decisions §33).
class DeliveryActions extends Notifier<ActionState> {
  bool _busy = false;

  @override
  ActionState build() => const ActionState();

  /// null = un'altra azione è già in corso (nessuna chiamata).
  Future<ActionOutcome?> claim(AvailableDelivery delivery) async {
    if (_busy) return null;
    _busy = true;
    state = ActionState(busyId: delivery.id);
    final repo = ref.read(deliveriesRepositoryProvider);
    try {
      try {
        await repo.claim(delivery.id);
        return _claimed(delivery.id);
      } catch (e) {
        final failure = describeClaimError(e);
        if (failure.uncertain) {
          final mine = await _reread();
          if (mine == null) {
            _refreshAll();
            return const ActionOutcome.failure(
              'Non so se la consegna è tua: controlla la connessione e guarda tra le consegne in corso',
              retryable: true,
            );
          }
          if (mine.any((d) => d.id == delivery.id && d.inProgress)) return _claimed(delivery.id);
          _refreshAll();
          return ActionOutcome.failure(failure.message, retryable: true);
        }
        if (failure.reloadShift) ref.read(shiftControllerProvider.notifier).reload();
        if (failure.refreshList) _refreshAll();
        return ActionOutcome.failure(failure.message);
      }
    } finally {
      _busy = false;
      state = const ActionState();
    }
  }

  /// null = un'altra azione è già in corso.
  Future<ActionOutcome?> release(MyDelivery delivery) async {
    if (_busy) return null;
    _busy = true;
    state = ActionState(busyId: delivery.id);
    final repo = ref.read(deliveriesRepositoryProvider);
    try {
      try {
        await repo.release(delivery.id);
        ref.read(trackingControllerProvider.notifier).markEnded(delivery.id);
        _refreshAll();
        return const ActionOutcome.success('Consegna rilasciata: torna a disposizione degli altri rider');
      } catch (e) {
        final failure = describeReleaseError(e);
        if (failure.uncertain) {
          final mine = await _reread();
          if (mine == null) {
            _refreshAll();
            return const ActionOutcome.failure(
              'Non so se la consegna è stata rilasciata: controlla la connessione e guarda tra le consegne in corso',
              retryable: true,
            );
          }
          final now = mine.where((d) => d.id == delivery.id).firstOrNull;
          if (now == null || !now.inProgress) {
            ref.read(trackingControllerProvider.notifier).markEnded(delivery.id);
            _refreshAll();
            // m-4: «rilasciata» solo se è sparita dalle mie; se nel frattempo il locale l'ha
            // annullata o chiusa, lo si dice (niente messaggio sbagliato).
            if (now != null && now.status == DeliveryStatus.annullato) {
              return const ActionOutcome.failure('Il locale ha annullato questa consegna: non portarla.', gone: true);
            }
            if (now != null && now.status == DeliveryStatus.completato) {
              return ActionOutcome.failure(
                'Questa consegna risulta già chiusa (${paidWithLabel(now.paidWith)}). Se non è giusto, avvisa il locale.',
                gone: true,
              );
            }
            if (now != null) return const ActionOutcome.failure('Questa consegna non è più in corso.', gone: true);
            return const ActionOutcome.success('Consegna rilasciata: torna a disposizione degli altri rider');
          }
          return ActionOutcome.failure(failure.message, retryable: true);
        }
        if (failure.refreshList) _refreshAll();
        return ActionOutcome.failure(failure.message);
      }
    } finally {
      _busy = false;
      state = const ActionState();
    }
  }

  /// «Consegnata» con [paidWith] (`cash` o `pos`, scelto dal rider: nessun valore predefinito).
  /// null = un'altra azione è già in corso. Esito incerto (rete, codice sconosciuto) o consegna che
  /// non è più come l'app credeva (`invalid_transition`, `forbidden`, `order_not_found`): si rilegge
  /// `my_deliveries()`; se risulta già consegnata con lo stesso pagamento è un successo (D8),
  /// altrimenti si spiega che cosa è successo (annullata, riassegnata, chiusa dal locale).
  Future<ActionOutcome?> complete(MyDelivery delivery, String paidWith) async {
    if (paidWith != 'cash' && paidWith != 'pos') {
      return const ActionOutcome.failure('Scegli se il cliente ha pagato in contanti o con il POS');
    }
    if (_busy) return null;
    _busy = true;
    state = ActionState(busyId: delivery.id);
    final repo = ref.read(deliveriesRepositoryProvider);
    try {
      try {
        await repo.complete(delivery.id, paidWith);
        return _completed(delivery.id);
      } catch (e) {
        final failure = describeCompleteError(e);
        if (!failure.uncertain && !failure.refreshList) return ActionOutcome.failure(failure.message);
        final mine = await _reread();
        if (mine == null) {
          _refreshAll();
          return ActionOutcome.failure(
            failure.uncertain
                ? 'Non so se la consegna è stata registrata: controlla la connessione e riprova'
                : failure.message,
            retryable: true,
          );
        }
        final now = mine.where((d) => d.id == delivery.id).firstOrNull;
        final explained = _explainComplete(delivery.id, now, paidWith);
        if (explained != null) return explained;
        // Ancora in corso: non è stata registrata.
        _refreshAll();
        return ActionOutcome.failure(failure.message, retryable: failure.uncertain);
      }
    } finally {
      _busy = false;
      state = const ActionState();
    }
  }

  /// Che cosa dire dopo la rilettura; null = la consegna è ancora in corso.
  ActionOutcome? _explainComplete(String id, MyDelivery? now, String paidWith) {
    if (now != null && now.inProgress) return null;
    if (now != null && now.status == DeliveryStatus.completato && now.paidWith == paidWith) return _completed(id);
    ref.read(trackingControllerProvider.notifier).markEnded(id);
    _refreshAll();
    if (now == null) {
      return const ActionOutcome.failure(
        'Questa consegna non è più tra le tue: il locale l\'ha riassegnata o tolta. Non portarla.',
        gone: true,
      );
    }
    return switch (now.status) {
      DeliveryStatus.annullato => const ActionOutcome.failure(
        'Il locale ha annullato questa consegna: non portarla.',
        gone: true,
      ),
      DeliveryStatus.completato => ActionOutcome.failure(
        'Questa consegna risulta già chiusa (${paidWithLabel(now.paidWith)}). Se non è giusto, avvisa il locale.',
        gone: true,
      ),
      _ => const ActionOutcome.failure('Questa consegna non è più in corso.', gone: true),
    };
  }

  ActionOutcome _completed(String id) {
    ref.read(trackingControllerProvider.notifier).markEnded(id);
    _refreshAll();
    return const ActionOutcome.success('Consegna registrata');
  }

  ActionOutcome _claimed(String id) {
    ref.read(foregroundAlarmProvider.notifier).orderGone(id);
    ref.read(availableControllerProvider.notifier).remove(id);
    _refreshAll();
    return const ActionOutcome.success();
  }

  Future<List<MyDelivery>?> _reread() async {
    try {
      return await ref.read(deliveriesRepositoryProvider).mine();
    } catch (_) {
      return null;
    }
  }

  void _refreshAll() {
    ref.read(availableControllerProvider.notifier).invalidate();
    ref.read(mineControllerProvider.notifier).invalidate();
  }
}

final deliveryActionsProvider = NotifierProvider<DeliveryActions, ActionState>(DeliveryActions.new);
