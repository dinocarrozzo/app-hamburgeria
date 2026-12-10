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
      'u-rider': riderProfile,
    });
    backend = FakePushBackend(log: log, sessionUser: () => repo.currentUserId);
    source = FakePushTokenSource(token: token);
  }

  final CallLog log;
  late final FakeAuthRepository repo;
  late final FakePushBackend backend;
  late final FakePushTokenSource source;

  Future<void> pump(WidgetTester tester, {Duration? timeout}) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(repo),
        pushBackendProvider.overrideWithValue(backend),
        pushTokenSourceProvider.overrideWithValue(source),
        if (timeout != null) pushTimeoutProvider.overrideWithValue(timeout),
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
  Future<void> toErrorPage(WidgetTester tester, Env env) async {
    // Il profilo non si ricarica: pagina di errore con la sessione ancora attiva.
    env.repo.loadError = StateError('rete');
    ProviderScope.containerOf(tester.element(find.byType(AuthGate)))
        .invalidate(currentProfileProvider);
    await env.settle(tester);
    expect(find.text('Riprova'), findsOneWidget);
  }

  testWidgets('staff: registra con app staff dopo il login', (tester) async {
    final env = Env('u-staff');
    await env.pump(tester);
    expect(env.backend.registered, [(token: 'tok-1', platform: 'android', app: 'staff')]);
    expect(env.backend.rows, {'tok-1': 'u-staff'});
  });

  group('permesso di notifica (Android 13+)', () {
    testWidgets('chiesto DOPO l\'accesso dello staff, una volta', (tester) async {
      final env = Env('u-staff');
      await env.pump(tester);
      expect(env.source.permissionRequests, 1);
    });

    testWidgets('mai prima dell\'accesso (avvio a freddo senza sessione)', (tester) async {
      final env = Env(null);
      await env.pump(tester);
      expect(env.source.permissionRequests, 0);
      env.repo.emitRaw('u-admin');
      await env.settle(tester);
      expect(env.source.permissionRequests, 1);
    });

    testWidgets('cliente: mai chiesto', (tester) async {
      final env = Env('u-cust');
      await env.pump(tester);
      expect(env.source.permissionRequests, 0);
    });

    testWidgets('negato: banner nella shell', (tester) async {
      final env = Env('u-staff');
      env.source.permission = PushPermission.denied;
      await env.pump(tester);
      expect(find.textContaining('Le notifiche sono disattivate'), findsOneWidget);
    });
  });

  group('ritorno in primo piano', () {
    testWidgets('app di nuovo in primo piano: chiede al registrar di riprovare se aveva rinunciato',
        (tester) async {
      final env = Env('u-staff');
      final spy = _SpyRegistrar(env.backend, env.source);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(env.repo),
          pushBackendProvider.overrideWithValue(env.backend),
          pushTokenSourceProvider.overrideWithValue(env.source),
          pushRegistrarProvider.overrideWithValue(spy),
        ],
        child: const MaterialApp(home: AuthGate()),
      ));
      await env.settle(tester);
      expect(spy.retries, 0);
      for (final st in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused,
          AppLifecycleState.hidden, AppLifecycleState.inactive]) {
        tester.binding.handleAppLifecycleStateChanged(st);
      }
      await tester.pump();
      expect(spy.retries, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await env.settle(tester);
      expect(spy.retries, 1);
    });
  });

  testWidgets('customer: nessuna registrazione', (tester) async {
    final env = Env('u-cust');
    await env.pump(tester);
    expect(env.log.entries, isEmpty);
  });

  testWidgets('rider: nessuna registrazione né richiesta di permesso', (tester) async {
    final env = Env('u-rider');
    await env.pump(tester);
    expect(env.log.entries, isEmpty);
  });

  testWidgets(
      'sessione terminata da fuori (id -> null): cleanup best effort, il server NON '
      'può cancellare il token, lo stato locale è azzerato', (tester) async {
    final env = Env('u-staff');
    await env.pump(tester);
    final printed = captureDebugPrint();
    env.repo.emitRaw(null);
    await env.settle(tester);
    // Tentativo fallito in silenzio (nessuna sessione): il token resta all'ultimo utente.
    expect(env.log.entries, ['register:tok-1', 'unregister:tok-1']);
    expect(env.backend.unregistered, isEmpty);
    expect(env.backend.rows, {'tok-1': 'u-staff'});
    expect(printed, isNotEmpty);
    expect(printed.join(), isNot(contains('tok-1')));
    // Nessuna ri-registrazione dai rinnovi: la sottoscrizione è stata cancellata.
    env.source.refresh.add('tok-2');
    await env.settle(tester);
    expect(env.log.entries, ['register:tok-1', 'unregister:tok-1']);
    expect(env.backend.rows.containsKey('tok-2'), isFalse);
  });

  testWidgets(
      'cambio A -> B: l\'unregister (sessione di B) non cancella il token di A; '
      'la registrazione di B ne sposta la proprietà', (tester) async {
    final env = Env('u-staff');
    await env.pump(tester);
    env.repo.emitRaw('u-admin');
    await env.settle(tester);
    expect(env.log.entries, ['register:tok-1', 'unregister:tok-1', 'register:tok-1']);
    expect(env.backend.unregistered, isEmpty); // non è una cancellazione
    expect(env.backend.rows, {'tok-1': 'u-admin'});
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

  testWidgets(
      'customer dopo staff sullo stesso dispositivo: nulla registrato per il customer; '
      'il token resta allo staff (best effort, voluto)', (tester) async {
    final env = Env('u-staff');
    await env.pump(tester);
    env.repo.emitRaw('u-cust');
    await env.settle(tester);
    expect(env.log.entries, ['register:tok-1', 'unregister:tok-1']);
    expect(env.backend.registered, hasLength(1));
    expect(env.backend.rows, {'tok-1': 'u-staff'});
    expect(env.backend.rows.containsValue('u-cust'), isFalse);
  });

  testWidgets('"Esci" sulla pagina di errore: unregister PRIMA di signOut, token rimosso',
      (tester) async {
    final env = Env('u-staff');
    await env.pump(tester);
    expect(env.backend.rows, {'tok-1': 'u-staff'});
    await toErrorPage(tester, env);
    expect(env.backend.unregistered, isEmpty);
    await tester.tap(find.text('Esci'));
    await env.settle(tester);
    expect(env.log.entries, ['register:tok-1', 'unregister:tok-1', 'signOut']);
    expect(env.backend.unregistered, ['tok-1']);
    expect(env.backend.rows, isEmpty);
  });

  testWidgets('pagina di errore: unregister bloccato -> signOut dopo il timeout',
      (tester) async {
    final env = Env('u-staff');
    await env.pump(tester, timeout: const Duration(seconds: 2));
    captureDebugPrint();
    await toErrorPage(tester, env);
    env.backend.unregisterGate = Completer<void>();
    await tester.tap(find.text('Esci'));
    await env.settle(tester);
    expect(env.log.entries.contains('signOut'), isFalse);
    await tester.pump(const Duration(seconds: 3));
    await env.settle(tester);
    expect(env.log.entries.contains('signOut'), isTrue);
  });

  testWidgets('token non letto in tempo: la coda del ciclo di vita prosegue',
      (tester) async {
    final env = Env('u-staff');
    env.source.tokenGate = Completer<String?>(); // currentToken non risponde mai
    final printed = captureDebugPrint();
    await env.pump(tester, timeout: const Duration(seconds: 2));
    expect(env.log.entries, isEmpty);
    await tester.pump(const Duration(seconds: 3));
    expect(printed, isNotEmpty);
    // La coda non è bloccata: il cambio utente porta alla registrazione di B.
    env.source.tokenGate = null;
    env.repo.emitRaw('u-admin');
    await env.settle(tester);
    expect(env.backend.rows, {'tok-1': 'u-admin'});
  });

  testWidgets('"Esci" della shell: un solo unregister, token rimosso', (tester) async {
    final env = Env('u-staff');
    await env.pump(tester);
    await tester.tap(find.text('Esci'));
    await env.settle(tester);
    expect(env.backend.unregistered, ['tok-1']);
    expect(env.backend.rows, isEmpty);
    // Il ciclo di vida, a sessione finita, non fa un secondo tentativo.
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

class _SpyRegistrar extends PushRegistrar {
  _SpyRegistrar(FakePushBackend backend, FakePushTokenSource source)
      : super(backend: backend, source: source, log: (_) {});

  int retries = 0;

  @override
  Future<void> retryIfGaveUp() async => retries++;
}
