// `package:http` è una dipendenza transitiva di supabase_flutter (nessuna nuova dipendenza).
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:admin/riders/rider_models.dart';
import 'package:admin/riders/riders_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// Risponde in base al percorso; registra le richieste.
class RoutedHttp extends http.BaseClient {
  RoutedHttp(this.routes, {this.failing = const {}});

  final Map<String, Object> routes;

  /// Percorsi che rispondono con un errore PostgREST (400).
  final Set<String> failing;
  final List<http.Request> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request as http.Request);
    final fail = failing.contains(request.url.path);
    final body = fail
        ? {'code': 'P0001', 'message': 'forbidden', 'details': null, 'hint': null}
        : routes[request.url.path] ?? <Object>[];
    return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), fail ? 400 : 200,
        headers: {'content-type': 'application/json'}, request: request);
  }

  http.Request at(String path) => requests.singleWhere((r) => r.url.path == path);
}

(SupabaseRidersRepository, RoutedHttp) repoWith(Map<String, Object> routes, {Set<String> failing = const {}}) {
  final fake = RoutedHttp(routes, failing: failing);
  final client = SupabaseClient('https://example.supabase.co', 'anon-key', httpClient: fake);
  addTearDown(client.dispose);
  return (SupabaseRidersRepository(client, clock: () => DateTime.utc(2026, 12, 10, 12)), fake);
}

const deliveryRow = {
  'id': 'o1', 'location_id': 'l1', 'customer_name': 'Mario', 'address': 'Via Roma 1', 'rider_id': 'r1',
  'rider_shift_id': 's1', 'rider_claimed_at': '2026-12-10T18:00:00Z', 'total': 12.5, 'dest_lat': 40.3, 'dest_lng': 18.1,
};

