// `package:http` è una dipendenza transitiva di supabase_flutter (nessuna nuova dipendenza):
// serve solo per iniettare un client HTTP finto nel SupabaseClient reale.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:admin/news/news_models.dart';
import 'package:admin/news/news_repository.dart';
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

(SupabaseNewsRepository, FakeHttp) repoReturning(Object body) {
  final fake = FakeHttp(body);
  final client = SupabaseClient('https://example.supabase.co', 'anon-key', httpClient: fake);
  addTearDown(client.dispose);
  return (SupabaseNewsRepository(client), fake);
}

http.Request only(FakeHttp h) => h.requests.single as http.Request;

void main() {
  test('newsRepositoryProvider va sovrascritto', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(() => c.read(newsRepositoryProvider), throwsA(anything));
  });

  group('list', () {
    test('GET su news, colonne esatte, più recenti prima; le righe diventano NewsItem', () async {
      final (repo, h) = repoReturning([
        {
          'id': 'n1', 'title': 'T', 'body': 'B', 'image_url': null, 'location_id': 'l1',
          'published_at': '2026-12-24T19:30:00+00:00',
        }
      ]);
      final items = await repo.list();
      final req = only(h);
      expect(req.method, 'GET');
      expect(req.url.path, '/rest/v1/news');
      expect(req.url.queryParameters['select'], 'id,title,body,image_url,location_id,published_at');
      expect(req.url.queryParameters['order'], 'published_at.desc.nullslast');
      expect(req.headers['apikey'], 'anon-key');
      expect(req.headers['Authorization'], 'Bearer anon-key');
      expect((items.single.id, items.single.locationId), ('n1', 'l1'));
      expect(items.single.publishedAt, DateTime.utc(2026, 12, 24, 19, 30));
    });
  });

  group('save', () {
    test('insert "Pubblica subito": POST senza published_at e senza id', () async {
      final (repo, h) = repoReturning({'id': 'n9'});
      final id = await repo.save(const NewsItem(title: ' Ciao ', body: 'Testo', imageUrl: '', locationId: null));
      expect(id, 'n9', reason: 'serve per il collegamento della notifica');
      final req = only(h);
      expect(req.url.queryParameters['select'], 'id');
      expect(req.method, 'POST');
      expect(req.url.path, '/rest/v1/news');
      expect(jsonDecode(req.body), {'title': 'Ciao', 'body': 'Testo', 'image_url': null, 'location_id': null});
      expect(req.headers['Content-Type'], contains('application/json'));
      expect(req.headers['apikey'], 'anon-key');
    });

    test('insert programmata: published_at in UTC ISO', () async {
      final (repo, h) = repoReturning({'id': 'n9'});
      await repo.save(NewsItem(title: 't', body: 'b', locationId: 'l1', publishedAt: DateTime.parse('2026-12-24T20:30:00+01:00')));
      expect(jsonDecode(only(h).body), {
        'title': 't', 'body': 'b', 'image_url': null, 'location_id': 'l1', 'published_at': '2026-12-24T19:30:00.000Z',
      });
    });

    test('update: PATCH filtrato per id, chiede le righe toccate; la data invariata è la stessa in UTC', () async {
      final (repo, h) = repoReturning([
        {'id': 'n1'}
      ]);
      await repo.save(NewsItem(id: 'n1', title: 't', body: 'b', publishedAt: DateTime.utc(2026, 1, 2, 3)));
      final req = only(h);
      expect(req.method, 'PATCH');
      expect(req.url.queryParameters['id'], 'eq.n1');
      expect(req.url.queryParameters['select'], 'id');
      expect(req.headers['Prefer'], contains('return=representation'));
      expect(jsonDecode(req.body)['published_at'], '2026-01-02T03:00:00.000Z');
      expect((jsonDecode(req.body) as Map).containsKey('id'), isFalse);
    });

    test('update su zero righe (RLS o riga sparita) -> StateError', () async {
      final (repo, _) = repoReturning(<Object>[]);
      await expectLater(repo.save(const NewsItem(id: 'n1', title: 't', body: 'b')), throwsStateError);
    });
  });

  group('delete', () {
    test('DELETE filtrato per id con rappresentazione; zero righe -> StateError', () async {
      final (ok, h) = repoReturning([
        {'id': 'n1'}
      ]);
      await ok.delete('n1');
      final req = only(h);
      expect(req.method, 'DELETE');
      expect(req.url.queryParameters['id'], 'eq.n1');
      expect(req.headers['Prefer'], contains('return=representation'));

      final (empty, _) = repoReturning(<Object>[]);
      await expectLater(empty.delete('n1'), throwsStateError);
    });
  });

  test('locations: sedi ordinate per nome', () async {
    final (repo, h) = repoReturning([
      {'id': 'l1', 'name': 'Lequile', 'orders_enabled': true, 'orders_supported': true}
    ]);
    expect((await repo.locations()).single.name, 'Lequile');
    expect(only(h).url.path, '/rest/v1/locations');
    expect(only(h).url.queryParameters['order'], 'name.asc.nullslast');
  });
}
