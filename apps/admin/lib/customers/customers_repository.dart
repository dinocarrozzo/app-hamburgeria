import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../orders/order_models.dart' show LocationInfo;
import 'customer_models.dart';

/// Report e segmenti dei clienti: solo lettura e solo admin (le RPC di 0030 rifiutano gli altri).
abstract class CustomersRepository {
  /// Periodo in giorni, estremi compresi (conta solo la data).
  Future<CustomerDashboard> dashboard(DateTime from, DateTime to, {String? locationId});
  Future<CustomerPage> list(CustomerFilter filter, {required int limit, required int offset});
  Future<CustomerDetail> detail(String id);
  Future<List<SegmentCount>> segments();
  Future<List<LocationInfo>> locations();
}

/// Sovrascritto in `main.dart` (e nei test).
final customersRepositoryProvider = Provider<CustomersRepository>(
  (ref) => throw UnimplementedError('customersRepositoryProvider non sovrascritto'),
);

class SupabaseCustomersRepository implements CustomersRepository {
  SupabaseCustomersRepository(this._client);

  final SupabaseClient _client;

  Map<String, dynamic> _map(Object? r) => Map<String, dynamic>.from(r as Map);

  @override
  Future<CustomerDashboard> dashboard(DateTime from, DateTime to, {String? locationId}) async =>
      CustomerDashboard.fromJson(_map(await _client.rpc('customer_dashboard',
          params: {'p_from': isoDate(from), 'p_to': isoDate(to), 'p_location_id': locationId})));

  @override
  Future<CustomerPage> list(CustomerFilter filter, {required int limit, required int offset}) async =>
      CustomerPage.fromJson(_map(await _client.rpc('customer_list', params: {
        'p_search': filter.search,
        'p_location_id': filter.locationId,
        'p_segment': filter.segment?.db,
        'p_consent': filter.consent,
        'p_sort': filter.sort.db,
        'p_limit': limit,
        'p_offset': offset,
      })));

  @override
  Future<CustomerDetail> detail(String id) async =>
      CustomerDetail.fromJson(_map(await _client.rpc('customer_detail', params: {'p_user_id': id})));

  @override
  Future<List<SegmentCount>> segments() async => SegmentCount.listFromJson(await _client.rpc('customer_segments'));

  @override
  Future<List<LocationInfo>> locations() async {
    final rows = await _client
        .from('locations')
        .select('id, name, orders_enabled, orders_supported')
        .order('name', ascending: true);
    return [for (final r in rows) LocationInfo.fromJson(r)];
  }
}
