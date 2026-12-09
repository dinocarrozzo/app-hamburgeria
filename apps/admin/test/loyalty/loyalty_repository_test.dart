// `package:http` è una dipendenza transitiva di supabase_flutter (nessuna nuova dipendenza):
// serve solo per iniettare un client HTTP finto nel SupabaseClient reale.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:admin/loyalty/loyalty_models.dart';
import 'package:admin/loyalty/loyalty_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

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

(SupabaseLoyaltyRepository, _FakeHttp) repoReturning(Object body) {
  final fake = _FakeHttp(body);
  final client = SupabaseClient('https://example.supabase.co', 'anon-key', httpClient: fake);
  addTearDown(client.dispose);
  return (SupabaseLoyaltyRepository(client), fake);
}

const rule = LoyaltyRule(
    id: 'r1', mode: LoyaltyMode.perItem, pointsPerUnit: 2.5, categoryIds: ['c1'], active: true);
const reward = Reward(id: 'w1', name: 'Bibita', pointsCost: 50, active: true);

void main() {
  test('loyaltyRepositoryProvider va sovrascritto', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(() => c.read(loyaltyRepositoryProvider), throwsA(anything));
  });

  group('regola', () {
    test('saveRule con id: PATCH filtrato per id con la riga esatta; zero righe -> errore', () async {
      final (ok, http1) = repoReturning([
        {'id': 'r1'}
      ]);
      expect(await ok.saveRule(rule), 'r1');
      final req = http1.requests.single as http.Request;
      expect(req.method, 'PATCH');
      expect(req.url.queryParameters['id'], 'eq.r1');
      expect(jsonDecode(req.body),
          {'mode': 'per_item', 'points_per_unit': 2.5, 'category_ids': ['c1'], 'active': true});

      final (empty, _) = repoReturning(<Object>[]);
      await expectLater(empty.saveRule(rule), throwsStateError);
    });

    test('saveRule senza id: POST con category_ids null per "tutte"', () async {
      final (repo, h) = repoReturning([
        {'id': 'new-id'}
      ]);
      final id = await repo.saveRule(const LoyaltyRule(
          mode: LoyaltyMode.perEuro, pointsPerUnit: 1, categoryIds: null, active: true));
      expect(id, 'new-id', reason: 'l\'id della riga inserita');
      final req = h.requests.single as http.Request;
      expect(req.method, 'POST');
      expect(req.headers['Prefer'], contains('return=representation'));
      expect(req.url.queryParameters['select'], 'id');
      final (none, _) = repoReturning(<Object>[]);
      await expectLater(
          none.saveRule(const LoyaltyRule(
              mode: LoyaltyMode.perEuro, pointsPerUnit: 1, categoryIds: null, active: true)),
          throwsStateError);
      expect(jsonDecode(req.body),
          {'mode': 'per_euro', 'points_per_unit': 1, 'category_ids': null, 'active': true});
    });

    test('saveRule non invia mai una lista di categorie vuota', () async {
      final (repo, h) = repoReturning(<Object>[]);
      await expectLater(
          repo.saveRule(const LoyaltyRule(
              mode: LoyaltyMode.perEuro, pointsPerUnit: 1, categoryIds: [], active: true)),
          throwsStateError);
      expect(h.requests, isEmpty);
    });

    test('activeRule: attiva prima, una sola riga; nessuna riga -> null', () async {
      final (repo, h) = repoReturning([
        {'id': 'r1', 'mode': 'per_euro', 'points_per_unit': '1', 'category_ids': null, 'active': false}
      ]);
      final r = await repo.activeRule();
      expect((r!.id, r.active), ('r1', false), reason: 'senza regola attiva torna la riga inattiva');
      final url = h.requests.single.url;
      expect(url.queryParameters['order'], 'active.desc.nullslast,id.asc.nullslast', reason: 'ordinamento deterministico');
      expect(url.queryParameters['limit'], '1');
      final (none, _) = repoReturning(<Object>[]);
      expect(await none.activeRule(), isNull);
    });
  });

  group('premi', () {
    test('saveReward con id: PATCH, zero righe -> errore; senza id: POST', () async {
      final (ok, h) = repoReturning([
        {'id': 'w1'}
      ]);
      await ok.saveReward(reward);
      final req = h.requests.single as http.Request;
      expect((req.method, req.url.queryParameters['id']), ('PATCH', 'eq.w1'));
      expect(jsonDecode(req.body), {'name': 'Bibita', 'points_cost': 50, 'active': true});
      final (empty, _) = repoReturning(<Object>[]);
      await expectLater(empty.saveReward(reward), throwsStateError);

      final (ins, h2) = repoReturning(<Object>[]);
      await ins.saveReward(const Reward(name: 'Nuovo', pointsCost: 10, active: true));
      expect(h2.requests.single.method, 'POST');
    });

    test('deleteReward: DELETE con rappresentazione; zero righe -> errore', () async {
      final (empty, h) = repoReturning(<Object>[]);
      await expectLater(empty.deleteReward('w1'), throwsStateError);
      expect(h.requests.single.method, 'DELETE');
      expect(h.requests.single.headers['Prefer'], contains('return=representation'));
      final (ok, _) = repoReturning([
        {'id': 'w1'}
      ]);
      await ok.deleteReward('w1');
    });

    test('rewards e categories leggono le righe, in ordine crescente', () async {
      final (r, rh) = repoReturning([
        {'id': 'w1', 'name': 'Bibita', 'points_cost': 50, 'active': false}
      ]);
      expect((await r.rewards()).single.active, isFalse);
      expect(rh.requests.single.url.queryParameters['order'], 'points_cost.asc.nullslast,name.asc.nullslast');
      final (c, ch) = repoReturning([
        {'id': 'c1', 'name': 'Panini', 'sort_order': 1}
      ]);
      expect((await c.categories()).single.name, 'Panini');
      expect(ch.requests.single.url.queryParameters['order'], 'sort_order.asc.nullslast,name.asc.nullslast');
    });
  });
}
