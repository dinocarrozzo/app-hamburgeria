// `package:http` è una dipendenza transitiva di supabase_flutter (nessuna nuova dipendenza):
// serve solo per iniettare un client HTTP finto nel SupabaseClient reale.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:admin/orders/orders_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// Risponde con corpi JSON prestabiliti e registra le richieste.
class _FakeHttp extends http.BaseClient {
  _FakeHttp(this.body);

  final Object body;
  final List<http.BaseRequest> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), 200,
        headers: {'content-type': 'application/json'}, request: request);
  }
}

(SupabaseOrdersRepository, _FakeHttp) repoReturning(Object body) {
  final fake = _FakeHttp(body);
  final client = SupabaseClient('https://example.supabase.co', 'anon-key', httpClient: fake);
  addTearDown(client.dispose);
  return (SupabaseOrdersRepository(client), fake);
}

void main() {
  test('elenco ordini: più recenti prima (created_at desc), con le righe e un limite', () async {
    final (repo, http) = repoReturning(<Object>[]);
    await repo.fetchOrders();
    final url = http.requests.single.url;
    expect(url.path, '/rest/v1/orders');
    expect(url.queryParameters['order'], 'created_at.desc.nullslast');
    expect(url.queryParameters['select'], '*,order_items(*)');
    expect(url.queryParameters['limit'], '500');
    expect(url.queryParameters['or'], startsWith('(status.not.in.(completato,annullato),created_at.gte.'));
  });

  test('sedi: ordinate per nome crescente (il default di supabase è decrescente)', () async {
    final (repo, http) = repoReturning(<Object>[]);
    await repo.loadLocations();
    final url = http.requests.single.url;
    expect(url.path, '/rest/v1/locations');
    expect(url.queryParameters['order'], 'name.asc.nullslast');
  });
}
