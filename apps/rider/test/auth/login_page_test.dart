import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rider/auth/auth_failure.dart';
import 'package:rider/auth/login_page.dart';
import 'package:rider/auth/reset_password_page.dart';

import '../support/fakes.dart';
import '../support/harness.dart';

void main() {
  Future<TestApp> openLogin(WidgetTester t, {FakeAuthRepository? auth, String path = '/login'}) async {
    final app = await pumpRiderApp(t, auth: auth);
    await app.go(path);
    return app;
  }

  Future<void> fillAndSubmit(WidgetTester t, {String email = 'luca@posta.it', String password = 'segreta123'}) async {
    await t.enterText(find.byKey(const Key('login-email')), email);
    await t.enterText(find.byKey(const Key('login-password')), password);
    await t.tap(find.byKey(const Key('login-submit')));
    await t.pumpAndSettle();
  }

  testWidgets('senza sessione si parte dall\'accesso', (t) async {
    final app = await pumpRiderApp(t);
    expect(app.location, '/login');
    expect(find.byType(LoginPage), findsOneWidget);
  });

  testWidgets('validazione in italiano, nessuna chiamata', (t) async {
    final app = await openLogin(t);
    await t.tap(find.byKey(const Key('login-submit')));
    await t.pumpAndSettle();
    expect(find.text("Inserisci l'email"), findsOneWidget);
    expect(find.text('Inserisci la password'), findsOneWidget);
    await t.enterText(find.byKey(const Key('login-email')), 'luca');
    await t.tap(find.byKey(const Key('login-submit')));
    await t.pumpAndSettle();
    expect(find.text('Email non valida'), findsOneWidget);
    expect(app.auth.signIns, isEmpty);
  });

  testWidgets('errore mappato, mai il testo del server', (t) async {
    final auth = FakeAuthRepository()..signInError = failure(AuthFailureKind.invalidCredentials);
    final app = await openLogin(t, auth: auth);
    await fillAndSubmit(t, email: ' luca@posta.it ', password: 'sbagliata');
    expect(find.text('Email o password non corrette'), findsOneWidget);
    expect(app.auth.signIns.single.email, 'luca@posta.it');
    expect(find.byType(LoginPage), findsOneWidget);
  });

  testWidgets('un errore sconosciuto dà il messaggio generico', (t) async {
    final auth = FakeAuthRepository()..signInError = StateError('relation "profiles" does not exist');
    await openLogin(t, auth: auth);
    await fillAndSubmit(t);
    expect(find.text('Qualcosa non ha funzionato. Riprova tra poco.'), findsOneWidget);
    expect(find.textContaining('relation'), findsNothing);
  });

  testWidgets('pulsante disattivato durante la chiamata: un solo accesso', (t) async {
    final auth = FakeAuthRepository()..signInGate = Completer<void>();
    final app = await openLogin(t, auth: auth);
    await t.enterText(find.byKey(const Key('login-email')), 'luca@posta.it');
    await t.enterText(find.byKey(const Key('login-password')), 'segreta123');
    // Due tocchi nello stesso frame: la guardia interna ne lascia passare uno solo.
    await t.tap(find.byKey(const Key('login-submit')));
    await t.tap(find.byKey(const Key('login-submit')));
    await t.pump();
    expect(app.auth.signIns, hasLength(1));
    final button = t.widget<FilledButton>(
        find.descendant(of: find.byKey(const Key('login-submit')), matching: find.byType(FilledButton)));
    expect(button.onPressed, isNull);
    auth.signInGate!.complete();
    await t.pumpAndSettle();
    expect(app.location, '/shift', reason: 'un rider arriva alla pagina «Turno»');
  });

  testWidgets('NESSUN collegamento di registrazione né accesso da ospite', (t) async {
    await openLogin(t);
    for (final text in ['Crea un account', 'Crea account', 'Registrati', 'Continua senza account']) {
      expect(find.textContaining(text), findsNothing, reason: text);
    }
    expect(find.text('Primo accesso o password dimenticata?'), findsOneWidget);
  });

  testWidgets('nel router non esiste nessuna pagina di registrazione', (t) async {
    final app = await pumpRiderApp(t, userId: 'r-1');
    for (final p in ['/signup', '/verify', '/register']) {
      await app.go(p);
      expect(find.text('Pagina non trovata'), findsOneWidget, reason: p);
    }
  });

  testWidgets('«Primo accesso» porta al recupero con codice', (t) async {
    final app = await openLogin(t, path: '/login?next=%2Fdeliveries');
    await t.tap(find.byKey(const Key('login-first-access')));
    await t.pumpAndSettle();
    expect(find.byType(ResetPasswordPage), findsOneWidget);
    expect(app.location, '/reset?next=%2Fdeliveries');
  });

  testWidgets('accesso con ritorno alla schermata richiesta', (t) async {
    final app = await pumpRiderApp(t);
    await app.go('/deliveries');
    expect(app.location, '/login?next=%2Fdeliveries');
    await fillAndSubmit(t);
    expect(app.location, '/deliveries');
  });
}
