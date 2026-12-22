// `package:http` è una dipendenza transitiva di supabase_flutter (nessuna nuova dipendenza).
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:admin/promotions/campaign_models.dart';
import 'package:admin/promotions/campaigns_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

class Reply {
  const Reply(this.body, [this.status = 200]);
  final Object body;
  final int status;
}

class RoutedHttp extends http.BaseClient {
  RoutedHttp(this.routes);

  final Map<String, Reply> routes;
  final List<http.BaseRequest> requests = [];
  final List<List<int>> bodies = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    bodies.add(await request.finalize().toBytes());
    final reply = routes[request.url.path] ??
        (request.url.path.startsWith('/storage/') ? const Reply({'Key': 'ok', 'Id': 'x'}) : const Reply(<Object>[]));
    return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(reply.body))), reply.status,
        headers: {'content-type': 'application/json'}, request: request);
  }

  int indexOf(String path) => requests.indexWhere((r) => r.url.path == path);
  http.BaseRequest at(String path) => requests[indexOf(path)];
  Object? json(String path) => jsonDecode(utf8.decode(bodies[indexOf(path)]));
}

(SupabaseCampaignsRepository, RoutedHttp) repoWith(Map<String, Reply> routes) {
  final fake = RoutedHttp(routes);
  final client = SupabaseClient('https://example.supabase.co', 'anon-key', httpClient: fake);
  addTearDown(client.dispose);
  return (
    SupabaseCampaignsRepository(client, clock: () => DateTime.utc(2026, 12, 10, 18, 30, 5), random: Random(1)),
    fake
  );
}

const campaignRow = {
  'id': 'c1', 'kind': 'promotion', 'title': 'T', 'body': 'B', 'image_url': null, 'deep_link': null,
  'segment': {'type': 'all'}, 'scheduled_at': null, 'status': 'draft', 'created_at': '2026-12-10T10:00:00Z',
  'send_started_at': null, 'sent_at': null, 'recipients_count': 0, 'skipped_recent': 0, 'limit_overridden': false,
};

