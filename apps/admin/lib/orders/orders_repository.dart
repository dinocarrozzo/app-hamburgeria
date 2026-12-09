import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'order_models.dart';

/// Risultato di un caricamento completo. [generation] cresce a ogni caricamento
/// avviato: un'emissione con generazione ≥ g viene da un caricamento partito dopo
/// la richiesta che ha restituito g (vedi [OrdersRepository.refresh]).
class OrdersSnapshot {
  const OrdersSnapshot(this.orders, this.generation);

  final List<Order> orders;
  final int generation;
}

abstract class OrdersRepository {
  /// Elenco aggiornato degli ordini visibili (RLS: lo staff vede solo la sua sede).
  /// Gli errori di caricamento arrivano come errori dello stream, che continua.
  Stream<OrdersSnapshot> watchOrders();

  /// Chiede subito un nuovo caricamento a tutti gli stream attivi e restituisce
  /// la generazione minima delle emissioni che ne riflettono il risultato.
  int refresh();

  Future<void> accept(String orderId, {DateTime? promisedTime});
  Future<void> setStatus(String orderId, OrderStatus status);
  Future<void> setPromisedTime(String orderId, DateTime time);
  Future<void> cancel(String orderId);
  Future<List<LocationInfo>> loadLocations();
  Future<void> setOrdersEnabled(String locationId, bool enabled);
}

/// Sovrascritto in `main.dart` (e nei test).
final ordersRepositoryProvider = Provider<OrdersRepository>(
  (ref) => throw UnimplementedError('ordersRepositoryProvider non sovrascritto'),
);

const _genericError = 'Operazione non riuscita. Riprova.';

const _errorMessages = {
  'not_authenticated': 'Sessione scaduta: accedi di nuovo',
  'order_not_found': 'Ordine non trovato',
  'location_not_found': 'Sede non trovata',
  'forbidden': 'Operazione non consentita',
  'invalid_transition': 'L\'ordine è già stato aggiornato: controlla lo stato',
  'promised_time_required': 'Indica un orario',
  'invalid_time': 'L\'orario deve essere futuro',
  'orders_not_supported': 'Questa sede non gestisce ordini online',
  'invalid_request': 'Richiesta non valida',
};

/// Unico punto che traduce gli errori del workflow ordini in messaggi brevi in
/// italiano. Mai testo grezzo del server o dell'eccezione.
String describeOrderError(Object error) {
  final code = error is PostgrestException ? error.message.trim() : null;
  return _errorMessages[code] ?? _genericError;
}

/// Flusso di elenchi d'ordini: un caricamento completo all'ascolto, a ogni
/// segnale di [changes], a ogni [refresh] e, di riserva, ogni [pollInterval].
/// Le risposte arrivate dopo una più recente sono scartate (contatore di
/// sequenza); gli errori diventano errori dello stream. Alla cancellazione
/// dell'ascolto si fermano timer e sottoscrizioni.
class OrdersFeed {
  OrdersFeed({
    required this.fetch,
    required this.changes,
    this.pollInterval = const Duration(seconds: 30),
    this.onStart,
    this.onStop,
    this.nextGeneration,
  }) {
    _controller = StreamController<OrdersSnapshot>(onListen: _start, onCancel: _stop);
  }

  final Future<List<Order>> Function() fetch;
  final Stream<void> changes;
  final Duration pollInterval;
  final void Function(OrdersFeed feed)? onStart;
  final void Function(OrdersFeed feed)? onStop;

  /// Contatore delle generazioni (condiviso dal repository); predefinito: interno.
  final int Function()? nextGeneration;
  late final StreamController<OrdersSnapshot> _controller;
  StreamSubscription<void>? _changesSub;
  Timer? _poll;
  bool _active = false;
  int _seq = 0;
  int _applied = 0;

  Stream<OrdersSnapshot> get stream => _controller.stream;

  void _start() {
    _active = true;
    onStart?.call(this);
    _changesSub = changes.listen((_) => refresh(), onError: (Object _) {});
    _poll = Timer.periodic(pollInterval, (_) => refresh());
    refresh();
  }

  Future<void> _stop() async {
    _active = false;
    onStop?.call(this);
    _poll?.cancel();
    _poll = null;
    // Non si attende la cancellazione (la rimozione del canale realtime può
    // essere lenta): l'ascolto è già chiuso e nessun evento arriva più.
    unawaited(_changesSub?.cancel());
    _changesSub = null;
  }

