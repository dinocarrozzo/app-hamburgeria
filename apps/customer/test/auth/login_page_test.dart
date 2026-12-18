import 'dart:async';

import 'package:customer/auth/auth_failure.dart';
import 'package:customer/auth/login_page.dart';
import 'package:customer/auth/verify_code_page.dart';
import 'package:customer/home/home_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import '../support/harness.dart';

void main() {
  Future<TestApp> openLogin(WidgetTester t, {FakeAuthRepository? auth, String path = '/login'}) async {
    final app = await pumpCustomerApp(t, auth: auth);
    await app.go(path);
    return app;
  }

  testWidgets('validazione in italiano, nessuna chiamata', (t) async {
    final app = await openLogin(t);
    await t.tap(find.byKey(const Key('login-submit')));
    await t.pumpAndSettle();
    expect(find.text("Inserisci l'email"), findsOneWidget);
    expect(find.text('Inserisci la password'), findsOneWidget);
    await t.enterText(find.byKey(const Key('login-email')), 'mario');
    await t.tap(find.byKey(const Key('login-submit')));
    await t.pumpAndSettle();
    expect(find.text('Email non valida'), findsOneWidget);
    expect(app.auth.signIns, isEmpty);
  });

  testWidgets('errore mappato, mai il testo del server', (t) async {
    final auth = FakeAuthRepository()..signInError = failure(AuthFailureKind.invalidCredentials);
    final app = await openLogin(t, auth: auth);
    await t.enterText(find.byKey(const Key('login-email')), ' mario@posta.it ');
    await t.enterText(find.byKey(const Key('login-password')), 'sbagliata');
    await t.tap(find.byKey(const Key('login-submit')));
    await t.pumpAndSettle();
    expect(find.text('Email o password non corrette'), findsOneWidget);
    expect(app.auth.signIns.single.email, 'mario@posta.it');
    expect(find.byType(LoginPage), findsOneWidget);
  });

  testWidgets('pulsante disattivato durante la chiamata: un solo accesso', (t) async {
    final auth = FakeAuthRepository()..signInGate = Completer<void>();
    final app = await openLogin(t, auth: auth);
    await t.enterText(find.byKey(const Key('login-email')), 'mario@posta.it');
    await t.enterText(find.byKey(const Key('login-password')), 'segreta123');
    // Due tocchi nello stesso frame: la guardia interna ne lascia passare uno solo.
    await t.tap(find.byKey(const Key('login-submit')));
    await t.tap(find.byKey(const Key('login-submit')));
    await t.pump();
    expect(app.auth.signIns, hasLength(1));
    final button = t.widget<FilledButton>(
        find.descendant(of: find.byKey(const Key('login-submit')), matching: find.byType(FilledButton)));
    expect(button.onPressed, isNull);
    await t.tap(find.byKey(const Key('login-submit')), warnIfMissed: false);
    await t.pump();
    expect(app.auth.signIns, hasLength(1));
    auth.signInGate!.complete();
    await t.pumpAndSettle();
    expect(app.location, '/');
  });

  testWidgets('email non confermata: «Inserisci il codice» porta al codice con l\'email', (t) async {
    final auth = FakeAuthRepository()..signInError = failure(AuthFailureKind.emailNotConfirmed);
    final app = await openLogin(t, auth: auth, path: '/login?next=%2Fcheckout');
    await t.enterText(find.byKey(const Key('login-email')), 'mario@posta.it');
    await t.enterText(find.byKey(const Key('login-password')), 'segreta123');
    await t.tap(find.byKey(const Key('login-submit')));
    await t.pumpAndSettle();
    expect(find.text('Conferma la tua email con il codice che ti abbiamo inviato'), findsOneWidget);
    await t.tap(find.text('Inserisci il codice'));
    await t.pumpAndSettle();
    expect(find.byType(VerifyCodePage), findsOneWidget);
    expect(app.location, '/verify?next=%2Fcheckout');
    expect(t.widget<TextFormField>(find.byKey(const Key('verify-email'))).controller!.text,
        'mario@posta.it');
    expect(app.location, isNot(contains('mario')), reason: "l'email non va nell'indirizzo");
  });

  testWidgets('«Continua senza account» porta alla home da ospite', (t) async {
    final app = await openLogin(t, path: '/login?next=%2Fcheckout');
    await t.ensureVisible(find.byKey(const Key('login-guest')));
    await t.tap(find.byKey(const Key('login-guest')));
    await t.pumpAndSettle();
    expect(app.location, '/');
    expect(find.byType(HomePage), findsOneWidget);
  });

  testWidgets('«Crea un account» e «Password dimenticata?» portano con sé next', (t) async {
    final app = await openLogin(t, path: '/login?next=%2Fcheckout');
    await t.ensureVisible(find.text('Crea un account'));
    await t.tap(find.text('Crea un account'));
    await t.pumpAndSettle();
    expect(app.location, '/signup?next=%2Fcheckout');
    await app.go('/login?next=%2Fcheckout');
    await t.ensureVisible(find.text('Password dimenticata?'));
    await t.tap(find.text('Password dimenticata?'));
    await t.pumpAndSettle();
    expect(app.location, '/reset?next=%2Fcheckout');
  });

  test('withNext scarta destinazioni non sicure', () {
    expect(withNext('/signup', '/checkout'), '/signup?next=%2Fcheckout');
    expect(withNext('/signup', 'https://x'), '/signup');
    expect(withNext('/signup', null), '/signup');
  });

  testWidgets('«Mostra password» rende leggibile la password e torna nascosta', (t) async {
    await openLogin(t);
    bool obscured() => t
        .widget<EditableText>(find.descendant(
            of: find.byKey(const Key('login-password')), matching: find.byType(EditableText)))
        .obscureText;
    expect(obscured(), isTrue);
    await t.tap(find.byTooltip('Mostra password'));
    await t.pump();
    expect(obscured(), isFalse);
    await t.tap(find.byTooltip('Nascondi password'));
    await t.pump();
    expect(obscured(), isTrue);
  });
}
