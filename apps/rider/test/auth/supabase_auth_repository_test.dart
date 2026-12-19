// Prova le chiamate vere di SupabaseAuthRepository verso GoTrue con un client HTTP finto:
// accesso, recupero in due passi (primo accesso). Adattato da apps/customer.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
// http è una dipendenza di supabase_flutter: qui serve solo il client finto.
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages
import 'package:http/testing.dart';
import 'package:rider/auth/auth_failure.dart';
import 'package:rider/auth/auth_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, dynamic> _user({List<Object> identities = const [], String id = 'u1'}) => {
      'id': id,
      'aud': 'authenticated',
      'role': 'authenticated',
      'email': 'luca@posta.it',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{},
      'identities': identities,
      'created_at': '2026-01-01T00:00:00Z',
    };

Map<String, dynamic> _session() => {
      'access_token': 'at',
      'token_type': 'bearer',
      'expires_in': 3600,
      'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      'refresh_token': 'rt',
      'user': _user(identities: [
        {'id': 'i1', 'user_id': 'u1', 'provider': 'email', 'identity_id': 'i1'},
      ]),
    };

class _Server {
  final requests = <http.Request>[];
  http.Response Function(http.Request req) handler = (_) => http.Response('{}', 200);

  SupabaseClient client() => SupabaseClient(
        'http://localhost:54321',
        'anon',
        httpClient: MockClient((req) async {
          requests.add(req);
          return handler(req);
        }),
        authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
      );

  Map<String, dynamic> body(int i) => jsonDecode(requests[i].body) as Map<String, dynamic>;
}

http.Response _json(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: {
      'content-type': 'application/json',
      'x-supabase-api-version': '2024-01-01',
    });

void main() {
  test('accesso con email ripulita e password', () async {
    final server = _Server()..handler = (_) => _json(_session());
    final repo = SupabaseAuthRepository(server.client());
    await repo.signIn(email: ' luca@posta.it ', password: 'segreta123');
    expect(server.requests.single.url.path, endsWith('/token'));
    expect(server.body(0)['email'], 'luca@posta.it');
    expect(server.body(0)['password'], 'segreta123');
  });

  test('credenziali sbagliate: errore mappato, senza testo del server', () async {
    final server = _Server()
      ..handler = (_) => _json({'code': 'invalid_credentials', 'msg': 'Invalid login credentials'}, 400);
    final repo = SupabaseAuthRepository(server.client());
    await expectLater(
      repo.signIn(email: 'luca@posta.it', password: 'x'),
      throwsA(isA<AuthFailure>().having((f) => f.kind, 'kind', AuthFailureKind.invalidCredentials)),
    );
  });

  test('il codice di recupero parte con tipo recovery (primo accesso)', () async {
    final server = _Server()..handler = (_) => _json(<String, dynamic>{});
    final repo = SupabaseAuthRepository(server.client());
    await repo.sendPasswordResetCode(' luca@posta.it ');
    expect(server.requests.single.url.path, endsWith('/recover'));
    expect(server.body(0)['email'], 'luca@posta.it');
  });

  test('recupero in due passi: verifica (recovery) separata dal salvataggio', () async {
    final server = _Server();
    final repo = SupabaseAuthRepository(server.client());
    server.handler = (_) => _json(_session());
    await repo.verifyRecoveryCode(email: 'luca@posta.it', code: ' 654321 ');
    expect(server.requests, hasLength(1), reason: 'la verifica non salva la password');
    expect(server.requests.single.url.path, endsWith('/verify'));
    expect(server.body(0)['type'], 'recovery');
    expect(server.body(0)['token'], '654321');
    expect(repo.currentUserId, 'u1');

    server.handler = (_) => _json({'code': 'same_password', 'msg': 'New password should be different'}, 422);
    await expectLater(
      repo.updatePassword('segreta123'),
      throwsA(isA<AuthFailure>().having((f) => f.kind, 'kind', AuthFailureKind.samePassword)),
    );
    server.handler = (_) => _json(_user(identities: [
          {'id': 'i1', 'user_id': 'u1', 'provider': 'email', 'identity_id': 'i1'},
        ]));
    await repo.updatePassword('nuovapass1');
    expect(server.requests, hasLength(3));
    expect(server.requests.last.method, 'PUT');
    expect(server.body(2)['password'], 'nuovapass1');
    expect(server.requests.where((r) => r.url.path.endsWith('/verify')), hasLength(1),
        reason: 'il nuovo tentativo non riusa il codice');
  });

  test("nessuna registrazione: l'interfaccia non ha signUp", () {
    // Prova strutturale: il repository non espone metodi di iscrizione (piano D3).
    final src = File('lib/auth/auth_repository.dart').readAsStringSync();
    expect(src.toLowerCase(), isNot(contains('signup')));
    expect(src, isNot(contains('OtpType.signup')));
  });
}
