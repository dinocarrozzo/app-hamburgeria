import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../orders/order_models.dart' show LocationInfo;
import 'rider_models.dart';

/// Quadro della sezione "Rider e report".
class RidersOverview {
  const RidersOverview({
    required this.shifts,
    required this.deliveries,
    required this.riderNames,
    required this.locations,
  });

  /// Turni aperti e turni iniziati negli ultimi 7 giorni, i più recenti prima.
  final List<RiderShift> shifts;

  /// Consegne `in_consegna` (con l'ultima posizione del rider, se c'è).
  final List<ActiveDelivery> deliveries;

  /// Nomi dei rider per id, da `location_riders()` (staff: rider della sua sede; admin: tutti).
  /// Vuoto se la lettura fallisce: la pagina mostra allora un codice breve (decisions §18).
  final Map<String, String> riderNames;
  final List<LocationInfo> locations;
}

/// Turni, consegne in corso, posizioni e report. Lo staff vede solo la propria sede (RLS e
/// controlli delle RPC), l'admin tutto.
abstract class RidersRepository {
  Future<RidersOverview> overview();

  /// Consegne in corso con l'ultima posizione del rider (per la mappa).
  Future<List<ActiveDelivery>> activeDeliveries();

  /// Un segnale a ogni cambiamento di `orders` o `rider_locations` (Realtime) e a ogni
  /// (ri)connessione; la pagina ricarica tutto (con polling di riserva).
  Stream<void> changes();

  Future<void> releaseDelivery(String orderId);
  Future<void> closeShift(String riderId);
  Future<ShiftReport> report(String shiftId);
}

/// Sovrascritto in `main.dart` (e nei test).
final ridersRepositoryProvider = Provider<RidersRepository>(
  (ref) => throw UnimplementedError('ridersRepositoryProvider non sovrascritto'),
);

class SupabaseRidersRepository implements RidersRepository {
  SupabaseRidersRepository(this._client, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final SupabaseClient _client;
  final DateTime Function() _clock;
  int _channelSeq = 0;

  static const _deliveryColumns =
      'id, location_id, customer_name, address, rider_id, rider_shift_id, rider_claimed_at, total, dest_lat, dest_lng';

  @override
  Future<RidersOverview> overview() async {
    final since = _clock().toUtc().subtract(const Duration(days: 7)).toIso8601String();
    final results = await Future.wait<Object>([
      _client
          .from('rider_shifts')
          .select('id, rider_id, location_id, started_at, ended_at')
          .or('ended_at.is.null,started_at.gte."$since"')
          .order('started_at', ascending: false)
          .limit(300),
      activeDeliveries(),
      _riderNames(),
      _client
          .from('locations')
          .select('id, name, orders_enabled, orders_supported')
          .order('name', ascending: true),
    ]);
    final names = results[2] as Map<String, String>;
    return RidersOverview(
      shifts: [for (final r in results[0] as List) RiderShift.fromJson(r as Map<String, dynamic>)],
      deliveries: results[1] as List<ActiveDelivery>,
      riderNames: names,
      locations: [for (final r in results[3] as List) LocationInfo.fromJson(r as Map<String, dynamic>)],
    );
  }

  /// Nomi dei rider dalla RPC `location_riders()` (0017: staff della propria sede e admin; solo
  /// id, nome e sede). Se la chiamata fallisce la pagina resta utilizzabile: mappa vuota e la
  /// pagina mostra il nome corto `Rider <codice>` (decisions §18).
  Future<Map<String, String>> _riderNames() async {
    try {
      final rows = await _client.rpc<List<dynamic>>('location_riders');
      return {
        for (final r in rows.cast<Map<String, dynamic>>())
          if ((r['full_name'] as String?)?.trim().isNotEmpty ?? false) r['id'] as String: (r['full_name'] as String).trim(),
      };
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<List<ActiveDelivery>> activeDeliveries() async {
    final results = await Future.wait<List<Map<String, dynamic>>>([
      _client
          .from('orders')
          .select(_deliveryColumns)
          .eq('status', 'in_consegna')
          .order('rider_claimed_at', ascending: true)
          .limit(300),
      _client.from('rider_locations').select('order_id, lat, lng, accuracy_m, recorded_at').limit(1000),
    ]);
    final positions = {
      for (final p in results[1]) p['order_id'] as String: RiderPosition.fromJson(p),
    };
    return [
      for (final r in results[0]) ActiveDelivery.fromJson(r).withPosition(positions[r['id']]),
    ];
  }

  @override
  Stream<void> changes() {
    RealtimeChannel? channel;
    late final StreamController<void> controller;
    void signal() {
      if (!controller.isClosed) controller.add(null);
    }

    controller = StreamController<void>(
      onListen: () {
        channel = _client
            .channel('admin-riders-${_channelSeq++}')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'orders',
              callback: (_) => signal(),
            )
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'rider_locations',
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

  @override
  Future<void> releaseDelivery(String orderId) =>
      _client.rpc('release_delivery', params: {'p_order_id': orderId});

  @override
  Future<void> closeShift(String riderId) => _client.rpc('close_shift', params: {'p_rider_id': riderId});

  @override
  Future<ShiftReport> report(String shiftId) async {
    final params = {'p_shift_id': shiftId};
    final results = await Future.wait<dynamic>([
      _client.rpc('shift_report_rows', params: params),
      _client.rpc('shift_report_summary', params: params),
    ]);
    return ShiftReport(
      ShiftReportSummary.fromJson(results[1] as Map<String, dynamic>),
      [for (final r in results[0] as List) ShiftReportRow.fromJson(r as Map<String, dynamic>)],
    );
  }
}
