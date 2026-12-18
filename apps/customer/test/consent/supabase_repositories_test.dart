// Prova le chiamate vere di SupabaseConsentRepository e SupabaseProfileRepository verso
// PostgREST con un client HTTP finto: filtri sull'utente e comportamento con 0 righe.
import 'dart:convert';

import 'package:customer/consent/consent_repository.dart';
import 'package:customer/profile/profile_repository.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Server {
  final requests = <http.Request>[];
  late http.Response Function(http.Request req) handler;
  // PostgREST legge `response.request`: il client finto lo deve riempire.
  http.Response _answer(http.Request req) {
    final r = handler(req);
    return http.Response.bytes(
      r.bodyBytes,
      r.statusCode,
      headers: r.headers,
      request: req,
      reasonPhrase: r.reasonPhrase,
    );
  }

  SupabaseClient client() => SupabaseClient(
    'http://localhost:54321',
    'anon',
    httpClient: MockClient((req) async {
      requests.add(req);
      return _answer(req);
    }),
    authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
  );
}

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

/// Come PostgREST con `Accept: application/vnd.pgrst.object+json` e nessuna riga.
http.Response _noRows() => _json({
  'code': 'PGRST116',
  'details': 'Results contain 0 rows, application/vnd.pgrst.object+json requires 1 row',
  'hint': null,
  'message': 'JSON object requested, multiple (or no) rows returned',
}, 406);

void main() {
  group('SupabaseConsentRepository', () {
    test('lastGranted filtra per utente (un admin leggerebbe il consenso di altri)', () async {
      final server = _Server()..handler = (_) => _json({'granted': true});
      final repo = SupabaseConsentRepository(server.client());
      expect(await repo.lastGranted('u-1'), isTrue);
      final query = server.requests.single.url.queryParameters;
      expect(query['user_id'], 'eq.u-1');
      expect(server.requests.single.url.path, endsWith('/consent_log'));
    });

    test('lastGranted senza righe: null', () async {
      final server = _Server()..handler = (_) => _noRows();
      expect(
        await SupabaseConsentRepository(server.client()).lastGranted('u-1'),
        isNull,
      );
    });

    test('deviceConsent filtra per utente, token e app clienti', () async {
      final server = _Server()
        ..handler = (_) => _json({'marketing_consent': true});
      final repo = SupabaseConsentRepository(server.client());
      expect(await repo.deviceConsent(userId: 'u-1', token: 'tok-1'), isTrue);
      final query = server.requests.single.url.queryParameters;
      expect(query['user_id'], 'eq.u-1');
      expect(query['token'], 'eq.tok-1');
      expect(query['app'], 'eq.customer');
    });
  });

  group('SupabaseProfileRepository.update', () {
    test(
      'modifica nome e telefono dell\'utente e restituisce il profilo',
      () async {
        final server = _Server()
          ..handler = (_) => _json({
            'id': 'u-1',
            'role': 'customer',
            'full_name': 'Luigi',
            'phone': '+39 1',
            'email': 'a@b.it',
          });
        final p = await SupabaseProfileRepository(server.client())
            .update('u-1', fullName: 'Luigi', phone: '+39 1');
        expect(p.fullName, 'Luigi');
        final req = server.requests.single;
        expect(req.method, 'PATCH');
        expect(req.url.queryParameters['id'], 'eq.u-1');
        expect(jsonDecode(req.body), {'full_name': 'Luigi', 'phone': '+39 1'});
      },
    );

    test(
      '0 righe toccate (profilo sparito, RLS): errore, mai un profilo finto',
      () async {
        final server = _Server()..handler = (_) => _noRows();
        await expectLater(
          SupabaseProfileRepository(server.client())
              .update('u-1', fullName: 'Luigi', phone: '+39 1'),
          throwsA(isA<StateError>()),
        );
      },
    );
  });
}