  /// Avvia un caricamento e ne restituisce la generazione (null se non attivo).
  int? refresh() {
    if (!_active) return null;
    final mine = nextGeneration?.call() ?? _seq + 1;
    _seq = mine;
    Future.sync(fetch).then((orders) {
      if (!_active || mine <= _applied) return;
      _applied = mine;
      _controller.add(OrdersSnapshot(orders, mine));
    }, onError: (Object error, StackTrace stack) {
      if (!_active || mine <= _applied) return;
      _applied = mine;
      _controller.addError(error, stack);
    });
    return mine;
  }
}

class SupabaseOrdersRepository implements OrdersRepository {
  SupabaseOrdersRepository(this._client);

  final SupabaseClient _client;
  final Set<OrdersFeed> _feeds = {};
  int _channelSeq = 0;

  /// Contatore condiviso da tutti i flussi (generazioni crescenti globali).
  int _generation = 0;

  @override
  Stream<OrdersSnapshot> watchOrders() => OrdersFeed(
        fetch: fetchOrders,
        changes: _realtimeChanges(),
        onStart: _feeds.add,
        onStop: _feeds.remove,
        nextGeneration: () => ++_generation,
      ).stream;

  @override
  int refresh() {
    final next = _generation + 1;
    for (final f in _feeds.toList()) {
      f.refresh();
    }
    return next;
  }

  /// Ordini non finali oppure creati nelle ultime 24 ore, più recenti prima.
  /// Pubblico solo per il test della query (ordinamento); l'app usa [watchOrders].
  @visibleForTesting
  Future<List<Order>> fetchOrders() async {
    final since =
        DateTime.now().toUtc().subtract(const Duration(hours: 24)).toIso8601String();
    final rows = await _client
        .from('orders')
        .select('*, order_items(*)')
        .or('status.not.in.(completato,annullato),created_at.gte."$since"')
        .order('created_at', ascending: false)
        .limit(500);
    return [for (final r in rows) Order.fromJson(r)];
  }

  /// Un segnale per ogni cambiamento su `orders` e a ogni (ri)connessione del canale.
  Stream<void> _realtimeChanges() {
    RealtimeChannel? channel;
    late final StreamController<void> controller;
    void signal() {
      if (!controller.isClosed) controller.add(null);
    }

    controller = StreamController<void>(
      onListen: () {
        channel = _client
            .channel('admin-orders-${_channelSeq++}')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'orders',
              callback: (_) => signal(),
            )
            .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) signal();
        });
      },
      onCancel: () async {
        final ch = channel;
        channel = null;
        await controller.close();
        if (ch != null) await _client.removeChannel(ch);
      },
    );
    return controller.stream;
  }

  /// Il refetch dopo la chiamata (riuscita o fallita) lo chiede la pagina con
  /// [refresh], che usa la generazione restituita per sbloccare i pulsanti.
  Future<void> _rpc(String fn, Map<String, dynamic> params) async {
    await _client.rpc(fn, params: params);
  }

  static String _utc(DateTime t) => t.toUtc().toIso8601String();

  @override
  Future<void> accept(String orderId, {DateTime? promisedTime}) => _rpc('accept_order', {
        'p_order_id': orderId,
        'p_promised_time': promisedTime == null ? null : _utc(promisedTime),
      });

  @override
  Future<void> setStatus(String orderId, OrderStatus status) =>
      _rpc('set_order_status', {'p_order_id': orderId, 'p_status': status.db});

  @override
  Future<void> setPromisedTime(String orderId, DateTime time) =>
      _rpc('set_promised_time', {'p_order_id': orderId, 'p_promised_time': _utc(time)});

  @override
  Future<void> cancel(String orderId) => _rpc('cancel_order', {'p_order_id': orderId});

  @override
  Future<List<LocationInfo>> loadLocations() async {
    final rows = await _client
        .from('locations')
        .select('id, name, orders_enabled, orders_supported')
        .order('name', ascending: true);
    return [for (final r in rows) LocationInfo.fromJson(r)];
  }

  @override
  Future<void> setOrdersEnabled(String locationId, bool enabled) =>
      _rpc('set_orders_enabled', {'p_location_id': locationId, 'p_enabled': enabled});
}
