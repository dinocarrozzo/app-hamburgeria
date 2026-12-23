import 'dart:async';

import 'package:customer/auth/session.dart';
import 'package:customer/cart/cart_controller.dart' show pendingOrderStoreKey;
import 'package:customer/checkout/checkout_memory.dart' show checkoutMemoryKey;
import 'package:customer/push/push_error.dart';
import 'package:customer/push/push_registrar.dart';
import 'package:customer/push/push_setup.dart';
import 'package:customer/push/push_token_source.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../support/fakes.dart';
import '../support/push_fakes.dart';
import '../support/harness.dart';
import '../support/menu_fixtures.dart' show MemoryKeyValueStoreWith;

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

    test('uscita senza token noto: legge il token attuale e lo annulla', () async {
      // Registrazione fallita in questo avvio, ma la riga del telefono esiste da un avvio
      // precedente: va annullata comunque.
      final backend = FakePushBackend(sessionUser: () => 'u-1')..registerError = StateError('rete');
      backend.rows['tok-1'] = 'u-1';
      final r = PushRegistrar(
        backend: backend,
        source: FakePushTokenSource(),
        log: (_) {},
        timer: (d, cb) => Timer(const Duration(days: 1), () {}),
      );
      await r.start('u-1');
      await r.unregister();
      expect(backend.log.entries, contains('unregister:tok-1'));
      expect(backend.rows, isEmpty);
      r.dispose();
    });

    test('uscita durante una registrazione in corso: la attende e annulla quel token', () async {
      final backend = FakePushBackend(sessionUser: () => 'u-1')..registerGate = Completer<void>();
      final source = FakePushTokenSource()..token = 'tok-2';
      final r = PushRegistrar(backend: backend, source: source, log: (_) {});
      unawaited(r.start('u-1'));
      await Future<void>.delayed(Duration.zero);
      expect(backend.log.entries, ['register:tok-2']);
      // Dopo l'avvio il telefono non ha più un token leggibile: solo l'attesa della
      // registrazione in corso può far annullare tok-2.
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

    test('lettura lenta al primo avvio: 20 s, non 5', () {
      fakeAsync((async) {
        final backend = FakePushBackend(sessionUser: () => 'u-1');
        final source = FakePushTokenSource()..tokenGate = Completer<void>();
        final r = PushRegistrar(backend: backend, source: source, log: (_) {});
        unawaited(r.start('u-1'));
        async.elapse(const Duration(seconds: 15));
        expect(r.lastAttempt.value, isNull, reason: 'ancora in attesa');
        source.tokenGate!.complete();
        async.flushMicrotasks();
        expect(backend.registered, hasLength(1));
        expect(r.lastAttempt.value!.result, PushAttemptResult.registered);
        r.dispose();
      });
    });

    test('token assente su Android: si segnala e si ritenta', () {
      fakeAsync((async) {
        final backend = FakePushBackend(sessionUser: () => 'u-1');
        final source = FakePushTokenSource(token: null);
        final r = PushRegistrar(backend: backend, source: source, log: (_) {});
        unawaited(r.start('u-1'));
        async.flushMicrotasks();
        expect(r.lastAttempt.value!.result, PushAttemptResult.tokenMissing);
        source.token = 'tok-1';
        async.elapse(const Duration(seconds: 31));
        expect(backend.registered, hasLength(1));
        r.dispose();
      });
    });

    test('stato: codice dell\'errore, mai il token (neppure nei log)', () async {
      final logs = <String>[];
      final backend = FakePushBackend(sessionUser: () => 'u-1')
        ..registerError = const PostgrestException(message: 'forbidden', code: 'P0001');
      final source = FakePushTokenSource(token: 'tok-segreto')
        ..tokenError = PlatformException(code: 'unknown', message: 'java.io.IOException: SERVICE_NOT_AVAILABLE');
      final r = PushRegistrar(backend: backend, source: source, log: logs.add);
      await r.start('u-1');
      expect(r.lastAttempt.value!.result, PushAttemptResult.tokenError);
      expect(r.lastAttempt.value!.errorCode, 'SERVICE_NOT_AVAILABLE');
      source.tokenError = null;
      await r.retryIfNeeded();
      expect(r.lastAttempt.value!.result, PushAttemptResult.serverError);
      expect(r.lastAttempt.value!.errorCode, 'forbidden');
      expect(logs.join(), isNot(contains('tok-segreto')));
      await r.unregister();
      expect(r.lastAttempt.value, isNull);
      r.dispose();
    });

    test('registerNow: registra di nuovo anche se risulta registrato; retryIfNeeded no', () async {
      final backend = FakePushBackend(sessionUser: () => 'u-1');
      final r = PushRegistrar(backend: backend, source: FakePushTokenSource(), log: (_) {});
      await r.start('u-1');
      await r.retryIfNeeded();
      expect(backend.registered, hasLength(1));
      await r.registerNow('u-1');
      expect(backend.registered, hasLength(2));
      r.dispose();
    });

    test('annullamento oltre il timeout: non cancella la registrazione del nuovo accesso', () {
      fakeAsync((async) {
        final backend = FakePushBackend(sessionUser: () => 'u-1');
        final source = FakePushTokenSource()..tokenGate = Completer<void>();
        final r = PushRegistrar(backend: backend, source: source, log: (_) {});
        unawaited(r.unregister().then((_) => r.start('u-1')));
        async.elapse(const Duration(seconds: 6));
        source.tokenGate!.complete();
        async.flushMicrotasks();
        expect(backend.rows['tok-1'], 'u-1');
        expect(backend.log.entries, isNot(contains('unregister:tok-1')));
        r.dispose();
      });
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
      expect(s.error, 'StateError');
    });

    test('codici d\'errore brevi', () {
      expect(pushErrorCode(TimeoutException('x')), 'timeout');
      expect(pushErrorCode(const PostgrestException(message: 'Could not find the function', code: 'PGRST202')), 'PGRST202');
      expect(
          pushErrorCode(PlatformException(
              code: 'firebase_messaging',
              message: 'java.util.concurrent.ExecutionException: com.google.FirebaseInstallationsException: no')),
          'FirebaseInstallationsException');
      expect(pushErrorCode(PlatformException(code: 'channel-error', message: 'x')), 'channel-error');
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
      app.container.read(pendingEmailProvider.notifier).set('vecchia@posta.it');
      await app.go('/profile');
      await t.tap(find.byKey(const Key('profile-signout')));
      await t.pumpAndSettle();
      final log = app.auth.log.entries;
      expect(log.indexOf('unregister:tok-1'), lessThan(log.indexOf('signOut')));
      expect(app.push.unregistered, ['tok-1']);
      expect(app.push.rows, isEmpty);
      expect(find.byKey(const Key('profile-login')), findsOneWidget);
      expect(app.container.read(pendingEmailProvider), isNull,
          reason: "l'email in attesa di codice non resta al prossimo utente");
    });

    testWidgets('signOut remoto fallito ma sessione locale cancellata: ospite, nessun avviso',
        (t) async {
      final store = MemoryKeyValueStoreWith({checkoutMemoryKey: '{}', pendingOrderStoreKey: '{}'});
      final app = await pumpCustomerApp(t, userId: 'u-1', store: store);
      app.auth.signOutError = StateError('rete');
      await app.go('/profile');
      await t.tap(find.byKey(const Key('profile-signout')));
      await t.pumpAndSettle();
      expect(store.values.containsKey(checkoutMemoryKey), isFalse, reason: 'indirizzo cancellato dal telefono');
      expect(store.values.containsKey(pendingOrderStoreKey), isFalse);
      expect(find.text('Uscita non riuscita: controlla la connessione e riprova'), findsNothing);
      expect(find.byKey(const Key('profile-login')), findsOneWidget);
      expect(app.push.rows, isEmpty);
      expect(app.push.log.entries.where((e) => e.startsWith('register:')), hasLength(1),
          reason: 'nessuna nuova registrazione dopo l\'uscita');
    });

    testWidgets('signOut fallito e utente ancora collegato: avviso e token di nuovo registrato',
        (t) async {
      final app = await pumpCustomerApp(t, userId: 'u-1');
      app.auth.signOutError = StateError('rete');
      app.auth.signOutKeepsSession = true;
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
      final log = app.push.log.entries;
      expect(log.indexOf('unregister:tok-1'), greaterThan(log.indexOf('register:tok-1')),
          reason: 'al cambio utente lo stato del vecchio utente si azzera (annullamento)');
      expect(log.lastIndexOf('register:tok-1'), greaterThan(log.indexOf('unregister:tok-1')));
    });

    testWidgets('accesso di un ospite: registra subito senza annullare prima il token', (t) async {
      final app = await pumpCustomerApp(t);
      app.push.rows['tok-1'] = 'u-1'; // riga di un avvio precedente, con il suo consenso
      app.auth.emitRaw('u-1');
      await t.pumpAndSettle();
      expect(app.push.log.entries, ['register:tok-1']);
    });

    testWidgets('in primo piano: riprova subito, senza aspettare il ritento in programma', (t) async {
      final app = await pumpCustomerApp(t);
      app.push.registerError = StateError('rete');
      app.auth.emitRaw('u-1');
      await t.pumpAndSettle();
      app.push.registerError = null;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(app.push.rows['tok-1'], 'u-1');
    });

    testWidgets('Firebase non partito: in primo piano si riavvia e il token si registra', (t) async {
      final tokens = FakePushTokenSource();
      final messaging = FakeMessaging();
      final app = await pumpCustomerApp(t,
          userId: 'u-1',
          pushSetup: () => PushSetupController(
              initial: const PushSetup.disabled(error: 'timeout'), init: () async => PushSetup(tokens, messaging)));
      expect(app.push.registered, isEmpty);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(app.push.rows['tok-1'], 'u-1');
    });

    testWidgets('registrazione abbandonata: riprova al ritorno in primo piano', (t) async {
      final app = await pumpCustomerApp(t);
      app.push.registerError = StateError('rete');
      app.auth.emitRaw('u-1');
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
      expect(app.push.rows['tok-1'], 'u-1');
    });
  });
}