void main() {
  test('campaignsRepositoryProvider va sovrascritto', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(() => c.read(campaignsRepositoryProvider), throwsA(anything));
  });

  test('list: colonne esatte, più recenti prima', () async {
    final (repo, h) = repoWith({'/rest/v1/campaigns': const Reply([campaignRow])});
    final list = await repo.list();
    final q = h.at('/rest/v1/campaigns').url.queryParameters;
    expect(q['select'],
        'id,kind,title,body,image_url,deep_link,segment,scheduled_at,status,created_at,send_started_at,sent_at,recipients_count,skipped_recent,limit_overridden');
    expect(q['order'], 'created_at.desc.nullslast');
    expect(list.single.status, CampaignStatus.draft);
  });

  group('save', () {
    test('insert: POST delle sole colonne di composizione, restituisce l\'id', () async {
      final (repo, h) = repoWith({
        '/rest/v1/campaigns': const Reply({'id': 'c-new'})
      });
      final id = await repo.save(const CampaignDraft(kind: CampaignKind.promotion, title: ' T ', body: 'B'));
      expect(id, 'c-new');
      expect(h.at('/rest/v1/campaigns').method, 'POST');
      expect(h.json('/rest/v1/campaigns'), {
        'kind': 'promotion', 'title': 'T', 'body': 'B', 'image_url': null, 'deep_link': null,
        'segment': {'type': 'all'}, 'scheduled_at': null,
      });
    });

    test('update: PATCH filtrato per id; zero righe (non più bozza) -> errore', () async {
      final (repo, h) = repoWith({
        '/rest/v1/campaigns': const Reply([
          {'id': 'c1'}
        ])
      });
      expect(await repo.save(const CampaignDraft(id: 'c1', kind: CampaignKind.info, title: 't', body: 'b')), 'c1');
      expect(h.at('/rest/v1/campaigns').method, 'PATCH');
      expect(h.at('/rest/v1/campaigns').url.queryParameters['id'], 'eq.c1');
      final (empty, _) = repoWith({});
      await expectLater(
          empty.save(const CampaignDraft(id: 'c1', kind: CampaignKind.info, title: 't', body: 'b')), throwsStateError);
    });
  });

  test('delete: DELETE filtrato per id con righe toccate', () async {
    final (repo, h) = repoWith({
      '/rest/v1/campaigns': const Reply([
        {'id': 'c1'}
      ])
    });
    await repo.delete('c1');
    expect(h.at('/rest/v1/campaigns').method, 'DELETE');
    expect(h.at('/rest/v1/campaigns').url.queryParameters['id'], 'eq.c1');
  });

  test('preview: RPC con l\'id, conteggi', () async {
    final (repo, h) = repoWith({
      '/rest/v1/rpc/preview_campaign': const Reply({'recipients': 40, 'already_received_24h': 3})
    });
    final a = await repo.preview('c1');
    expect(h.json('/rest/v1/rpc/preview_campaign'), {'p_campaign_id': 'c1'});
    expect((a.recipients, a.alreadyReceived24h), (40, 3));
  });

  test('previewAudience: RPC con tipo e segmento della bozza', () async {
    final (repo, h) = repoWith({
      '/rest/v1/rpc/preview_audience': const Reply({'recipients': 4, 'already_received_24h': 1})
    });
    final a = await repo.previewAudience(CampaignKind.promotion,
        const CampaignSegment(type: SegmentType.preset, preset: SegmentPreset.viciniPremio));
    expect(h.json('/rest/v1/rpc/preview_audience'), {
      'p_kind': 'promotion',
      'p_segment': {'type': 'preset', 'key': 'vicini_premio'},
    });
    expect((a.recipients, a.alreadyReceived24h), (4, 1));
  });

  group('send', () {
    test('p_force passato così com\'è (false e true)', () async {
      for (final force in [false, true]) {
        final (repo, h) = repoWith({
          '/rest/v1/rpc/send_campaign': const Reply(
              {'status': 'sent', 'recipients': 3, 'already_received_24h': 1, 'enqueued': 3, 'limit_overridden': true})
        });
        final r = await repo.send('c1', force: force);
        expect(h.json('/rest/v1/rpc/send_campaign'), {'p_campaign_id': 'c1', 'p_force': force});
        expect(r, isA<SendStarted>());
      }
    });

    test('frequency_limit_exceeded (HTTP 400) diventa LimitExceeded con i conteggi', () async {
      final (repo, _) = repoWith({
        '/rest/v1/rpc/send_campaign': const Reply({
          'code': 'P0001',
          'message': 'frequency_limit_exceeded',
          'details': '{"recipients": 40, "already_received_24h": 3}',
          'hint': 'send_campaign(id, true) per inviare comunque',
        }, 400)
      });
      final r = await repo.send('c1', force: false);
      expect(r, isA<LimitExceeded>());
      expect((r as LimitExceeded).counts!.alreadyReceived24h, 3);
    });

    test('altri errori si propagano', () async {
      final (repo, _) = repoWith({
        '/rest/v1/rpc/send_campaign': const Reply({'code': 'P0001', 'message': 'invalid_status'}, 400)
      });
      await expectLater(repo.send('c1', force: false), throwsA(isA<PostgrestException>()));
    });
  });

  test('cancel: RPC cancel_campaign', () async {
    final (repo, h) = repoWith({'/rest/v1/rpc/cancel_campaign': const Reply('')});
    await repo.cancel('c1');
    expect(h.json('/rest/v1/rpc/cancel_campaign'), {'p_campaign_id': 'c1'});
  });

  test('uploadImage: bucket promo-images, percorso sicuro, tipo, URL pubblico', () async {
    final (repo, h) = repoWith({});
    final url = await repo.uploadImage(Uint8List.fromList([1, 2, 3]), 'PNG');
    final req = h.requests.single;
    expect(req.method, 'POST');
    expect(req.url.path, matches(RegExp(r'^/storage/v1/object/promo-images/campaigns/20261210-183005-[0-9a-f]{12}\.png$')));
    expect(req.headers['x-upsert'], 'false');
    final file = req.url.path.substring('/storage/v1/object/promo-images/'.length);
    expect(url, 'https://example.supabase.co/storage/v1/object/public/promo-images/$file');
    expect(file, matches(RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._/-]*$')));
    await expectLater(repo.uploadImage(Uint8List(1), 'gif'), throwsArgumentError);
  });

  test('promoImagePath: niente nome originale, caratteri ammessi dal database', () {
    final p = promoImagePath(DateTime.utc(2026, 1, 2, 3, 4, 5), 'webp', Random(7));
    expect(p, matches(RegExp(r'^campaigns/20260102-030405-[0-9a-f]{12}\.webp$')));
  });

  test('linkTargets: sedi, novità, prodotti con categoria e sedi, ordinati per sede/categoria/nome', () async {
    final (repo, h) = repoWith({
      '/rest/v1/locations': const Reply([
        {'id': 'l1', 'name': 'Lequile', 'orders_enabled': true, 'orders_supported': true},
        {'id': 'l2', 'name': 'Lecce', 'orders_enabled': false, 'orders_supported': false},
      ]),
      '/rest/v1/news': const Reply([
        {'id': 'n1', 'title': 'Novità'}
      ]),
      '/rest/v1/products': const Reply([
        {'id': 'p1', 'name': 'Bacon Burger', 'categories': {'name': 'Burger'}, 'location_products': [{'location_id': 'l1'}]},
        {'id': 'p2', 'name': 'Big Egg', 'categories': {'name': 'Special'}, 'location_products': [{'location_id': 'l2'}]},
        {'id': 'p3', 'name': 'Acqua', 'categories': {'name': 'Bevande'}, 'location_products': [{'location_id': 'l1'}, {'location_id': 'l2'}]},
        {'id': 'p4', 'name': 'Orfano', 'categories': null, 'location_products': []},
      ]),
    });
    final t = await repo.linkTargets();
    final q = h.at('/rest/v1/products').url.queryParameters;
    expect(q['select'], 'id,name,categories(name),location_products(location_id)');
    expect(q['order'], 'name.asc.nullslast,id.asc.nullslast');
    expect(h.at('/rest/v1/news').url.queryParameters['select'], 'id,title');
    expect((t.locations.first.name, t.news.single.label), ('Lequile', 'Novità'));
    expect([for (final p in t.products) p.label], [
      'Orfano (nessuna sede)',
      'Big Egg — Special (Lecce)',
      'Acqua — Bevande (Lecce, Lequile)',
      'Bacon Burger — Burger (Lequile)',
    ]);
    expect(t.products.map((p) => p.orderableInApp), [false, false, true, true]);
  });

  test('linkTargets: prodotti letti a pagine finché non finiscono (nessun taglio a 500)', () async {
    final calls = <Map<String, String>>[];
    final client = SupabaseClient('https://example.supabase.co', 'anon-key', httpClient: _PagedProducts(calls));
    addTearDown(client.dispose);
    final repo = SupabaseCampaignsRepository(client, productPageSize: 2);
    final t = await repo.linkTargets();
    expect(t.products, hasLength(5));
    final pages = [for (final c in calls) c['offset'] ?? c['limit']];
    expect(calls.where((c) => c['select']!.startsWith('id,name,categories')), hasLength(3), reason: '2 + 2 + 1');
    expect(pages, isNotEmpty);
  });
}

/// 5 prodotti serviti in pagine secondo `offset`/`limit`.
class _PagedProducts extends http.BaseClient {
  _PagedProducts(this.calls);
  final List<Map<String, String>> calls;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final q = request.url.queryParameters;
    Object body = <Object>[];
    if (request.url.path == '/rest/v1/products') {
      calls.add(q);
      final all = [for (var i = 0; i < 5; i++) {'id': 'p$i', 'name': 'P$i', 'categories': {'name': 'C'}, 'location_products': <Object>[]}];
      final from = int.tryParse(q['offset'] ?? '') ?? 0;
      final limit = int.tryParse(q['limit'] ?? '') ?? 1000;
      body = all.skip(from).take(limit).toList();
    }
    return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), 200,
        headers: {'content-type': 'application/json'}, request: request);
  }
}
