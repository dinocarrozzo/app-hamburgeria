import 'package:customer/core/key_value_store.dart';
import 'package:customer/menu/menu_providers.dart' show lastLocationKey;
import 'package:customer/push/firebase_messaging_facade.dart';
import 'package:customer/push/notification_permission.dart';
import 'package:customer/push/push_token_source.dart';
import 'package:firebase_messaging/firebase_messaging.dart' show AuthorizationStatus;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import '../support/harness.dart';
import '../support/menu_fixtures.dart';

const promptTitle = 'Le notifiche sono necessarie per ricevere aggiornamenti sui tuoi ordini';

/// Telefono su cui la prima richiesta (da ospite) è già stata fatta.
MemoryKeyValueStore askedStore() =>
    MemoryKeyValueStore({lastLocationKey: lequileId, notificationFirstAskKey: '1'});

Future<void> login(TestApp app) async {
  await app.go('/login');
  await app.auth.signIn(email: 'mario@posta.it', password: 'password1');
  await app.tester.pumpAndSettle();
}

void main() {
  test('stato del sistema -> permesso (Android 13+, Android 12, iOS)', () {
    PushPermission map(AuthorizationStatus s, bool last) => mapAuthorization(s, deniedIsFinal: last);
    expect(map(AuthorizationStatus.authorized, false), PushPermission.granted);
    expect(map(AuthorizationStatus.provisional, true), PushPermission.granted);
    expect(map(AuthorizationStatus.notDetermined, false), PushPermission.unknown);
    expect(map(AuthorizationStatus.denied, false), PushPermission.denied);
    expect(map(AuthorizationStatus.denied, true), PushPermission.permanentlyDenied);
    expect(map(AuthorizationStatus.deniedPermanently, false), PushPermission.permanentlyDenied);
  });

  group('Permesso di notifica (E2)', () {
    testWidgets('primo avvio da ospite: si chiede una volta, poi non a ogni avvio', (tester) async {
      final store = MemoryKeyValueStore({lastLocationKey: lequileId});
      final tokens = FakePushTokenSource()..status = PushPermission.unknown;
      final app = await pumpCustomerApp(tester, tokens: tokens, store: store);
      expect(find.text(promptTitle), findsOneWidget);
      expect(find.textContaining('promozioni'), findsNothing);
      expect(app.tokens.permissionRequests, 0, reason: 'prima la spiegazione, poi il dialogo di sistema');
      await tester.tap(find.text('Non ora'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await pumpCustomerApp(tester, tokens: FakePushTokenSource()..status = PushPermission.unknown, store: store);
      expect(find.text(promptTitle), findsNothing);
    });

    testWidgets('primo avvio senza sede scelta: la pagina sta sopra la scelta della sede', (tester) async {
      final app = await pumpCustomerApp(tester,
          tokens: FakePushTokenSource()..status = PushPermission.unknown, store: MemoryKeyValueStore());
      expect(find.text(promptTitle), findsOneWidget);
      await tester.tap(find.text('Non ora'));
      await tester.pumpAndSettle();
      expect(app.location, '/sede');
    });

    testWidgets('registrato senza permesso: a OGNI avvio, ma una volta sola per avvio', (tester) async {
      final store = MemoryKeyValueStore({lastLocationKey: lequileId});
      for (var i = 0; i < 2; i++) {
        final app = await pumpCustomerApp(tester,
            userId: 'u-1', tokens: FakePushTokenSource()..status = PushPermission.denied, store: store);
        expect(find.text(promptTitle), findsOneWidget, reason: 'avvio $i');
        await tester.tap(find.text('Non ora'));
        await tester.pumpAndSettle();
        for (final path in ['/altro', '/orders', '/']) {
          await app.go(path);
          expect(find.byKey(const Key('notifications-prompt-later')), findsNothing, reason: path);
        }
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('notifications-prompt-later')), findsNothing, reason: 'primo piano');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('registrato con permesso concesso: nessuna pagina all\'avvio', (tester) async {
      await pumpCustomerApp(tester, userId: 'u-1');
      expect(find.text(promptTitle), findsNothing);
    });

    testWidgets('bloccato: «Apri impostazioni»; al ritorno con il permesso si chiude e si registra', (tester) async {
      final tokens = FakePushTokenSource()
        ..status = PushPermission.permanentlyDenied
        ..tokenError = StateError('rete');
      final app = await pumpCustomerApp(tester, userId: 'u-1', tokens: tokens);
      expect(find.text(promptTitle), findsOneWidget);
      expect(find.byKey(const Key('notifications-prompt-enable')), findsNothing);
      await tester.tap(find.byKey(const Key('notifications-prompt-settings')));
      await tester.pumpAndSettle();
      expect(app.settings.opened, 1);
      expect(app.push.rows, isEmpty);
      tokens
        ..status = PushPermission.granted
        ..tokenError = null;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text(promptTitle), findsNothing);
      expect(app.push.rows['tok-1'], 'u-1');
    });

    testWidgets('il dialogo non compare più: la pagina resta e offre le impostazioni', (tester) async {
      final tokens = FakePushTokenSource()
        ..status = PushPermission.unknown
        ..requestResult = PushPermission.permanentlyDenied;
      await pumpCustomerApp(tester, userId: 'u-1', tokens: tokens);
      await tester.tap(find.byKey(const Key('notifications-prompt-enable')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('notifications-prompt-settings')), findsOneWidget);
    });

    testWidgets('concesso da ospite: la scelta delle promozioni si propone al primo accesso', (tester) async {
      final app = await pumpCustomerApp(tester, tokens: FakePushTokenSource()..status = PushPermission.unknown);
      await tester.tap(find.byKey(const Key('notifications-prompt-enable')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('consent-switch')), findsNothing, reason: 'un ospite non può scegliere');
      await login(app);
      expect(find.byKey(const Key('consent-switch')), findsOneWidget);
      expect(app.store.values, isNot(contains(consentOfferPendingKey)));
    });

    testWidgets('dopo l\'accesso: spiegazione, poi «Attiva le notifiche» chiede il permesso', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.unknown;
      final app = await pumpCustomerApp(tester, tokens: tokens, store: askedStore());
      expect(app.tokens.permissionRequests, 0);
      await login(app);
      expect(find.text(promptTitle), findsOneWidget);
      expect(app.tokens.permissionRequests, 0, reason: 'prima la spiegazione, poi il dialogo di sistema');
      await tester.tap(find.byKey(const Key('notifications-prompt-enable')));
      await tester.pumpAndSettle();
      expect(app.tokens.permissionRequests, 1);
      expect(find.text(promptTitle), findsNothing);
    });

    testWidgets('«Non ora»: nessuna richiesta di sistema, si ripropone al prossimo accesso', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.denied;
      final app = await pumpCustomerApp(tester, tokens: tokens, store: askedStore());
      await login(app);
      expect(find.text(promptTitle), findsOneWidget);
      await tester.tap(find.text('Non ora'));
      await tester.pumpAndSettle();
      expect(find.text(promptTitle), findsNothing);
      expect(app.tokens.permissionRequests, 0);
      app.auth.emitRaw(null);
      app.auth.userId = null;
      await tester.pumpAndSettle();
      await login(app);
      expect(find.text(promptTitle), findsOneWidget);
    });

    testWidgets('permesso già concesso o push non disponibili: nessuna pagina', (tester) async {
      final app = await pumpCustomerApp(tester);
      await login(app);
      expect(find.text(promptTitle), findsNothing);
      final tokens = FakePushTokenSource()..status = PushPermission.notApplicable;
      final app2 = await pumpCustomerApp(tester, tokens: tokens, store: askedStore());
      await login(app2);
      expect(find.text(promptTitle), findsNothing);
    });

    testWidgets('dopo la registrazione con il codice: la pagina compare', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.unknown;
      final app = await pumpCustomerApp(tester, tokens: tokens, store: askedStore());
      await app.go('/signup');
      await app.auth.verifySignupCode(email: 'mario@posta.it', code: '123456');
      await tester.pumpAndSettle();
      expect(find.text(promptTitle), findsOneWidget);
    });
  });

  group('Notifiche nel profilo', () {
    testWidgets('attive', (tester) async {
      final app = await pumpCustomerApp(tester, userId: 'u-1');
      await app.go('/profile');
      expect(find.text('Notifiche attive'), findsOneWidget);
    });

    testWidgets('disattivate: «Apri impostazioni» apre le impostazioni del telefono', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.denied..requestResult = PushPermission.denied;
      final app = await pumpCustomerApp(tester, userId: 'u-1', tokens: tokens);
      await app.go('/profile');
      expect(find.text('Notifiche disattivate'), findsOneWidget);
      await tester.ensureVisible(find.text('Apri impostazioni'));
      await tester.tap(find.text('Apri impostazioni'));
      await tester.pumpAndSettle();
      expect(app.settings.opened, 1);
    });

    testWidgets('da decidere: «Attiva le notifiche» dal profilo chiede il permesso', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.unknown;
      final app = await pumpCustomerApp(tester, userId: 'u-1', tokens: tokens);
      await app.go('/profile');
      await tester.ensureVisible(find.byKey(const Key('notifications-enable')));
      await tester.tap(find.byKey(const Key('notifications-enable')));
      await tester.pumpAndSettle();
      expect(app.tokens.permissionRequests, 1);
      expect(find.text('Notifiche attive'), findsOneWidget);
    });

    testWidgets('non disponibili su questo dispositivo (web)', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.notApplicable;
      final app = await pumpCustomerApp(tester, userId: 'u-1', tokens: tokens);
      await app.go('/profile');
      expect(find.text('Notifiche non disponibili su questo dispositivo'), findsOneWidget);
    });
  });
}
