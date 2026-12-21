import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/expect_row.dart';
import '../orders/order_models.dart' show LocationInfo;
import 'zone_models.dart';

/// Accesso alle zone di consegna. Scrittura solo admin (RLS di 0021: `delivery_zones_admin_write`);
/// l'admin legge anche le zone non attive.
abstract class ZoneRepository {
  Future<List<ZoneItem>> list(String locationId);

  /// Update se la zona ha un id, insert altrimenti.
  Future<void> save(ZoneItem item);
  Future<void> delete(String id);
  Future<List<LocationInfo>> locations();
}

/// Sovrascritto in `main.dart` (e nei test).
final zoneRepositoryProvider = Provider<ZoneRepository>(
  (ref) => throw UnimplementedError('zoneRepositoryProvider non sovrascritto'),
);

const _genericError = 'Operazione non riuscita. Riprova.';

/// Messaggi italiani per gli errori delle zone; mai testo grezzo.
String describeZoneError(Object error) {
  if (error is! PostgrestException) return _genericError;
  if (error.code == '23505') return 'Esiste già una zona con questo nome in questa sede';
  if (error.code == '23514') return 'Valore fuori dai limiti consentiti';
  if (error.code == '42501' || error.message.trim() == 'forbidden') {
    return 'Operazione non consentita';
  }
  return _genericError;
}

class SupabaseZoneRepository implements ZoneRepository {
  SupabaseZoneRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<List<ZoneItem>> list(String locationId) async {
    final rows = await _client
        .from('delivery_zones')
        .select('id, location_id, name, fee, min_order, sort_order, active, is_fallback')
        .eq('location_id', locationId)
        .order('sort_order', ascending: true)
        .order('name', ascending: true);
    return [for (final r in rows) ZoneItem.fromJson(r)];
  }

  @override
  Future<void> save(ZoneItem item) async {
    final id = item.id;
    if (id == null) {
      await _client.from('delivery_zones').insert(item.toRow());
    } else {
      await expectRow(_client.from('delivery_zones').update(item.toUpdate()).eq('id', id).select('id'));
    }
  }

  @override
  Future<void> delete(String id) =>
      expectRow(_client.from('delivery_zones').delete().eq('id', id).select('id'));

  @override
  Future<List<LocationInfo>> locations() async {
    final rows = await _client
        .from('locations')
        .select('id, name, orders_enabled, orders_supported')
        .order('name', ascending: true);
    return [for (final r in rows) LocationInfo.fromJson(r)];
  }
}
