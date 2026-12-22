// Chiamate vere di SupabaseAuthRepository verso GoTrue, con un client HTTP finto
// (nessuna rete, nessun Supabase vero): recupero password e cambio password.
import 'dart:convert';

import 'package:admin/auth/auth_failure.dart';
import 'package:admin/auth/role_provider.dart';
import 'package:flutter_test/flutter_test.dart';
// http è una dipendenza di supabase_flutter: qui serve solo il client finto.
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, dynamic> _user() => {
      'id': 'u1',
      'aud': 'authenticated',
      'role': 'authenticated',
      'email': 'a@b.it',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{},
      'identities': [
        {'id': 'i1', 'user_id': 'u1', 'provider': 'email', 'identity_id': 'i1'},
      ],
      'created_at': '2026-01-01T00:00:00Z',
    };

Map<String, dynamic> _session() => {
      'access_token': 'at',
      'token_type': 'bearer',
      'expires_in': 3600,
      'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      'refresh_token': 'rt',
      'user': _user(),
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

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: {
      'content-type': 'application/json',
      'x-supabase-api-version': '2024-01-01',
    });

void main() {
  test('il codice parte con /recover e email ripulita', () async {
    final server = _Server()..handler = (_) => _json(<String, dynamic>{});
    await SupabaseAuthRepository(server.client()).sendPasswordResetCode(' a@b.it ');
    expect(server.requests.single.url.path, endsWith('/recover'));
    expect(server.body(0)['email'], 'a@b.it');
  });

  test('recupero in tre passi: verifica (recovery) separata dal salvataggio (PUT /user)', () async {
    final server = _Server();
    final repo = SupabaseAuthRepository(server.client());
    server.handler = (_) => _json(_session());
    await repo.verifyRecoveryCode(email: 'a@b.it', code: ' 654321 ');
    expect(server.requests, hasLength(1), reason: 'la verifica non salva la password');
    expect(server.requests.single.url.path, endsWith('/verify'));
    expect(server.body(0)['type'], 'recovery');
    expect(server.body(0)['token'], '654321');
    expect(repo.currentUserId, 'u1');

    server.handler = (_) => _json({'code': 'same_password', 'msg': 'SEGRETO'}, 422);
    await expectLater(
      repo.updatePassword('segreta123'),
      throwsA(isA<AuthFailure>().having((f) => f.kind, 'kind', AuthFailureKind.samePassword)),
    );
    server.handler = (_) => _json(_user());
    await repo.updatePassword('nuovapass1');
    expect(server.requests.last.method, 'PUT');
    expect(server.requests.last.url.path, endsWith('/user'));
    expect(server.body(2)['password'], 'nuovapass1');
    expect(server.requests.where((r) => r.url.path.endsWith('/verify')), hasLength(1));
  });

  test('codice sbagliato -> invalidCode; rete assente -> network', () async {
    final server = _Server()
      ..handler = (_) => _json({'code': 'otp_expired', 'msg': 'Token has expired'}, 403);
    final repo = SupabaseAuthRepository(server.client());
    await expectLater(
      repo.verifyRecoveryCode(email: 'a@b.it', code: '111111'),
      throwsA(isA<AuthFailure>().having((f) => f.kind, 'kind', AuthFailureKind.invalidCode)),
    );
    final offline = SupabaseClient('http://localhost:54321', 'anon',
        httpClient: MockClient((_) async => throw http.ClientException('offline')),
        authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit));
    await expectLater(
      SupabaseAuthRepository(offline).sendPasswordResetCode('a@b.it'),
      throwsA(isA<AuthFailure>().having((f) => f.kind, 'kind', AuthFailureKind.network)),
    );
  });
}
