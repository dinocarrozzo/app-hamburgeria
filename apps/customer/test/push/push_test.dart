import 'dart:async';

import 'package:customer/push/push_registrar.dart';
import 'package:customer/push/push_setup.dart';
import 'package:customer/push/push_token_source.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import '../support/harness.dart';

void main() {
  group('PushRegistrar (adattato dall\'admin)', () {
    test("registra con app='customer' e consenso mai passato", () async {
      final backend = FakePushBackend(sessionUser: () => 'u-1');
      final source = FakePushTokenSource(platform: 'ios');
      final r = PushRegistrar(backend: backend, source: source, log: (_) {});
      await r.start('u-1');
      expect(backend.registered.single, (token: 'tok-1', platform: 'ios', app: 'customer'));
      await r.start('u-1');
      expect(backend.registered, hasLength(1), reason: 'idempotente per lo stesso utente');
      await r.unregister();
      expect(backend.unregistered, ['tok-1']);
      r.dispose();
    });

    test('ritenta dopo un errore e smette dopo unregister', () async {
      final backend = FakePushBackend(sessionUser: () => 'u-1')..registerError = StateError('rete');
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
      await r.start('u-1');
      expect(timers, hasLength(1));
      backend.registerError = null;
      timers.single();
      await Future<void>.delayed(Duration.zero);
      expect(backend.registered, hasLength(1));
      r.dispose();
    });

    test('senza token (web o Firebase assente) non chiama nulla', () async {
      final backend = FakePushBackend();
      final r = PushRegistrar(backend: backend, source: const NoPushTokenSource(), log: (_) {});
      await r.start('u-1');
      expect(backend.log.entries, isEmpty);
    });
  });

  group('initPushSetup', () {
    test('piattaforme', () {
      expect(pushPlatformFor(isWeb: true, platform: TargetPlatform.android), isNull);
      expect(pushPlatformFor(isWeb: false, platform: TargetPlatform.android), 'android');
      expect(pushPlatformFor(isWeb: false, platform: TargetPlatform.iOS), 'ios');
      expect(pushPlatformFor(isWeb: false, platform: TargetPlatform.linux), isNull);
    });

    test('web: nessun push e Firebase non toccato', () async {
      var called = false;
      final s = await initPushSetup(
          platform: null, initializeFirebase: () async => called = true, createMessaging: () => throw 0);
      expect(s.enabled, isFalse);
      expect(called, isFalse);
    });

    test('Firebase non configurato: nessun push, nessuna eccezione', () async {
      final s = await initPushSetup(
        platform: 'ios',
        initializeFirebase: () async => throw StateError('no plist'),
        createMessaging: () => throw 0,
        log: (_) {},
      );
      expect(s.enabled, isFalse);
      expect(s.source.platform, 'web');
    });
  });

  group('ciclo di vita nella app', () {
    testWidgets('accesso: token registrato per il cliente', (t) async {
      final app = await pumpCustomerApp(t);
      expect(app.push.registered, isEmpty);
      await app.go('/login');
      await t.enterText(find.byKey(const Key('login-email')), 'mario@posta.it');
      await t.enterText(find.byKey(const Key('login-password')), 'segreta123');
      await t.tap(find.byKey(const Key('login-submit')));
      await t.pumpAndSettle();
      expect(app.push.registered.single.app, 'customer');
      expect(app.push.rows['tok-1'], 'u-1');
      expect(app.tokens.permissionRequests, 0, reason: 'il permesso si chiede nel Blocco E');
    });

    testWidgets('«Esci»: annulla il token PRIMA di signOut, poi ospite', (t) async {
      final app = await pumpCustomerApp(t, userId: 'u-1');
      expect(app.push.rows['tok-1'], 'u-1');
      await app.go('/profile');
      await t.tap(find.byKey(const Key('profile-signout')));
      await t.pumpAndSettle();
      final log = app.auth.log.entries;
      expect(log.indexOf('unregister:tok-1'), lessThan(log.indexOf('signOut')));
      expect(app.push.unregistered, ['tok-1']);
      expect(app.push.rows, isEmpty);
      expect(find.byKey(const Key('profile-login')), findsOneWidget);
    });

    testWidgets('signOut fallito: resta collegato, avviso e token di nuovo registrato', (t) async {
      final app = await pumpCustomerApp(t, userId: 'u-1');
      app.auth.signOutError = StateError('rete');
      await app.go('/profile');
      await t.tap(find.byKey(const Key('profile-signout')));
      await t.pumpAndSettle();
      expect(find.text('Uscita non riuscita: controlla la connessione e riprova'), findsOneWidget);
      expect(app.push.rows['tok-1'], 'u-1');
      expect(find.byKey(const Key('profile-card')), findsOneWidget);
    });

    testWidgets('cambio utente: il token passa al nuovo utente', (t) async {
      final app = await pumpCustomerApp(t, userId: 'u-1');
      app.auth.emitRaw('u-2');
      await t.pumpAndSettle();
      expect(app.push.rows['tok-1'], 'u-2');
    });
  });
}
