import 'dart:io';

import 'package:customer/consent/marketing_policy.dart';
import 'package:customer/push/push_token_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/consent_fakes.dart';
import '../support/fakes.dart';
import '../support/harness.dart';
import '../support/orders_fakes.dart';

Finder key(String k) => find.byKey(Key(k));

/// Versione scritta nel file dell'informativa (quella che l'app deve inviare).
String fileVersion() =>
    parseMarketingPolicy(File('assets/legal/informativa_marketing.md').readAsStringSync()).version;

Future<TestApp> openProfile(WidgetTester tester, {FakeConsentRepository? consent, FakePushTokenSource? tokens}) async {
  final app = await pumpCustomerApp(tester, userId: 'u-1', consent: consent, tokens: tokens);
  await app.go('/profile');
  await tester.scrollUntilVisible(key('consent-switch'), 200, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
  return app;
}

Switch consentSwitch(WidgetTester tester) => tester.widget<Switch>(find.descendant(of: key('consent-switch'), matching: find.byType(Switch)));

void main() {
  group('Informativa sulle promozioni', () {
    test('la versione del file è ben formata (come la vuole set_marketing_consent)', () {
      expect(fileVersion(), 'marketing-2026-12-v1');
      expect(RegExp(r'^[A-Za-z0-9._-]{1,100}$').hasMatch(fileVersion()), isTrue);
    });

    test('senza riga di versione: errore (mai una versione inventata)', () {
      expect(() => parseMarketingPolicy('testo senza versione'), throwsFormatException);
      expect(() => parseMarketingPolicy('versione: con spazi\n'), throwsFormatException);
      expect(parseMarketingPolicy('versione: v-1\nCiao').text, 'Ciao');
    });
  });

  group('Riga «Promozioni» in fondo al profilo', () {
    testWidgets('è l\'ultima riga, spenta di default, senza inviti altrove', (tester) async {
      await openProfile(tester);
      expect(consentSwitch(tester).value, isFalse);
      final row = tester.getTopLeft(key('consent-open')).dy;
      for (final k in ['profile-export', 'profile-signout', 'profile-delete']) {
        expect(tester.getTopLeft(key(k)).dy, lessThan(row), reason: k);
      }
      expect(find.text('Privacy'), findsNothing);
      expect(tester.getTopLeft(find.text('Informativa privacy')).dy, lessThan(row));
    });

    testWidgets('accendere registra subito il consenso con la versione del file', (tester) async {
      final app = await openProfile(tester);
      await tester.tap(key('consent-switch'));
      await tester.pumpAndSettle();
      expect(app.consent.calls.single, (token: 'tok-1', granted: true, policyVersion: fileVersion()));
      expect(consentSwitch(tester).value, isTrue);
    });

    testWidgets('consenso già dato: spegnere lo ritira', (tester) async {
      final consent = FakeConsentRepository()..devices['tok-1'] = true;
      final app = await openProfile(tester, consent: consent);
      expect(consentSwitch(tester).value, isTrue);
      await tester.tap(key('consent-switch'));
      await tester.pumpAndSettle();
      expect(app.consent.calls.single, (token: 'tok-1', granted: false, policyVersion: fileVersion()));
      expect(consentSwitch(tester).value, isFalse);
    });

    testWidgets('senza notifiche non si può concedere (D9)', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.denied;
      final app = await openProfile(tester, tokens: tokens);
      expect(consentSwitch(tester).onChanged, isNull);
      expect(find.text('Attiva prima le notifiche'), findsOneWidget);
      expect(app.consent.calls, isEmpty);
    });

    testWidgets('notifiche spente ma consenso attivo: il ritiro resta possibile (GDPR art. 7(3))', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.denied;
      final consent = FakeConsentRepository()..devices['tok-1'] = true;
      final app = await openProfile(tester, consent: consent, tokens: tokens);
      expect(consentSwitch(tester).value, isTrue);
      expect(consentSwitch(tester).onChanged, isNotNull);
      await tester.tap(key('consent-switch'));
      await tester.pumpAndSettle();
      expect(app.consent.calls.single, (token: 'tok-1', granted: false, policyVersion: fileVersion()));
      expect(app.consent.devices['tok-1'], isFalse);
    });

    testWidgets('token non leggibile o assente: interruttore disattivato', (tester) async {
      await openProfile(tester, tokens: FakePushTokenSource()..tokenError = StateError('boom'));
      expect(consentSwitch(tester).onChanged, isNull);
      await tester.pumpWidget(const SizedBox());
      await openProfile(tester, tokens: FakePushTokenSource(token: null)..status = PushPermission.notApplicable);
      expect(consentSwitch(tester).onChanged, isNull);
    });

    testWidgets('versione non più in vigore: messaggio semplice, nessun testo del server', (tester) async {
      final consent = FakeConsentRepository()..setError = rpcError('invalid_policy_version');
      await openProfile(tester, consent: consent);
      await tester.tap(key('consent-switch'));
      await tester.pumpAndSettle();
      expect(find.textContaining("L'informativa sulle promozioni è cambiata"), findsOneWidget);
      expect(find.textContaining('invalid_policy_version'), findsNothing);
      expect(consentSwitch(tester).value, isFalse);
    });

    testWidgets('link all\'informativa', (tester) async {
      final app = await openProfile(tester);
      await tester.scrollUntilVisible(key('consent-policy-link'), 100, scrollable: find.byType(Scrollable).first);
      await tester.tap(key('consent-policy-link'));
      await tester.pumpAndSettle();
      expect(app.location, '/privacy/marketing');
      expect(find.textContaining('INFORMATIVA SULLE PROMOZIONI'), findsOneWidget);
    });

    testWidgets('l\'ospite non la vede', (tester) async {
      final app = await pumpCustomerApp(tester);
      await app.go('/profile');
      expect(key('consent-switch'), findsNothing);
    });
  });

  group('Pulsante «Attiva le promo» nel menu (solo attivazione)', () {
    Future<TestApp> altro(WidgetTester t, {String? userId = 'u-1', FakeConsentRepository? consent, FakePushTokenSource? tokens}) async {
      final app = await pumpCustomerApp(t, userId: userId, consent: consent, tokens: tokens);
      await app.go('/altro');
      return app;
    }

    testWidgets('promozioni non attive: giallo, a tutta larghezza; il tocco apre la finestra, serve la conferma', (tester) async {
      final app = await altro(tester);
      expect(key('altro-activate-promo'), findsOneWidget);
      final button = tester.widget<FilledButton>(key('altro-activate-promo'));
      expect(button.style!.backgroundColor!.resolve({}), const Color(0xFFF8C000));
      expect(tester.getSize(key('altro-activate-promo')).width, greaterThan(300));
      await tester.tap(key('altro-activate-promo'));
      await tester.pumpAndSettle();
      expect(app.consent.calls, isEmpty, reason: 'il solo tocco non attiva nulla');
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      expect(tester.widget<FilledButton>(key('consent-save')).onPressed, isNull);
      await tester.tap(key('consent-sheet-switch'));
      await tester.pumpAndSettle();
      await tester.tap(key('consent-save'));
      await tester.pumpAndSettle();
      expect(app.consent.calls.single, (token: 'tok-1', granted: true, policyVersion: fileVersion()));
      expect(key('altro-activate-promo'), findsNothing, reason: 'sparisce subito dopo il successo');
    });

    testWidgets('«Non ora»: nessun consenso e il pulsante resta', (tester) async {
      final app = await altro(tester);
      await tester.tap(key('altro-activate-promo'));
      await tester.pumpAndSettle();
      await tester.tap(key('consent-cancel'));
      await tester.pumpAndSettle();
      expect(app.consent.calls, isEmpty);
      expect(key('altro-activate-promo'), findsOneWidget);
    });

    testWidgets('promozioni attive: nessun pulsante e nessun interruttore nel menu', (tester) async {
      final consent = FakeConsentRepository()..devices['tok-1'] = true;
      await altro(tester, consent: consent);
      expect(key('altro-activate-promo'), findsNothing);
      expect(find.byType(Switch), findsNothing);
    });

    testWidgets('stato non leggibile (token assente): il pulsante non compare', (tester) async {
      await altro(tester, tokens: FakePushTokenSource()..tokenError = StateError('boom'));
      expect(key('altro-activate-promo'), findsNothing);
    });

    testWidgets('ospite: porta all\'accesso e poi alla finestra del consenso', (tester) async {
      final app = await altro(tester, userId: null);
      await tester.tap(key('altro-activate-promo'));
      await tester.pumpAndSettle();
      expect(app.location, startsWith('/login'));
      await app.auth.signIn(email: 'mario@posta.it', password: 'password1');
      await tester.pumpAndSettle();
      expect(app.location, '/altro');
      expect(key('consent-save'), findsOneWidget);
      expect(app.consent.calls, isEmpty);
    });
  });

  group('Nessun altro invito', () {
    testWidgets('«Altro» non ha la voce dell\'informativa marketing', (tester) async {
      final app = await pumpCustomerApp(tester, userId: 'u-1');
      await app.go('/altro');
      expect(key('altro-privacy-marketing'), findsNothing);
      expect(find.textContaining('arketing'), findsNothing);
    });

    testWidgets('dopo un nuovo accesso la home non propone le promozioni', (tester) async {
      final consent = FakeConsentRepository()..last = true;
      final app = await pumpCustomerApp(tester, consent: consent);
      await app.go('/login');
      await app.auth.signIn(email: 'mario@posta.it', password: 'password1');
      await tester.pumpAndSettle();
      expect(find.textContaining('Vuoi continuare'), findsNothing);
      expect(app.consent.calls, isEmpty);
    });
  });
}
