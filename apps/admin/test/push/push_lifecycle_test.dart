import 'dart:async';

import 'package:admin/auth/auth_gate.dart';
import 'package:admin/auth/role_provider.dart';
import 'package:admin/push/push_registrar.dart';
import 'package:admin/push/push_token_source.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';

class Env {
  Env(String? userId, {String token = 'tok-1'})
      : log = CallLog() {
    repo = FakeAuthRepository(userId: userId, log: log, profiles: {
      'u-staff': staffProfile,
      'u-admin': adminProfile,
      'u-cust': customerProfile,
    });
    backend = FakePushBackend(log: log);
    source = FakePushTokenSource(token: token);
  }

  final CallLog log;
  late final FakeAuthRepository repo;
  late final FakePushBackend backend;
  late final FakePushTokenSource source;

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(repo),
        pushBackendProvider.overrideWithValue(backend),
        pushTokenSourceProvider.overrideWithValue(source),
      ],
      child: const MaterialApp(home: AuthGate()),
    ));
    await settle(tester);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
  }
}

void main() {
  testWidgets('staff: registra con app staff dopo il login', (tester) async {
    final env = Env('u-staff');
    await env.pump(tester);
    expect(env.backend.registered, [(token: 'tok-1', platform: 'android', app: 'staff')]);
  });

  testWidgets('customer: nessuna registrazione', (tester) async {
    final env = Env('u-cust');
    await env.pump(tester);
    expect(env.log.entries, isEmpty);
  });

  testWidgets('sessione terminata fuori dalla shell (id -> null): token annullato',
      (tester) async {
    final env = Env('u-staff');
    await env.pump(tester);
    env.repo.emitRaw(null);
    await env.settle(tester);
    expect(env.backend.unregistered, ['tok-1']);
  });

  testWidgets('cambio A -> B: il token di A è annullato PRIMA della registrazione di B',
      (tester) async {
    final env = Env('u-staff');
    await env.pump(tester);
    env.repo.emitRaw('u-admin');
    await env.settle(tester);
    expect(env.log.entries, ['register:tok-1', 'unregister:tok-1', 'register:tok-1']);
  });

  testWidgets('A -> B: la registrazione di B attende la fine dell\'unregister di A',
      (tester) async {
    final env = Env('u-staff');
    await env.pump(tester);
    final gate = Completer<void>();
    env.backend.unregisterGate = gate;
    env.repo.emitRaw('u-admin');
    await env.settle(tester);
    expect(env.log.entries, ['register:tok-1', 'unregister:tok-1']);
    gate.complete();
    await env.settle(tester);
    expect(env.log.entries, ['register:tok-1', 'unregister:tok-1', 'register:tok-1']);
  });

  testWidgets('customer dopo staff sullo stesso dispositivo: annullato, nulla registrato',
      (tester) async {
    final env = Env('u-staff');
    await env.pump(tester);
    env.repo.emitRaw('u-cust');
    await env.settle(tester);
    expect(env.log.entries, ['register:tok-1', 'unregister:tok-1']);
  });

  testWidgets('"Esci" sulla pagina di errore pulisce il token', (tester) async {
    final env = Env('u-staff');
    await env.pump(tester);
    expect(env.backend.registered, hasLength(1));
    // Il profilo non si ricarica: pagina di errore con la sessione ancora attiva.
    env.repo.loadError = StateError('rete');
    ProviderScope.containerOf(tester.element(find.byType(AuthGate)))
        .invalidate(currentProfileProvider);
    await env.settle(tester);
    expect(find.text('Riprova'), findsOneWidget);
    expect(env.backend.unregistered, isEmpty);
    await tester.tap(find.text('Esci'));
    await env.settle(tester);
    expect(env.backend.unregistered, ['tok-1']);
  });

  testWidgets('"Esci" della shell: un solo unregister (idempotente con il ciclo di vita)',
      (tester) async {
    final env = Env('u-staff');
    await env.pump(tester);
    await tester.tap(find.text('Esci'));
    await env.settle(tester);
    expect(env.backend.unregistered, ['tok-1']);
    expect(env.log.entries.where((e) => e.startsWith('unregister')), hasLength(1));
  });

  testWidgets('"Esci" della pagina di errore: signOut che fallisce non lancia', (tester) async {
    final env = Env('u-staff');
    env.repo.loadError = StateError('rete');
    await env.pump(tester);
    env.repo.signOutError = Exception('rete');
    final printed = captureDebugPrint();
    await tester.tap(find.text('Esci'));
    await env.settle(tester);
    expect(tester.takeException(), isNull);
    expect(printed, ['Uscita non riuscita (_Exception)']);
    expect(find.text('Esci'), findsOneWidget);
  });
}
