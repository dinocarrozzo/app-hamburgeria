// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:admin/zones/zone_models.dart';
import 'package:admin/zones/zone_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

class FakeHttp extends http.BaseClient {
  FakeHttp(this.body);

  final Object body;
  final List<http.BaseRequest> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), 200,
        headers: {'content-type': 'application/json'}, request: request);
  }
}

(SupabaseZoneRepository, FakeHttp) repoReturning(Object body) {
  final fake = FakeHttp(body);
  final client = SupabaseClient('https://example.supabase.co', 'anon-key', httpClient: fake);
  addTearDown(client.dispose);
  return (SupabaseZoneRepository(client), fake);
}

http.Request only(FakeHttp h) => h.requests.single as http.Request;

void main() {
  test('zoneRepositoryProvider va sovrascritto', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(() => c.read(zoneRepositoryProvider), throwsA(anything));
  });

  test('list: GET delivery_zones della sede, per ordine e nome', () async {
    final (repo, h) = repoReturning([
      {'id': 'z1', 'location_id': 'l1', 'name': 'A', 'fee': 2, 'min_order': 0, 'sort_order': 0,
       'active': false, 'is_fallback': false}
    ]);
    final zones = await repo.list('l1');
    final req = only(h);
    expect(req.method, 'GET');
    expect(req.url.path, '/rest/v1/delivery_zones');
    expect(req.url.queryParameters['select'],
        'id,location_id,name,fee,min_order,sort_order,active,is_fallback');
    expect(req.url.queryParameters['location_id'], 'eq.l1');
    expect(req.url.queryParameters['order'], contains('sort_order.asc'));
    expect(zones.single.active, false);
  });

  test('save nuova: POST con sede e importi', () async {
    final (repo, h) = repoReturning(<Object>[]);
    await repo.save(const ZoneItem(locationId: 'l1', name: 'B', feeCents: 250, minOrderCents: 1000));
    final req = only(h);
    expect(req.method, 'POST');
    expect(jsonDecode(req.body), containsPair('fee', 2.5));
    expect(jsonDecode(req.body), containsPair('location_id', 'l1'));
  });

  test('save esistente: PATCH per id, senza sede né fuori zona', () async {
    final (repo, h) = repoReturning([{'id': 'z1'}]);
    await repo.save(const ZoneItem(id: 'z1', locationId: 'l1', name: 'B', feeCents: 0, minOrderCents: 0));
    final req = only(h);
    expect(req.method, 'PATCH');
    expect(req.url.queryParameters['id'], 'eq.z1');
    expect(jsonDecode(req.body), isNot(contains('location_id')));
    expect(jsonDecode(req.body), isNot(contains('is_fallback')));
  });

  test('save esistente senza righe toccate (RLS): errore, non finto successo', () async {
    final (repo, _) = repoReturning(<Object>[]);
    expect(
        () => repo.save(const ZoneItem(id: 'z1', locationId: 'l1', name: 'B', feeCents: 0, minOrderCents: 0)),
        throwsA(anything));
  });

  test('delete: DELETE per id, errore se nessuna riga', () async {
    final (repo, h) = repoReturning([{'id': 'z1'}]);
    await repo.delete('z1');
    expect(only(h).method, 'DELETE');
    expect(only(h).url.queryParameters['id'], 'eq.z1');
    final (repo2, _) = repoReturning(<Object>[]);
    expect(() => repo2.delete('z1'), throwsA(anything));
  });

  test('locations: GET locations ordinate per nome', () async {
    final (repo, h) = repoReturning([
      {'id': 'l1', 'name': 'Lequile', 'orders_enabled': true, 'orders_supported': true}
    ]);
    expect((await repo.locations()).single.name, 'Lequile');
    expect(only(h).url.path, '/rest/v1/locations');
  });

  group('describeZoneError', () {
    PostgrestException e(String code, [String m = 'x']) => PostgrestException(message: m, code: code);
    test('messaggi italiani, mai testo grezzo', () {
      expect(describeZoneError(e('23505')), contains('già'));
      expect(describeZoneError(e('23514')), 'Valore fuori dai limiti consentiti');
      expect(describeZoneError(e('42501')), 'Operazione non consentita');
      expect(describeZoneError(StateError('boom')), 'Operazione non riuscita. Riprova.');
      expect(describeZoneError(e('XX', 'raw secret')), isNot(contains('raw')));
    });
  });
}
