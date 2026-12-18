import 'dart:async';

import 'package:customer/auth/auth_failure.dart';
import 'package:customer/auth/auth_repository.dart';
import 'package:customer/auth/verify_code_page.dart';
import 'package:customer/legal/privacy_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import '../support/harness.dart';

Future<void> fill(WidgetTester t, {bool privacy = true}) async {
  await t.enterText(find.byKey(const Key('signup-name')), '  Mario Rossi ');
  await t.enterText(find.byKey(const Key('signup-phone')), '+39 333 1234567');
  await t.enterText(find.byKey(const Key('signup-email')), 'mario@posta.it ');
  await t.enterText(find.byKey(const Key('signup-password')), 'segreta123');
  if (privacy) {
    await t.ensureVisible(find.byKey(const Key('signup-privacy-check')));
    await t.tap(find.byKey(const Key('signup-privacy-check')));
  }
  await t.pump();
}

Future<void> submit(WidgetTester t) async {
  await t.ensureVisible(find.byKey(const Key('signup-submit')));
  await t.tap(find.byKey(const Key('signup-submit')));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('tutti i campi obbligatori, messaggi italiani', (t) async {
    final app = await pumpCustomerApp(t);
    await app.go('/signup');
    await submit(t);
    expect(find.text('Inserisci nome e cognome'), findsOneWidget);
    expect(find.text('Inserisci il numero di telefono'), findsOneWidget);
    expect(find.text("Inserisci l'email"), findsOneWidget);
    expect(find.text('Inserisci la password'), findsOneWidget);
    expect(find.text("Conferma di aver letto l'informativa"), findsOneWidget);
    expect(app.auth.signUps, isEmpty);
  });

  testWidgets('casella privacy obbligatoria', (t) async {
    final app = await pumpCustomerApp(t);
    await app.go('/signup');
    await fill(t, privacy: false);
    await submit(t);
    expect(find.text("Conferma di aver letto l'informativa"), findsOneWidget);
    expect(app.auth.signUps, isEmpty);
  });

  testWidgets('password corta e telefono non valido', (t) async {
    final app = await pumpCustomerApp(t);
    await app.go('/signup');
    await fill(t);
    await t.enterText(find.byKey(const Key('signup-password')), 'corta');
    await t.enterText(find.byKey(const Key('signup-phone')), '333-12');
    await submit(t);
    expect(find.text('La password deve avere almeno 8 caratteri'), findsOneWidget);
    expect(find.text('Numero non valido: solo cifre, spazi e il + iniziale'), findsOneWidget);
    expect(app.auth.signUps, isEmpty);
  });

  testWidgets('metadati inviati ripuliti, poi codice con attesa per il reinvio', (t) async {
    final app = await pumpCustomerApp(t);
    await app.go('/signup?next=%2Fcheckout');
    await fill(t);
    await submit(t);
    expect(app.auth.signUps.single, {
      'email': 'mario@posta.it',
      'password': 'segreta123',
      'full_name': 'Mario Rossi',
      'phone': '+39 333 1234567',
    });
    expect(find.byType(VerifyCodePage), findsOneWidget);
    expect(app.location, '/verify?sent=1&next=%2Fcheckout');
    expect(find.text('Invia di nuovo tra 60 s'), findsOneWidget);
    expect(t.widget<TextFormField>(find.byKey(const Key('verify-email'))).controller!.text,
        'mario@posta.it');
  });

  testWidgets('email già registrata: messaggio dedicato', (t) async {
    final auth = FakeAuthRepository()..signUpError = failure(AuthFailureKind.emailAlreadyRegistered);
    final app = await pumpCustomerApp(t, auth: auth);
    await app.go('/signup');
    await fill(t);
    await submit(t);
    expect(find.text('Questa email è già registrata: accedi o recupera la password'), findsOneWidget);
  });

  testWidgets('conferma email disattivata nel progetto: già dentro, va a next', (t) async {
    final auth = FakeAuthRepository()..signUpResult = SignUpResult.signedIn;
    final app = await pumpCustomerApp(t, auth: auth);
    await app.go('/signup?next=%2Forders');
    await fill(t);
    await submit(t);
    expect(app.location, '/orders');
  });

  testWidgets("link all'informativa privacy", (t) async {
    final app = await pumpCustomerApp(t);
    await app.go('/signup');
    await t.ensureVisible(find.text("Leggi l'informativa privacy"));
    await t.tap(find.text("Leggi l'informativa privacy"));
    await t.pumpAndSettle();
    expect(find.byType(PrivacyPage), findsOneWidget);
    expect(find.textContaining('INFORMATIVA PRIVACY'), findsOneWidget);
  });

  testWidgets('doppio tocco su «Crea account» nello stesso frame: una sola registrazione',
      (t) async {
    final auth = FakeAuthRepository()..signUpGate = Completer<void>();
    final app = await pumpCustomerApp(t, auth: auth);
    await app.go('/signup');
    await fill(t);
    await t.ensureVisible(find.byKey(const Key('signup-submit')));
    await t.tap(find.byKey(const Key('signup-submit')));
    await t.tap(find.byKey(const Key('signup-submit')));
    await t.pump();
    expect(app.auth.signUps, hasLength(1));
    auth.signUpGate!.complete();
    await t.pumpAndSettle();
    expect(app.auth.signUps, hasLength(1));
  });
}