void main() {
  test('ridersRepositoryProvider va sovrascritto', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(() => c.read(ridersRepositoryProvider), throwsA(anything));
  });

  test('activeDeliveries: solo in_consegna, colonne minime (niente telefono/note), posizione unita per ordine', () async {
    final (repo, h) = repoWith({
      '/rest/v1/orders': [deliveryRow, {...deliveryRow, 'id': 'o2'}],
      '/rest/v1/rider_locations': [
        {'order_id': 'o1', 'lat': 40.1, 'lng': 18.0, 'accuracy_m': null, 'recorded_at': '2026-12-10T18:05:00Z'}
      ],
    });
    final list = await repo.activeDeliveries();
    final q = h.at('/rest/v1/orders').url.queryParameters;
    expect(q['status'], 'eq.in_consegna');
    expect(q['select'],
        'id,location_id,customer_name,address,rider_id,rider_shift_id,rider_claimed_at,total,dest_lat,dest_lng');
    expect(q['order'], 'rider_claimed_at.asc.nullslast');
    expect(h.at('/rest/v1/rider_locations').url.queryParameters['select'], 'order_id,lat,lng,accuracy_m,recorded_at');
    expect(list.map((d) => (d.orderId, d.position?.lat)), [('o1', 40.1), ('o2', null)]);
  });

  test('overview: turni aperti o degli ultimi 7 giorni, nomi dei rider, sedi', () async {
    final (repo, h) = repoWith({
      '/rest/v1/rider_shifts': [
        {'id': 's1', 'rider_id': 'r1', 'location_id': 'l1', 'started_at': '2026-12-10T17:00:00Z', 'ended_at': null}
      ],
      '/rest/v1/rpc/location_riders': [
        {'id': 'r1', 'full_name': 'Luca', 'location_id': 'l1'},
        {'id': 'r2', 'full_name': null, 'location_id': 'l1'},
        {'id': 'r3', 'full_name': '  ', 'location_id': 'l1'},
      ],
      '/rest/v1/locations': [
        {'id': 'l1', 'name': 'Lequile', 'orders_enabled': true, 'orders_supported': true}
      ],
    });
    final o = await repo.overview();
    final q = h.at('/rest/v1/rider_shifts').url.queryParameters;
    expect(q['or'], '(ended_at.is.null,started_at.gte."2026-12-03T12:00:00.000Z")');
    expect(q['order'], 'started_at.desc.nullslast');
    // nomi dalla RPC location_riders (staff della sede e admin), mai da profiles
    expect(h.at('/rest/v1/rpc/location_riders').method, 'POST');
    expect(h.requests.where((r) => r.url.path == '/rest/v1/profiles'), isEmpty);
    expect(o.shifts.single.isOpen, isTrue);
    expect(o.riderNames, {'r1': 'Luca'});
    expect(o.locations.single.name, 'Lequile');
  });

  test('overview: se location_riders fallisce, la pagina funziona lo stesso (nomi vuoti = nome corto)', () async {
    final (repo, _) = repoWith({
      '/rest/v1/rider_shifts': [
        {'id': 's1', 'rider_id': 'r1', 'location_id': 'l1', 'started_at': '2026-12-10T17:00:00Z', 'ended_at': null}
      ],
      '/rest/v1/locations': [
        {'id': 'l1', 'name': 'Lequile', 'orders_enabled': true, 'orders_supported': true}
      ],
    }, failing: {'/rest/v1/rpc/location_riders'});
    final o = await repo.overview();
    expect(o.riderNames, isEmpty);
    expect(o.shifts.single.riderId, 'r1');
    expect(riderLabel('r1', o.riderNames), startsWith('Rider '));
  });

  test('overview: gli errori delle altre letture non vengono nascosti', () async {
    final (repo, _) = repoWith({}, failing: {'/rest/v1/rider_shifts'});
    await expectLater(repo.overview(), throwsA(isA<PostgrestException>()));
  });

  test('release_delivery e close_rider_shift: RPC con i parametri esatti (si chiude il turno visto)', () async {
    final (repo, h) = repoWith({});
    await repo.releaseDelivery('o1');
    await repo.closeShift('s1');
    expect(h.at('/rest/v1/rpc/release_delivery').method, 'POST');
    expect(jsonDecode(h.at('/rest/v1/rpc/release_delivery').body), {'p_order_id': 'o1'});
    expect(jsonDecode(h.at('/rest/v1/rpc/close_rider_shift').body), {'p_shift_id': 's1'});
    expect(h.requests.where((r) => r.url.path == '/rest/v1/rpc/close_shift'), isEmpty);
  });

  test('positions: una sola lettura di rider_locations, per ordine', () async {
    final (repo, h) = repoWith({
      '/rest/v1/rider_locations': [
        {'order_id': 'o1', 'lat': 40.1, 'lng': 18.0, 'accuracy_m': 12, 'recorded_at': '2026-12-10T18:05:00Z'}
      ],
    });
    final p = await repo.positions();
    expect(h.requests.map((r) => r.url.path), ['/rest/v1/rider_locations']);
    expect(h.at('/rest/v1/rider_locations').url.queryParameters['select'], 'order_id,lat,lng,accuracy_m,recorded_at');
    expect(p.keys, ['o1']);
    expect(p['o1']!.lat, 40.1);
  });

  test('RidersOverview.withPositions: sostituisce solo le posizioni', () {
    final o = RidersOverview(
      shifts: const [],
      deliveries: [
        ActiveDelivery.fromJson(deliveryRow),
        ActiveDelivery.fromJson({...deliveryRow, 'id': 'o2'}).withPosition(RiderPosition.fromJson(
            {'order_id': 'o2', 'lat': 1, 'lng': 2, 'accuracy_m': null, 'recorded_at': '2026-12-10T18:00:00Z'})),
      ],
      riderNames: const {'r1': 'Luca'},
      locations: const [],
    );
    final n = o.withPositions({
      'o1': RiderPosition.fromJson({'order_id': 'o1', 'lat': 5, 'lng': 6, 'accuracy_m': null, 'recorded_at': '2026-12-10T18:01:00Z'}),
    });
    expect(n.deliveries.map((d) => (d.orderId, d.position?.lat)), [('o1', 5.0), ('o2', null)]);
    expect(n.riderNames, {'r1': 'Luca'});
  });

  test('report: righe e riepilogo dalle due RPC', () async {
    final (repo, h) = repoWith({
      '/rest/v1/rpc/shift_report_rows': [
        {
          'order_id': 'o1', 'status': 'completato', 'customer_name': 'Mario', 'address': 'Via Roma',
          'claimed_at': '2026-12-10T18:00:00Z', 'delivered_at': '2026-12-10T18:20:00Z',
          'duration_seconds': 1200, 'total': 12.5, 'paid_with': 'cash',
        }
      ],
      '/rest/v1/rpc/shift_report_summary': {
        'shift_id': 's1', 'started_at': '2026-12-10T17:00:00Z', 'ended_at': null, 'partial': true,
        'deliveries': 1, 'avg_duration_seconds': 1200, 'cash_total': 12.5, 'pos_total': 0,
        'unspecified_total': 0, 'cancelled': 0, 'in_progress': 0,
      },
    });
    final r = await repo.report('s1');
    expect(jsonDecode(h.at('/rest/v1/rpc/shift_report_rows').body), {'p_shift_id': 's1'});
    expect(jsonDecode(h.at('/rest/v1/rpc/shift_report_summary').body), {'p_shift_id': 's1'});
    expect((r.rows.single.paidWith, r.summary.cashCents, r.summary.partial), (PaidWith.cash, 1250, true));
  });
}
