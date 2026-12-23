import 'dart:async';
import 'dart:io';

import 'package:customer/consent/marketing_policy.dart';
import 'package:customer/core/key_value_store.dart';
import 'package:customer/menu/menu_providers.dart' show lastLocationKey;
import 'package:customer/push/push_token_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/consent_fakes.dart';
import '../support/fakes.dart';
import '../support/harness.dart';
import '../support/menu_fixtures.dart';
import '../support/orders_fakes.dart';

const reason = 'Le notifiche sono necessarie per ricevere aggiornamenti sui tuoi ordini';

Finder key(String k) => find.byKey(Key(k));

String fileVersion() =>
    parseMarketingPolicy(File('assets/legal/informativa_marketing.md').readAsStringSync()).version;

Switch marketingSwitch(WidgetTester t) =>
    t.widget<Switch>(find.descendant(of: key('notifications-prompt-marketing'), matching: find.byType(Switch)));

FakePushTokenSource unknownPermission() => FakePushTokenSource()..status = PushPermission.unknown;

Future<void> login(TestApp app) async {
  await app.go('/login');
  await app.auth.signIn(email: 'mario@posta.it', password: 'password1');
  await app.tester.pumpAndSettle();
}

void main() {
  group('Consenso alle promozioni insieme alle notifiche (richiesta del titolare)', () {
    testWidgets('l\'interruttore è separato, spento di default, con il link all\'informativa', (tester) async {
      await pumpCustomerApp(tester, tokens: unknownPermission(), store: MemoryKeyValueStore({lastLocationKey: lequileId}));
      expect(find.text(reason), findsOneWidget);
      expect(find.text('Voglio ricevere promozioni e offerte'), findsOneWidget);
      expect(marketingSwitch(tester).value, isFalse);
      expect(key('notifications-prompt-enable'), findsOneWidget);
      await tester.tap(key('notifications-prompt-policy'));
      await tester.pumpAndSettle();
      expect(find.textContaining('INFORMATIVA SULLE PROMOZIONI'), findsOneWidget);
    });

    testWidgets('interruttore spento: «Attiva le notifiche» funziona e non registra nessun consenso', (tester) async {
      final store = MemoryKeyValueStore({lastLocationKey: lequileId});
      final app = await pumpCustomerApp(tester, userId: 'u-1', tokens: unknownPermission(), store: store);
      await tester.tap(key('notifications-prompt-enable'));
      await tester.pumpAndSettle();
      expect(app.tokens.permissionRequests, 1);
      expect(find.text(reason), findsNothing);
      expect(app.consent.calls, isEmpty);
      expect(store.values, isNot(contains(marketingWantedKey)));
      expect(store.values[marketingAskedKey], '1');
    });

    testWidgets('scelta lasciata spenta: la scelta non si ripropone all\'avvio dopo', (tester) async {
      final store = MemoryKeyValueStore({lastLocationKey: lequileId});
      await pumpCustomerApp(tester, userId: 'u-1', tokens: unknownPermission(), store: store);
      await tester.tap(key('notifications-prompt-enable'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      // notifiche poi negate dal telefono: la pagina ricompare ma senza la scelta
      await pumpCustomerApp(tester, userId: 'u-1', tokens: FakePushTokenSource()..status = PushPermission.denied, store: store);
      expect(find.text(reason), findsOneWidget);
      expect(key('notifications-prompt-marketing'), findsNothing);
    });

    testWidgets('utente registrato, interruttore acceso: consenso registrato dopo il permesso', (tester) async {
      final store = MemoryKeyValueStore({lastLocationKey: lequileId});
      final app = await pumpCustomerApp(tester, userId: 'u-1', tokens: unknownPermission(), store: store);
      app.consent.isRegistered = (t) => app.push.rows.containsKey(t);
      await tester.tap(key('notifications-prompt-marketing'));
      await tester.pumpAndSettle();
      expect(marketingSwitch(tester).value, isTrue);
      expect(app.consent.calls, isEmpty, reason: 'nulla prima del permesso di sistema');
      await tester.tap(key('notifications-prompt-enable'));
      await tester.pumpAndSettle();
      expect(app.consent.calls.single, (token: 'tok-1', granted: true, policyVersion: fileVersion()));
      expect(store.values, isNot(contains(marketingWantedKey)));
      expect(store.values[marketingAskedKey], '1');
    });

    testWidgets('il consenso aspetta che il token sia registrato sul server', (tester) async {
      final store = MemoryKeyValueStore({lastLocationKey: lequileId});
      final app = await pumpCustomerApp(tester, tokens: unknownPermission(), store: store);
      app.consent.isRegistered = (t) => app.push.rows.containsKey(t);
      await tester.tap(key('notifications-prompt-marketing'));
      await tester.tap(key('notifications-prompt-enable'));
      await tester.pumpAndSettle();
      // l'accesso avviene con la registrazione del token ancora in corso
      final gate = Completer<void>();
      app.push.registerGate = gate;
      await app.go('/login');
      await app.auth.signIn(email: 'mario@posta.it', password: 'password1');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 500));
      expect(app.push.rows, isEmpty);
      expect(app.consent.calls, isEmpty, reason: 'set_marketing_consent mai prima del token');
      expect(store.values[marketingWantedKey], '1', reason: 'la scelta resta in attesa');
      gate.complete();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(app.push.rows['tok-1'], 'u-1');
      expect(app.consent.calls.single, (token: 'tok-1', granted: true, policyVersion: fileVersion()));
      expect(store.values, isNot(contains(marketingWantedKey)));
    });

    testWidgets('errore del server: si ritenta e poi riesce', (tester) async {
      final store = MemoryKeyValueStore({lastLocationKey: lequileId});
      final consent = FakeConsentRepository()..setError = rpcError('boom');
      final app = await pumpCustomerApp(tester, userId: 'u-1', tokens: unknownPermission(), store: store, consent: consent);
      await tester.tap(key('notifications-prompt-marketing'));
      await tester.tap(key('notifications-prompt-enable'));
      await tester.pump(const Duration(milliseconds: 200));
      final before = app.consent.calls.length;
      expect(before, greaterThan(0));
      expect(store.values[marketingWantedKey], 'u-1');
      consent.setError = null;
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 200));
      expect(app.consent.calls.length, greaterThan(before));
      expect(app.consent.devices['tok-1'], isTrue);
      expect(store.values, isNot(contains(marketingWantedKey)));
    });

    testWidgets('ospite: la scelta si salva sul telefono e si applica al primo accesso, senza richiederla', (tester) async {
      final store = MemoryKeyValueStore({lastLocationKey: lequileId});
      final app = await pumpCustomerApp(tester, tokens: unknownPermission(), store: store);
      app.consent.isRegistered = (t) => app.push.rows.containsKey(t);
      await tester.tap(key('notifications-prompt-marketing'));
      await tester.tap(key('notifications-prompt-enable'));
      await tester.pumpAndSettle();
      expect(app.consent.calls, isEmpty, reason: 'da ospite non c\'è utente né token registrato');
      expect(store.values[marketingWantedKey], '1');
      await login(app);
      expect(app.push.rows['tok-1'], 'u-1');
      expect(app.consent.calls.single, (token: 'tok-1', granted: true, policyVersion: fileVersion()));
      expect(store.values, isNot(contains(marketingWantedKey)));
      expect(key('notifications-prompt-marketing'), findsNothing);
      expect(find.text('Voglio ricevere promozioni e offerte'), findsNothing);
    });

    testWidgets('ospite con interruttore spento: al primo accesso nessun consenso', (tester) async {
      final store = MemoryKeyValueStore({lastLocationKey: lequileId});
      final app = await pumpCustomerApp(tester, tokens: unknownPermission(), store: store);
      await tester.tap(key('notifications-prompt-enable'));
      await tester.pumpAndSettle();
      await login(app);
      expect(app.consent.calls, isEmpty);
      expect(find.text('Voglio ricevere promozioni e offerte'), findsNothing);
    });

    testWidgets('permesso negato dal sistema: nessun consenso registrato né rimasto in attesa', (tester) async {
      final store = MemoryKeyValueStore({lastLocationKey: lequileId});
      final tokens = unknownPermission()..requestResult = PushPermission.denied;
      final app = await pumpCustomerApp(tester, userId: 'u-1', tokens: tokens, store: store);
      await tester.tap(key('notifications-prompt-marketing'));
      await tester.tap(key('notifications-prompt-enable'));
      await tester.pumpAndSettle();
      expect(app.consent.calls, isEmpty);
      expect(store.values, isNot(contains(marketingWantedKey)));
      expect(store.values[marketingAskedKey], '1');
    });

    testWidgets('«Non ora» con l\'interruttore acceso: nessun consenso, la scelta non si richiede più', (tester) async {
      final store = MemoryKeyValueStore({lastLocationKey: lequileId});
      final app = await pumpCustomerApp(tester, userId: 'u-1', tokens: unknownPermission(), store: store);
      await tester.tap(key('notifications-prompt-marketing'));
      await tester.tap(key('notifications-prompt-later'));
      await tester.pumpAndSettle();
      expect(app.consent.calls, isEmpty);
      expect(store.values, isNot(contains(marketingWantedKey)));
      expect(store.values[marketingAskedKey], '1');
    });

    testWidgets('il consenso già concesso non viene registrato due volte', (tester) async {
      final store = MemoryKeyValueStore({lastLocationKey: lequileId, marketingWantedKey: '1'});
      final consent = FakeConsentRepository()..devices['tok-1'] = true;
      final app = await pumpCustomerApp(tester, userId: 'u-1', consent: consent, store: store);
      expect(app.consent.calls, isEmpty);
      expect(store.values, isNot(contains(marketingWantedKey)));
    });

    testWidgets('scelta in attesa di un altro utente: non si applica', (tester) async {
      final store = MemoryKeyValueStore({lastLocationKey: lequileId, marketingWantedKey: 'u-9'});
      final app = await pumpCustomerApp(tester, userId: 'u-1', store: store);
      expect(app.consent.calls, isEmpty);
    });
  });
}
