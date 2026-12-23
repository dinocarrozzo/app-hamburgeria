import 'dart:async';

import 'package:customer/checkout/delivery_zones.dart';
import 'package:customer/checkout/location_fix.dart';
import 'package:customer/orders/orders_models.dart';
import 'package:customer/orders/orders_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'menu_fixtures.dart';

/// Errore P0001 come quelli delle RPC (codice nudo nel messaggio).
PostgrestException rpcError(String code, {String? details}) =>
    PostgrestException(message: code, code: 'P0001', details: details);

const zoneLequileId = 'cccccccc-0000-4000-8000-000000000001';
const zoneLecceId = 'cccccccc-0000-4000-8000-000000000002';
const zoneFallbackId = 'cccccccc-0000-4000-8000-000000000009';

const zoneLequile = DeliveryZone(id: zoneLequileId, name: 'Lequile', feeCents: 300, minOrderCents: 1000, sortOrder: 1);
const zoneLecce = DeliveryZone(id: zoneLecceId, name: 'Lecce', feeCents: 300, minOrderCents: 2000, sortOrder: 2);
const zoneFallback = DeliveryZone(
    id: zoneFallbackId, name: 'Fuori zona', feeCents: 500, minOrderCents: 2000, sortOrder: 99, isFallback: true);

class FakeDeliveryZonesRepository implements DeliveryZonesRepository {
  FakeDeliveryZonesRepository([Map<String, List<DeliveryZone>>? zones])
      : zones = zones ?? {lequileId: [zoneFallback, zoneLecce, zoneLequile]};

  Map<String, List<DeliveryZone>> zones;
  Object? error;
  Completer<void>? gate;
  final List<String> calls = [];

  @override
  Future<List<DeliveryZone>> activeZones(String locationId) async {
    calls.add(locationId);
    await gate?.future;
    if (error != null) throw error!;
    return zones[locationId] ?? const [];
  }
}

const order1Id = 'dddddddd-0000-4000-8000-000000000001';

Map<String, dynamic> orderRow({
  String id = order1Id,
  String status = 'nuovo',
  String type = 'delivery',
  String timeMode = 'asap',
  String? requested,
  String? promised,
  String? opensAt,
  String createdAt = '2026-12-16T19:55:12.123456+00:00',
  num total = 15.5,
}) =>
    {
      'id': id,
      'location_id': lequileId,
      'location_name': 'Lequile',
      'type': type,
      'status': status,
      'time_mode': timeMode,
      'requested_time': requested,
      'promised_time': promised,
      'opens_at': opensAt,
      'subtotal': total - (type == 'delivery' ? 3 : 0),
      'delivery_fee': type == 'delivery' ? 3 : 0,
      'total': total,
      'customer_name': 'Mario Rossi',
      'phone': '+39 333 1234567',
      'email': 'mario@posta.it',
      'address': type == 'delivery' ? 'Via Roma 3' : null,
      'address_notes': null,
      'note': null,
      'created_at': createdAt,
      'delivered_at': null,
      'rider_assigned': false,
      'items': [
        {
          'product_name': 'BigBacon Cheese',
          'quantity': 1,
          'unit_price': 9,
          'addons': [
            {'option_id': 'o-doppio', 'name': 'Doppio burger', 'price': 4}
          ],
          'removed_ingredients': ['Cipolla rossa caramellata'],
          'is_reward': false,
        },
        {
          'product_name': 'Bibita omaggio',
          'quantity': 1,
          'unit_price': 0,
          'addons': null,
          'removed_ingredients': null,
          'is_reward': true,
        },
      ],
    };

class FakeOrdersRepository implements OrdersRepository {
  final List<Map<String, dynamic>> placeCalls = [];
  final List<({String? before, String? beforeId, int limit})> listCalls = [];
  final List<String> detailCalls = [];
  final List<String> cancelCalls = [];

  /// Errori da lanciare in ordine a ogni `placeOrder` (null = riuscito).
  final List<Object?> placeErrors = [];
  Completer<void>? placeGate;
  String placedId = order1Id;

  /// Tutti gli ordini, dal più recente (le pagine si tagliano col cursore).
  List<Map<String, dynamic>> rows = [orderRow()];
  Object? listError;
  Object? detailError;
  Object? cancelError;
  final changesController = StreamController<void>.broadcast();
  final List<String> changesUsers = [];

  @override
  Future<String> placeOrder(Map<String, dynamic> params) async {
    placeCalls.add(params);
    await placeGate?.future;
    if (placeErrors.isNotEmpty) {
      final e = placeErrors.removeAt(0);
      if (e != null) throw e;
    }
    return placedId;
  }

  @override
  Future<List<CustomerOrder>> myOrders({int limit = 20, String? before, String? beforeId}) async {
    listCalls.add((before: before, beforeId: beforeId, limit: limit));
    if (listError != null) throw listError!;
    var start = 0;
    if (before != null) {
      start = rows.indexWhere((r) => r['created_at'] == before && r['id'] == beforeId) + 1;
    }
    return [for (final r in rows.skip(start).take(limit)) CustomerOrder.fromJson(r)];
  }

  @override
  Future<CustomerOrder> myOrder(String id) async {
    detailCalls.add(id);
    if (detailError != null) throw detailError!;
    for (final r in rows) {
      if (r['id'] == id) return CustomerOrder.fromJson(r);
    }
    throw rpcError('order_not_found');
  }

  @override
  Future<void> cancel(String id) async {
    cancelCalls.add(id);
    if (cancelError != null) throw cancelError!;
    for (final r in rows) {
      if (r['id'] == id) r['status'] = 'annullato';
    }
  }

  @override
  Stream<void> changes(String userId) {
    changesUsers.add(userId);
    return changesController.stream;
  }
}

class FakeLocationFix implements LocationFix {
  LocationFixResult result = const LocationFound(40.31, 18.12, 25);
  int calls = 0;

  @override
  Future<LocationFixResult> current() async {
    calls++;
    return result;
  }
}
