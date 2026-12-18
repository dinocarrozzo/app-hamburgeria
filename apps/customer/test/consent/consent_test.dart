import 'dart:io';

import 'package:customer/consent/marketing_policy.dart';
import 'package:customer/push/push_token_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/consent_fakes.dart';
import '../support/fakes.dart';
import '../support/harness.dart';
import '../support/orders_fakes.dart';

const sheetText =
    "Vuoi ricevere promozioni e offerte dell'Hamburgeria? Al massimo circa una al giorno. Puoi cambiare idea quando vuoi dal profilo.";

Finder key(String k) => find.byKey(Key(k));

/// Versione scritta nel file dell'informativa (quella che l'app deve inviare).
String fileVersion() =>
    parseMarketingPolicy(File('assets/legal/informativa_marketing.md').readAsStringSync()).version;

Future<TestApp> openSheetFromProfile(WidgetTester tester, {FakeConsentRepository? consent, FakePushTokenSource? tokens}) async {
  final app = await pumpCustomerApp(tester, userId: 'u-1', consent: consent, tokens: tokens);
  await app.go('/profile');
  await tester.ensureVisible(key('consent-open'));
  await tester.tap(key('consent-open'));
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

  group('Scelta del consenso (E3)', () {
    testWidgets('interruttore spento all\'inizio; «Salva» invia la versione del file', (tester) async {
      final app = await openSheetFromProfile(tester);
      expect(find.text(sheetText), findsOneWidget);
      expect(consentSwitch(tester).value, isFalse);
      await tester.tap(key('consent-switch'));
      await tester.pumpAndSettle();
      expect(consentSwitch(tester).value, isTrue);
      expect(app.consent.calls, isEmpty, reason: 'nessuna scrittura senza «Salva»');
      await tester.tap(key('consent-save'));
      await tester.pumpAndSettle();
      expect(app.consent.calls.single, (token: 'tok-1', granted: true, policyVersion: fileVersion()));
      expect(find.text(sheetText), findsNothing);
      expect(find.text('Promozioni attive su questo telefono'), findsOneWidget);
    });

    testWidgets('chiudere senza salvare non concede nulla', (tester) async {
      final app = await openSheetFromProfile(tester);
      await tester.tap(key('consent-switch'));
      await tester.pumpAndSettle();
      await tester.tap(key('consent-cancel'));
      await tester.pumpAndSettle();
      expect(app.consent.calls, isEmpty);
    });

    testWidgets('consenso già dato: l\'interruttore lo mostra e si può ritirare', (tester) async {
      final consent = FakeConsentRepository()..devices['tok-1'] = true;
      final app = await openSheetFromProfile(tester, consent: consent);
      expect(consentSwitch(tester).value, isTrue);
      await tester.tap(key('consent-switch'));
      await tester.pumpAndSettle();
      await tester.tap(key('consent-save'));
      await tester.pumpAndSettle();
      expect(app.consent.calls.single.granted, isFalse);
      expect(app.consent.calls.single.policyVersion, fileVersion());
    });

    testWidgets('senza notifiche: interruttore disattivato con la spiegazione (D9)', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.denied;
      final app = await openSheetFromProfile(tester, tokens: tokens);
      expect(consentSwitch(tester).onChanged, isNull);
      expect(find.text('Attiva le notifiche per ricevere le promozioni'), findsWidgets);
      expect(tester.widget<FilledButton>(key('consent-save')).onPressed, isNull);
      expect(app.consent.calls, isEmpty);
    });

    testWidgets('notifiche spente ma consenso attivo: il ritiro resta possibile (GDPR art. 7(3))', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.denied;
      final consent = FakeConsentRepository()..devices['tok-1'] = true;
      final app = await openSheetFromProfile(tester, consent: consent, tokens: tokens);
      expect(consentSwitch(tester).value, isTrue, reason: 'lo stato reale, non «spento»');
      expect(consentSwitch(tester).onChanged, isNotNull);
      expect(tester.widget<FilledButton>(key('consent-save')).onPressed, isNotNull);
      await tester.tap(key('consent-switch'));
      await tester.pumpAndSettle();
      expect(consentSwitch(tester).value, isFalse);
      // ma senza notifiche non si può tornare a concedere
      await tester.tap(key('consent-switch'));
      await tester.pumpAndSettle();
      expect(consentSwitch(tester).value, isFalse, reason: 'concedere resta bloccato (D9)');
      await tester.tap(key('consent-save'));
      await tester.pumpAndSettle();
      expect(app.consent.calls.single, (token: 'tok-1', granted: false, policyVersion: fileVersion()));
      expect(app.consent.devices['tok-1'], isFalse);
    });

    testWidgets('notifiche spente e consenso attivo: la riga del profilo dice la verità', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.denied;
      final consent = FakeConsentRepository()..devices['tok-1'] = true;
      final app = await pumpCustomerApp(tester, userId: 'u-1', consent: consent, tokens: tokens);
      await app.go('/profile');
      await tester.ensureVisible(key('consent-open'));
      await tester.pumpAndSettle();
      expect(find.text('Promozioni attive su questo telefono, ma le notifiche sono spente'), findsOneWidget);
      expect(find.text('Attiva le notifiche per ricevere le promozioni'), findsNothing);
    });

    testWidgets('token non leggibile: nessuna scelta possibile, messaggio chiaro', (tester) async {
      final tokens = FakePushTokenSource()..tokenError = StateError('boom');
      final app = await openSheetFromProfile(tester, tokens: tokens);
      expect(consentSwitch(tester).onChanged, isNull);
      expect(tester.widget<FilledButton>(key('consent-save')).onPressed, isNull);
      expect(find.textContaining('Non riusciamo a riconoscere questo telefono'), findsOneWidget);
      expect(app.consent.calls, isEmpty);
    });

    testWidgets('senza token (web): interruttore disattivato', (tester) async {
      final tokens = FakePushTokenSource(token: null)..status = PushPermission.notApplicable;
      await openSheetFromProfile(tester, tokens: tokens);
      expect(consentSwitch(tester).onChanged, isNull);
    });

    testWidgets('versione non più in vigore: messaggio semplice, nessun testo del server', (tester) async {
      final consent = FakeConsentRepository()..setError = rpcError('invalid_policy_version');
      await openSheetFromProfile(tester, consent: consent);
      await tester.tap(key('consent-switch'));
      await tester.pumpAndSettle();
      await tester.tap(key('consent-save'));
      await tester.pumpAndSettle();
      expect(find.textContaining("L'informativa sulle promozioni è cambiata"), findsOneWidget);
      expect(find.textContaining('invalid_policy_version'), findsNothing);
    });

    testWidgets('link al testo completo', (tester) async {
      final app = await openSheetFromProfile(tester);
      await tester.tap(key('consent-policy-link'));
      await tester.pumpAndSettle();
      expect(app.location, '/privacy/marketing');
      expect(find.textContaining('INFORMATIVA SULLE PROMOZIONI'), findsOneWidget);
    });

    testWidgets('dopo «Attiva le notifiche» concesso: la scelta si propone una volta', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.unknown;
      final app = await pumpCustomerApp(tester, tokens: tokens);
      await app.go('/login');
      await app.auth.signIn(email: 'mario@posta.it', password: 'password1');
      await tester.pumpAndSettle();
      await tester.tap(key('notifications-prompt-enable'));
      await tester.pumpAndSettle();
      expect(find.text(sheetText), findsOneWidget);
      expect(consentSwitch(tester).value, isFalse);
    });

    testWidgets('notifiche negate dalla pagina: nessuna proposta', (tester) async {
      final tokens = FakePushTokenSource()
        ..status = PushPermission.unknown
        ..requestResult = PushPermission.denied;
      final app = await pumpCustomerApp(tester, tokens: tokens);
      await app.go('/login');
      await app.auth.signIn(email: 'mario@posta.it', password: 'password1');
      await tester.pumpAndSettle();
      await tester.tap(key('notifications-prompt-enable'));
      await tester.pumpAndSettle();
      expect(find.text(sheetText), findsNothing);
    });
  });

  group('Dopo un nuovo accesso (il consenso non si ripristina da solo)', () {
    testWidgets('ultima scelta «sì» e telefono senza consenso: la home lo propone', (tester) async {
      final consent = FakeConsentRepository()..last = true;
      final app = await pumpCustomerApp(tester, consent: consent);
      await app.go('/login');
      await app.auth.signIn(email: 'mario@posta.it', password: 'password1');
      await tester.pumpAndSettle();
      expect(app.location, '/');
      expect(find.text('Vuoi continuare a ricevere le promozioni?'), findsOneWidget);
      expect(app.consent.calls, isEmpty, reason: 'serve un\'azione esplicita');
      await tester.tap(key('consent-reprompt-yes'));
      await tester.pumpAndSettle();
      expect(find.text(sheetText), findsOneWidget);
      expect(consentSwitch(tester).value, isFalse);
    });

    testWidgets('«No, grazie» nasconde la proposta senza scrivere nulla', (tester) async {
      final consent = FakeConsentRepository()..last = true;
      final app = await pumpCustomerApp(tester, consent: consent);
      await app.go('/login');
      await app.auth.signIn(email: 'mario@posta.it', password: 'password1');
      await tester.pumpAndSettle();
      await tester.tap(key('consent-reprompt-no'));
      await tester.pumpAndSettle();
      expect(find.text('Vuoi continuare a ricevere le promozioni?'), findsNothing);
      expect(app.consent.calls, isEmpty);
    });

    testWidgets('ultima scelta «no» o nessuna: nessuna proposta', (tester) async {
      for (final last in [false, null]) {
        final consent = FakeConsentRepository()..last = last;
        final app = await pumpCustomerApp(tester, consent: consent);
        await app.go('/login');
        await app.auth.signIn(email: 'mario@posta.it', password: 'password1');
        await tester.pumpAndSettle();
        expect(find.text('Vuoi continuare a ricevere le promozioni?'), findsNothing, reason: '$last');
      }
    });

    testWidgets('avvio a freddo con sessione: nessuna proposta', (tester) async {
      final consent = FakeConsentRepository()..last = true;
      await pumpCustomerApp(tester, userId: 'u-1', consent: consent);
      expect(find.text('Vuoi continuare a ricevere le promozioni?'), findsNothing);
    });

    testWidgets('telefono già con il consenso: nessuna proposta', (tester) async {
      final consent = FakeConsentRepository()
        ..last = true
        ..devices['tok-1'] = true;
      final app = await pumpCustomerApp(tester, consent: consent);
      await app.go('/login');
      await app.auth.signIn(email: 'mario@posta.it', password: 'password1');
      await tester.pumpAndSettle();
      expect(find.text('Vuoi continuare a ricevere le promozioni?'), findsNothing);
    });
  });
}
