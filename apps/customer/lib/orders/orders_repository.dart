import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'orders_models.dart';

/// Ordini del cliente: SOLO tramite RPC (`place_order`, `my_orders`, `my_order`,
/// `cancel_order`; piano D5). La Realtime di `orders` è usata come semplice segnale: il
/// contenuto dell'evento (che contiene ancora `rider_id`) si scarta e si rilegge con la RPC.
abstract class OrdersRepository {
  /// `place_order` con i parametri per nome; restituisce l'id dell'ordine.
  Future<String> placeOrder(Map<String, dynamic> params);

  /// Una pagina di `my_orders`. Il cursore è `created_at` (stringa ricevuta, passata così
  /// com'è) e `id` dell'ultima riga: vanno passati insieme.
  Future<List<CustomerOrder>> myOrders({int limit = 20, String? before, String? beforeId});

  Future<CustomerOrder> myOrder(String id);

  /// `cancel_order`: il cliente annulla solo il proprio ordine ancora `nuovo`.
  Future<void> cancel(String id);

  /// Un evento per ogni cambio delle righe di `orders` dell'utente.
  Stream<void> changes(String userId);
}

class SupabaseOrdersRepository implements OrdersRepository {
  SupabaseOrdersRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<String> placeOrder(Map<String, dynamic> params) async {
    final id = await _client.rpc('place_order', params: params);
    return id as String;
  }

  @override
  Future<List<CustomerOrder>> myOrders({int limit = 20, String? before, String? beforeId}) async {
    final rows = await _client.rpc('my_orders', params: {
      'p_limit': limit,
      'p_before': before,
      'p_before_id': beforeId,
    });
    return [for (final r in rows as List) CustomerOrder.fromJson(Map<String, dynamic>.from(r as Map))];
  }

  @override
  Future<CustomerOrder> myOrder(String id) async {
    final rows = await _client.rpc('my_order', params: {'p_order_id': id});
    final list = rows as List;
    if (list.isEmpty) throw StateError('order_not_found');
    return CustomerOrder.fromJson(Map<String, dynamic>.from(list.first as Map));
  }

  @override
  Future<void> cancel(String id) => _client.rpc('cancel_order', params: {'p_order_id': id});

  @override
  Stream<void> changes(String userId) {
    RealtimeChannel? channel;
    late final StreamController<void> controller;
    controller = StreamController<void>.broadcast(
      onListen: () {
        channel = _client
            .channel('customer-orders-$userId')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'orders',
              filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'user_id', value: userId),
              // Il contenuto non si usa (contiene colonne interne): solo il segnale.
              callback: (_) => controller.add(null),
            )
            .subscribe((status, _) {
          // Alla (ri)connessione può essersi perso qualcosa: un segnale fa rileggere.
          if (status == RealtimeSubscribeStatus.subscribed) controller.add(null);
        });
      },
      onCancel: () {
        final c = channel;
        channel = null;
        if (c != null) _client.removeChannel(c);
      },
    );
    return controller.stream;
  }
}

/// Sovrascritto in `main.dart` (e nei test).
final ordersRepositoryProvider = Provider<OrdersRepository>(
  (ref) => throw UnimplementedError('ordersRepositoryProvider non sovrascritto'),
);
