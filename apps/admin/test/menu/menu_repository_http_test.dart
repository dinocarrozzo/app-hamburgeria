// `package:http` è una dipendenza transitiva di supabase_flutter (nessuna nuova dipendenza):
// serve solo per iniettare un client HTTP finto nel SupabaseClient reale.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:admin/menu/menu_models.dart';
import 'package:admin/menu/menu_repository.dart';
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

(SupabaseMenuRepository, _FakeHttp) repoReturning(Object body) {
  final fake = _FakeHttp(body);
  final client = SupabaseClient('https://example.supabase.co', 'anon-key', httpClient: fake);
  addTearDown(client.dispose);
  return (SupabaseMenuRepository(client), fake);
}

void main() {
  test('le liste sono ordinate in modo crescente (il default di supabase è decrescente)', () async {
    final (r1, h1) = repoReturning(<Object>[]);
    await r1.categories();
    expect(h1.requests.single.url.queryParameters['order'], 'sort_order.asc.nullslast,name.asc.nullslast');
    final (r2, h2) = repoReturning(<Object>[]);
    await r2.products();
    expect(h2.requests.single.url.queryParameters['order'], 'name.asc.nullslast');
    final (r3, h3) = repoReturning(<Object>[]);
    await r3.locations();
    expect(h3.requests.single.url.queryParameters['order'], 'name.asc.nullslast');
  });

  group('zero righe toccate -> errore (RLS o riga sparita), mai un finto successo', () {
    final cases = <String, Future<void> Function(SupabaseMenuRepository)>{
      'deleteCategory': (r) => r.deleteCategory('c1'),
      'deleteProduct': (r) => r.deleteProduct('p1'),
      'removeFromLocation': (r) => r.removeFromLocation(locationId: 'l1', productId: 'p1'),
    };
    cases.forEach((name, call) {
      test('$name: [] -> StateError, riga -> ok, e chiede la rappresentazione', () async {
        final (empty, emptyHttp) = repoReturning(<Object>[]);
        await expectLater(call(empty), throwsStateError);
        expect(emptyHttp.requests.single.method, 'DELETE');
        expect(emptyHttp.requests.single.headers['Prefer'], contains('return=representation'));

        final (full, _) = repoReturning([
          {'id': 'x'}
        ]);
        await call(full); // non lancia
      });
    });

    test('saveCategory in modifica: [] -> errore; riga -> ok', () async {
      final (empty, emptyHttp) = repoReturning(<Object>[]);
      await expectLater(
          empty.saveCategory(const CategoryDraft(id: 'c1', name: 'Panini')), throwsStateError);
      expect(emptyHttp.requests.single.method, 'PATCH');
      final (full, _) = repoReturning([
        {'id': 'c1'}
      ]);
      await full.saveCategory(const CategoryDraft(id: 'c1', name: 'Panini'));
    });
  });

  group('setLocationPrice', () {
    test('nessuna riga -> product_not_in_location, mostrato in italiano', () async {
      final (repo, _) = repoReturning(<Object>[]);
      Object? error;
      try {
        await repo.setLocationPrice(locationId: 'l1', productId: 'p1', priceOverrideCents: 250);
      } catch (e) {
        error = e;
      }
      expect(error, isA<PostgrestException>());
      expect((error as PostgrestException).message, 'product_not_in_location');
      expect(describeMenuError(error), 'Prodotto non presente in questa sede');
    });

    test('con riga: PATCH filtrato per sede e prodotto, prezzo e null inviati esatti', () async {
      final (repo, http1) = repoReturning([
        {'product_id': 'p1'}
      ]);
      await repo.setLocationPrice(locationId: 'l1', productId: 'p1', priceOverrideCents: 250);
      final req = http1.requests.single as http.Request;
      expect(req.method, 'PATCH');
      expect(req.url.queryParameters['location_id'], 'eq.l1');
      expect(req.url.queryParameters['product_id'], 'eq.p1');
      expect(jsonDecode(req.body), {'price_override': 2.5});

      final (repo2, http2) = repoReturning([
        {'product_id': 'p1'}
      ]);
      await repo2.setLocationPrice(locationId: 'l1', productId: 'p1');
      expect(jsonDecode((http2.requests.single as http.Request).body), {'price_override': null});
    });
  });
}
