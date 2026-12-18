// Richieste vere dei repository di novità e punti verso PostgREST, con un client HTTP finto:
// il filtro `.or()` riceve solo UUID, un id non valido non parte nemmeno, i movimenti dei
// punti sono sempre filtrati sull'utente (la RLS lascerebbe leggere tutto a un admin).
import 'dart:convert';

import 'package:customer/loyalty/loyalty_repository.dart';
import 'package:customer/news/news_repository.dart';
import 'package:flutter_test/flutter_test.dart';
// http è una dipendenza di supabase_flutter: qui serve solo il client finto.
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _lequile = '10000000-0000-4000-8000-000000000002';
const _newsId = 'aaaaaaaa-0000-4000-8000-000000000001';

class _Server {
  final requests = <http.Request>[];
  Object body = const <Object>[];

  SupabaseClient client() => SupabaseClient(
    'http://localhost:54321',
    'anon',
    httpClient: MockClient((req) async {
      requests.add(req);
      return http.Response(jsonEncode(body), 200, request: req, headers: {'content-type': 'application/json'});
    }),
  );

  Map<String, String> query(int i) => requests[i].url.queryParameters;
}

void main() {
  group('novità', () {
    test('sede con UUID valido: novità della sede e di tutte le sedi', () async {
      final s = _Server();
      await SupabaseNewsRepository(s.client()).latest(locationId: _lequile);
      expect(s.requests.single.url.path, '/rest/v1/news');
      expect(s.query(0)['or'], '(location_id.is.null,location_id.eq.$_lequile)');
      expect(s.query(0).containsKey('location_id'), isFalse);
    });

    test('sede non UUID (tentativo di iniezione nel filtro): solo novità per tutte le sedi', () async {
      for (final bad in ['x,location_id.not.is.null', 'LEQUILE', '$_lequile)', '']) {
        final s = _Server();
        await SupabaseNewsRepository(s.client()).latest(locationId: bad);
        expect(s.query(0).containsKey('or'), isFalse, reason: bad);
        expect(s.query(0)['location_id'], 'is.null', reason: bad);
        expect(s.requests.single.url.toString(), isNot(contains('not.is.null')), reason: bad);
      }
    });

    test('nessuna sede: solo novità per tutte le sedi', () async {
      final s = _Server();
      await SupabaseNewsRepository(s.client()).latest();
      expect(s.query(0)['location_id'], 'is.null');
    });

    test('byId: id non UUID -> null senza richiesta; UUID -> filtro esatto', () async {
      final s = _Server();
      final repo = SupabaseNewsRepository(s.client());
      expect(await repo.byId('1 or 1=1'), isNull);
      expect(await repo.byId(_newsId.toUpperCase()), isNull);
      expect(s.requests, isEmpty);
      s.body = <Object>[];
      expect(await repo.byId(_newsId), isNull);
      expect(s.query(0)['id'], 'eq.$_newsId');
    });
  });

  group('punti', () {
    test('movimenti: sempre filtrati sull\'utente richiesto', () async {
      final s = _Server()
        ..body = [
          {
            'id': 'cccccccc-0000-4000-8000-000000000001',
            'delta': 10,
            'reason': 'order',
            'created_at': '2026-12-15T20:00:00Z',
          },
        ];
      final list = await SupabaseLoyaltyRepository(s.client()).movements('u-1');
      expect(list, hasLength(1));
      expect(s.requests.single.url.path, '/rest/v1/loyalty_ledger');
      expect(s.query(0)['user_id'], 'eq.u-1');
    });
  });
}
