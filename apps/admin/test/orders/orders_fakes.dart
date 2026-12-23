import 'dart:async';

import 'package:admin/orders/new_order_alert.dart';
import 'package:admin/orders/order_models.dart';
import 'package:admin/orders/orders_repository.dart';

/// Orologio finto e modificabile (ora locale del dispositivo).
class FakeClock {
  FakeClock(this.now);
  DateTime now;
  DateTime call() => now;
}

/// Ordine di prova costruito come una riga PostgREST (passa da `Order.fromJson`).
Order buildOrder({
  String id = 'o-1',
  String locationId = 'loc-1',
  String type = 'pickup',
  String timeMode = 'scheduled',
  DateTime? requested,
  DateTime? promised,
  DateTime? opensAt,
  String status = 'nuovo',
  Object total = '12.50',
  Object subtotal = '12.50',
  Object deliveryFee = '0.00',
  String? phone = '3331234567',
  String? email,
  String? address,
  String? note,
  DateTime? createdAt,
  List<Map<String, dynamic>>? items,
}) =>
    Order.fromJson({
      'id': id,
      'location_id': locationId,
      'user_id': 'u-1',
      'type': type,
      'time_mode': timeMode,
      'requested_time': requested?.toUtc().toIso8601String(),
      'promised_time': promised?.toUtc().toIso8601String(),
      'opens_at': opensAt?.toUtc().toIso8601String(),
      'status': status,
      'subtotal': subtotal,
      'delivery_fee': deliveryFee,
      'total': total,
      'phone': phone,
      'email': email,
      'address': address,
      'note': note,
      'created_at': (createdAt ?? DateTime(2026, 12, 8, 11, 0)).toUtc().toIso8601String(),
      'order_items': items ??
          [
            {
              'product_name': 'Classic Burger',
              'quantity': 1,
              'unit_price': '8.00',
              'addons': [],
              'removed_ingredients': [],
              'is_reward': false,
              'position': 1,
            }
          ],
    });

class FakeOrdersRepository implements OrdersRepository {
  final controller = StreamController<OrdersSnapshot>.broadcast();
  final List<String> calls = [];
  final List<({String id, DateTime? time})> accepted = [];
  final List<({String id, OrderStatus status})> statuses = [];
  final List<({String id, DateTime time})> promisedTimes = [];
  final List<String> cancelled = [];
  final List<({String id, bool enabled})> enabledCalls = [];
  int refreshCount = 0;

  /// Generazione dell'ultimo refetch richiesto (come il contatore del repository reale).
  int generation = 0;
  int loadLocationsCount = 0;

  List<LocationInfo> locations = const [];
  Object? callError;
  Completer<void>? callGate;
  Object? enabledError;
  Completer<void>? enabledGate;

  /// Senza [generation] l'emissione è il risultato del refetch più recente.
  void emit(List<Order> orders, {int? generation}) =>
      controller.add(OrdersSnapshot(orders, generation ?? this.generation));

  @override
  Stream<OrdersSnapshot> watchOrders() => controller.stream;

  @override
  int refresh() {
    refreshCount++;
    return ++generation;
  }

  Future<void> _call(String name) async {
    calls.add(name);
    await callGate?.future;
    if (callError != null) throw callError!;
  }

  @override
  Future<void> accept(String orderId, {DateTime? promisedTime}) async {
    accepted.add((id: orderId, time: promisedTime));
    await _call('accept:$orderId');
  }

  @override
  Future<void> setStatus(String orderId, OrderStatus status) async {
    statuses.add((id: orderId, status: status));
    await _call('status:$orderId:${status.db}');
  }

  @override
  Future<void> setPromisedTime(String orderId, DateTime time) async {
    promisedTimes.add((id: orderId, time: time));
    await _call('time:$orderId');
  }

  @override
  Future<void> cancel(String orderId) async {
    cancelled.add(orderId);
    await _call('cancel:$orderId');
  }

  @override
  Future<List<LocationInfo>> loadLocations() async {
    loadLocationsCount++;
    return locations;
  }

  @override
  Future<void> setOrdersEnabled(String locationId, bool enabled) async {
    enabledCalls.add((id: locationId, enabled: enabled));
    await enabledGate?.future;
    if (enabledError != null) throw enabledError!;
    locations = [
      for (final l in locations)
        l.id == locationId ? l.copyWith(ordersEnabled: enabled) : l,
    ];
  }
}

class FakeAlertPlayer implements AlertPlayer {
  int plays = 0;
  int enables = 0;
  bool throwOnPlay = false;

  @override
  Future<void> play() async {
    plays++;
    if (throwOnPlay) throw Exception('autoplay bloccato');
  }

  @override
  Future<void> enable() async {
    enables++;
    if (throwOnPlay) throw Exception('autoplay bloccato');
  }
}

/// Lettore che lancia in modo sincrono (non dentro un Future).
class SyncThrowingAlertPlayer implements AlertPlayer {
  int plays = 0;

  @override
  Future<void> play() {
    plays++;
    throw StateError('sync');
  }

  @override
  Future<void> enable() => throw StateError('sync');
}
