// Adattato da apps/customer/test/push/push_test.dart (piano Fase 3, B5).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rider/auth/rider_access.dart';
import 'package:rider/auth/session.dart';
import 'package:rider/push/push_registrar.dart';
import 'package:rider/push/push_setup.dart';
import 'package:rider/push/push_token_source.dart';

import '../support/fakes.dart';
import '../support/harness.dart';

void main() {
  group("PushRegistrar", () {
    test("registra con app='rider' e piattaforma android", () async {
      final backend = FakePushBackend(sessionUser: () => 'r-1');
      final r = PushRegistrar(backend: backend, source: FakePushTokenSource(), log: (_) {});
      await r.start('r-1');
      expect(backend.registered.single, (token: 'tok-1', platform: 'android', app: 'rider'));
      expect(PushRegistrar.app, 'rider');
      await r.start('r-1');
      expect(backend.registered, hasLength(1), reason: 'idempotente per lo stesso utente');
      await r.unregister();
      expect(backend.unregistered, ['tok-1']);
      r.dispose();
    });

    test('ritenta dopo un errore e smette dopo unregister', () async {
      final backend = FakePushBackend(sessionUser: () => 'r-1')..registerError = StateError('rete');
      final timers = <void Function()>[];
      final r = PushRegistrar(
        backend: backend,
        source: FakePushTokenSource(),
        log: (_) {},
        timer: (d, cb) {
          timers.add(cb);
          return Timer(const Duration(days: 1), () {});
        },
      );
      await r.start('r-1');
      expect(timers, hasLength(1));
      backend.registerError = null;
      timers.single();
      await Future<void>.delayed(Duration.zero);
      expect(backend.registered, hasLength(1));
      r.dispose();
    });

    test('uscita senza token noto: legge il token attuale e lo annulla', () async {
      final backend = FakePushBackend(sessionUser: () => 'r-1')..registerError = StateError('rete');
      backend.rows['tok-1'] = 'r-1';
      final r = PushRegistrar(
        backend: backend,
        source: FakePushTokenSource(),
        log: (_) {},
        timer: (d, cb) => Timer(const Duration(days: 1), () {}),
      );
      await r.start('r-1');
      await r.unregister();
      expect(backend.log.entries, contains('unregister:tok-1'));
      expect(backend.rows, isEmpty);
      r.dispose();
    });

    test('uscita durante una registrazione in corso: la attende e annulla quel token', () async {
      final backend = FakePushBackend(sessionUser: () => 'r-1')..registerGate = Completer<void>();
      final source = FakePushTokenSource()..token = 'tok-2';
      final r = PushRegistrar(backend: backend, source: source, log: (_) {});
      unawaited(r.start('r-1'));
      await Future<void>.delayed(Duration.zero);
      source.token = null;
      final done = r.unregister();
      await Future<void>.delayed(Duration.zero);
      expect(backend.log.entries, ['register:tok-2'], reason: 'prima si attende la registrazione');
      backend.registerGate!.complete();
      await done;
      expect(backend.log.entries, ['register:tok-2', 'unregister:tok-2']);
      expect(backend.rows, isEmpty);
      r.dispose();
    });

    test('senza token (Firebase assente) non chiama nulla', () async {
      final backend = FakePushBackend();
      final r = PushRegistrar(backend: backend, source: const NoPushTokenSource(), log: (_) {});
      await r.start('r-1');
      expect(backend.log.entries, isEmpty);
    });
  });

  group('initPushSetup', () {
    test('solo Android', () {
      expect(pushPlatformFor(isWeb: true, platform: TargetPlatform.android), isNull);
      expect(pushPlatformFor(isWeb: false, platform: TargetPlatform.android), 'android');
      expect(pushPlatformFor(isWeb: false, platform: TargetPlatform.iOS), isNull);
      expect(pushPlatformFor(isWeb: false, platform: TargetPlatform.linux), isNull);
    });

    test('piattaforma non Android: Firebase non toccato', () async {
      var called = false;
      final s = await initPushSetup(
          platform: null, initializeFirebase: () async => called = true, createMessaging: () => throw 0);
      expect(s.enabled, isFalse);
      expect(called, isFalse);
    });

    test('Firebase non configurato: nessun push, nessuna eccezione', () async {
      final s = await initPushSetup(
        platform: 'android',
        initializeFirebase: () async => throw StateError('no google-services.json'),
        createMessaging: () => throw 0,
        log: (_) {},
      );
      expect(s.enabled, isFalse);
      expect(s.source.platform, 'web');
    });
  });

  group('ciclo di vita nella app', () {
    testWidgets('«Esci»: annulla il token PRIMA di signOut', (t) async {
      final app = await pumpRiderApp(t, userId: 'r-1');
      expect(app.push.rows['tok-1'], 'r-1');
      app.container.read(pendingEmailProvider.notifier).set('vecchia@posta.it');
      await app.go('/profile');
      await t.tap(find.byKey(const Key('profile-signout')));
      await t.pumpAndSettle();
      final log = app.auth.log.entries;
      expect(log.indexOf('unregister:tok-1'), isNonNegative);
      expect(log.indexOf('unregister:tok-1'), lessThan(log.indexOf('signOut')));
      expect(app.push.unregistered, ['tok-1']);
      expect(app.push.rows, isEmpty);
      expect(app.location, startsWith('/login'));
      expect(app.container.read(pendingEmailProvider), isNull, reason: "l'email in attesa non resta al prossimo utente");
    });

    testWidgets('signOut remoto fallito ma sessione locale cancellata: uscito, nessuna nuova registrazione', (t) async {
      final app = await pumpRiderApp(t, userId: 'r-1');
      app.auth.signOutError = StateError('rete');
      await app.go('/profile');
      await t.tap(find.byKey(const Key('profile-signout')));
      await t.pumpAndSettle();
      expect(find.text('Uscita non riuscita: controlla la connessione e riprova'), findsNothing);
      expect(app.location, startsWith('/login'));
      expect(app.push.rows, isEmpty);
      expect(app.push.log.entries.where((e) => e.startsWith('register:')), hasLength(1));
    });

    testWidgets('signOut fallito e utente ancora collegato: avviso e token di nuovo registrato', (t) async {
      final app = await pumpRiderApp(t, userId: 'r-1');
      app.auth.signOutError = StateError('rete');
      app.auth.signOutKeepsSession = true;
      await app.go('/profile');
      await t.tap(find.byKey(const Key('profile-signout')));
      await t.pumpAndSettle();
      expect(find.text('Uscita non riuscita: controlla la connessione e riprova'), findsOneWidget);
      expect(app.push.rows['tok-1'], 'r-1');
      expect(find.byKey(const Key('profile-card')), findsOneWidget);
    });

    testWidgets('doppio tocco su «Esci»: una sola uscita', (t) async {
      final auth = FakeAuthRepository(userId: 'r-1')..signOutGate = Completer<void>();
      final app = await pumpRiderApp(t, auth: auth);
      await app.go('/profile');
      await t.tap(find.byKey(const Key('profile-signout')));
      await t.pump();
      await t.tap(find.byKey(const Key('profile-signout')), warnIfMissed: false);
      await t.pump();
      auth.signOutGate!.complete();
      await t.pumpAndSettle();
      expect(app.auth.log.entries.where((e) => e == 'signOut'), hasLength(1));
    });

    testWidgets('cambio utente: il token passa al nuovo rider', (t) async {
      final profiles = FakeRiderProfileRepository({
        'r-1': rider1,
        'r-2': const RiderProfile(id: 'r-2', role: 'rider', locationId: 'loc-1'),
      });
      final app = await pumpRiderApp(t, userId: 'r-1', profiles: profiles);
      app.auth.emitRaw('r-2');
      await t.pumpAndSettle();
      expect(app.push.rows['tok-1'], 'r-2');
      final log = app.push.log.entries;
      expect(log.lastIndexOf('register:tok-1'), greaterThan(log.indexOf('unregister:tok-1')));
    });

    testWidgets('dal rider a un account non rider sullo stesso telefono: il token non passa al nuovo', (t) async {
      final app = await pumpRiderApp(t, userId: 'r-1');
      app.auth.emitRaw('c-1');
      await t.pumpAndSettle();
      expect(app.push.rows.containsValue('c-1'), isFalse);
      expect(app.push.log.entries.where((e) => e.startsWith('register:')), hasLength(1),
          reason: 'solo la registrazione del rider; mai una per il nuovo account');
    });

    testWidgets('registrazione abbandonata: riprova al ritorno in primo piano', (t) async {
      final app = await pumpRiderApp(t);
      app.push.registerError = StateError('rete');
      app.auth.emitRaw('r-1');
      await t.pumpAndSettle();
      // 5 tentativi: subito, poi dopo 30 s, 2 min, 10 min, 10 min.
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(minutes: 11));
        await t.pumpAndSettle();
      }
      int attempts() => app.push.log.entries.where((e) => e == 'register:tok-1').length;
      expect(attempts(), 5);
      await t.pump(const Duration(hours: 1));
      expect(attempts(), 5, reason: 'abbandonata: nessun altro tentativo da sola');
      app.push.registerError = null;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(attempts(), 6);
      expect(app.push.rows['tok-1'], 'r-1');
    });
  });
}
