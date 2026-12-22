import 'dart:async';

import 'package:admin/auth/auth_errors.dart';
import 'package:admin/auth/login_page.dart';
import 'package:admin/auth/role_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/fakes.dart';

Future<void> pumpLogin(WidgetTester tester, FakeAuthRepository repo) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [authRepositoryProvider.overrideWithValue(repo)],
    child: const MaterialApp(home: LoginPage()),
  ));
}

Finder field(String label) => find.widgetWithText(TextFormField, label);

Future<void> openRecovery(WidgetTester tester) async {
  await tester.tap(find.text('Password dimenticata?'));
  await tester.pumpAndSettle();
}

Future<void> sendCode(WidgetTester tester, {String email = 'a@b.it'}) async {
  await tester.enterText(field('Email'), email);
  await tester.tap(find.text('Invia il codice'));
  await tester.pump();
  await tester.pump();
}

Future<void> confirmCode(WidgetTester tester, String code) async {
  await tester.enterText(field('Codice di 6 cifre'), code);
  await tester.tap(find.text('Conferma il codice'));
  await tester.pump();
  await tester.pump();
}

Future<void> savePassword(WidgetTester tester, String a, String b) async {
  await tester.enterText(field('Nuova password'), a);
  await tester.enterText(field('Ripeti la nuova password'), b);
  await tester.tap(find.text('Salva la nuova password'));
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('il login ha il link «Password dimenticata?» che apre il primo passo', (tester) async {
    await pumpLogin(tester, FakeAuthRepository());
    expect(find.text('Password dimenticata?'), findsOneWidget);
    await openRecovery(tester);
    expect(find.text('Invia il codice'), findsOneWidget);
    expect(field('Email'), findsOneWidget);
  });

  testWidgets('passo 1: email non valida non invia nulla', (tester) async {
    final repo = FakeAuthRepository();
    await pumpLogin(tester, repo);
    await openRecovery(tester);
    await sendCode(tester, email: 'nonvalida');
    expect(find.text('Email non valida'), findsOneWidget);
    expect(repo.resetRequests, isEmpty);
  });

  testWidgets('percorso completo: email -> codice -> nuova password -> si torna alla radice',
      (tester) async {
    final repo = FakeAuthRepository();
    await pumpLogin(tester, repo);
    await openRecovery(tester);
    await sendCode(tester, email: '  a@b.it ');
    expect(repo.resetRequests, ['a@b.it']);
    expect(find.text(passwordResetSentMessage), findsOneWidget);

    await confirmCode(tester, '123456');
    expect(repo.verifies.single, (email: 'a@b.it', code: '123456'));
    expect(find.text('Codice verificato: ora scegli la nuova password'), findsOneWidget);
    expect(field('Codice di 6 cifre'), findsNothing);

    await savePassword(tester, 'nuovapass1', 'nuovapass1');
    expect(repo.passwordUpdates, ['nuovapass1']);
    await tester.pumpAndSettle();
    expect(find.byType(LoginPage), findsOneWidget);
    expect(find.text('Password salvata: sei dentro'), findsOneWidget);
  });

  testWidgets('email sconosciuta o errore del server: stesso messaggio e si passa al codice',
      (tester) async {
    final repo = FakeAuthRepository()
      ..resetError = const AuthException('User not found SEGRETO', code: 'user_not_found');
    await pumpLogin(tester, repo);
    await openRecovery(tester);
    await sendCode(tester);
    expect(find.text(passwordResetSentMessage), findsOneWidget);
    expect(find.textContaining('SEGRETO'), findsNothing);
    expect(field('Codice di 6 cifre'), findsOneWidget);
  });

  testWidgets('rete assente alla richiesta: messaggio di rete, si resta sul primo passo',
      (tester) async {
    final repo = FakeAuthRepository()..resetError = TimeoutException('t');
    await pumpLogin(tester, repo);
    await openRecovery(tester);
    await sendCode(tester);
    expect(find.text(networkAuthMessage), findsOneWidget);
    expect(find.text('Invia il codice'), findsOneWidget);
    expect(field('Codice di 6 cifre'), findsNothing);
  });

  testWidgets('troppi tentativi: messaggio dedicato', (tester) async {
    final repo = FakeAuthRepository()
      ..resetError = const AuthException('x', code: 'over_email_send_rate_limit');
    await pumpLogin(tester, repo);
    await openRecovery(tester);
    await sendCode(tester);
    expect(find.text('Troppi tentativi: riprova tra qualche minuto'), findsOneWidget);
  });

  testWidgets('passo 2: il codice deve avere 6 cifre e accetta solo cifre', (tester) async {
    final repo = FakeAuthRepository();
    await pumpLogin(tester, repo);
    await openRecovery(tester);
    await sendCode(tester);
    await confirmCode(tester, '12ab345');
    expect(tester.widget<TextField>(find.descendant(
            of: field('Codice di 6 cifre'), matching: find.byType(TextField)))
        .controller!
        .text, '12345');
    expect(find.text('Il codice ha 6 cifre'), findsOneWidget);
    expect(repo.verifies, isEmpty);
  });

  testWidgets('codice sbagliato o scaduto: messaggio fisso, nessun testo del server, si riprova',
      (tester) async {
    final repo = FakeAuthRepository()
      ..verifyError = const AuthException('Token has expired SEGRETO', code: 'otp_expired');
    await pumpLogin(tester, repo);
    await openRecovery(tester);
    await sendCode(tester);
    await confirmCode(tester, '123456');
    expect(find.text('Codice non valido o scaduto: chiedine uno nuovo'), findsOneWidget);
    expect(find.textContaining('SEGRETO'), findsNothing);
    expect(field('Nuova password'), findsNothing);
    // Si può chiedere un altro codice.
    await tester.tap(find.text('Non è arrivato? Richiedi un altro codice'));
    await tester.pump();
    expect(find.text('Invia il codice'), findsOneWidget);
  });

  testWidgets('password: minimo 8 caratteri e doppio inserimento uguale', (tester) async {
    final repo = FakeAuthRepository();
    await pumpLogin(tester, repo);
    await openRecovery(tester);
    await sendCode(tester);
    await confirmCode(tester, '123456');
    await savePassword(tester, 'corta', 'corta');
    expect(find.text('La password deve avere almeno 8 caratteri'), findsOneWidget);
    await savePassword(tester, 'abcdefgh1', 'abcdefgh2');
    expect(find.text('Le due password non coincidono'), findsOneWidget);
    expect(repo.passwordUpdates, isEmpty);
  });

  testWidgets('salvataggio fallito: errore italiano e nuovo tentativo SENZA un nuovo codice',
      (tester) async {
    final repo = FakeAuthRepository()
      ..updateError = const AuthException('New password should be different SEGRETO', code: 'same_password');
    await pumpLogin(tester, repo);
    await openRecovery(tester);
    await sendCode(tester);
    await confirmCode(tester, '123456');
    await savePassword(tester, 'vecchiapass', 'vecchiapass');
    expect(find.text('La nuova password deve essere diversa da quella attuale'), findsOneWidget);
    expect(find.textContaining('SEGRETO'), findsNothing);
    expect(field('Codice di 6 cifre'), findsNothing);

    repo.updateError = TimeoutException('t');
    await tester.tap(find.text('Salva la nuova password'));
    await tester.pump();
    await tester.pump();
    expect(find.text(networkAuthMessage), findsOneWidget);

    repo.updateError = null;
    await tester.tap(find.text('Salva la nuova password'));
    await tester.pumpAndSettle();
    expect(repo.passwordUpdates, ['vecchiapass', 'vecchiapass', 'vecchiapass']);
    expect(repo.verifies, hasLength(1));
    expect(find.byType(LoginPage), findsOneWidget);
  });

  testWidgets('doppio tocco: una sola richiesta del codice, pulsante disattivato in volo',
      (tester) async {
    final gate = Completer<void>();
    final repo = FakeAuthRepository()..resetGate = gate;
    await pumpLogin(tester, repo);
    await openRecovery(tester);
    await tester.enterText(field('Email'), 'a@b.it');
    await tester.tap(find.text('Invia il codice'));
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(repo.resetRequests, hasLength(1));
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    gate.complete();
    await tester.pump();
  });

  testWidgets('password nascosta con pulsante Mostra/Nascondi', (tester) async {
    await pumpLogin(tester, FakeAuthRepository());
    await openRecovery(tester);
    await sendCode(tester);
    await confirmCode(tester, '123456');
    TextField pw() => tester.widget<TextField>(
        find.descendant(of: field('Nuova password'), matching: find.byType(TextField)));
    expect(pw().obscureText, isTrue);
    await tester.tap(find.byTooltip('Mostra password').first);
    await tester.pump();
    expect(pw().obscureText, isFalse);
  });

  testWidgets('il login con accesso in corso non apre il recupero', (tester) async {
    final gate = Completer<void>();
    final repo = FakeAuthRepository()..signInGate = gate;
    await pumpLogin(tester, repo);
    await tester.enterText(field('Email'), 'a@b.it');
    await tester.enterText(field('Password'), 'pw');
    await tester.tap(find.text('Accedi'));
    await tester.pump();
    await tester.tap(find.text('Password dimenticata?'), warnIfMissed: false);
    await tester.pump();
    expect(find.text('Invia il codice'), findsNothing);
    gate.complete();
    await tester.pump();
  });
}
