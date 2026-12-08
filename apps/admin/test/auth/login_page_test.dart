import 'dart:async';

import 'package:admin/auth/login_page.dart';
import 'package:admin/auth/role_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';

Future<void> pumpLogin(WidgetTester tester, FakeAuthRepository repo) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [authRepositoryProvider.overrideWithValue(repo)],
    child: const MaterialApp(home: LoginPage()),
  ));
}

Finder field(String label) => find.widgetWithText(TextFormField, label);

void main() {
  testWidgets('validazione: campi vuoti', (tester) async {
    final repo = FakeAuthRepository();
    await pumpLogin(tester, repo);
    await tester.tap(find.text('Accedi'));
    await tester.pump();
    expect(find.text("Inserisci l'email"), findsOneWidget);
    expect(find.text('Inserisci la password'), findsOneWidget);
    expect(repo.signIns, isEmpty);
  });

  testWidgets('validazione: email senza @', (tester) async {
    final repo = FakeAuthRepository();
    await pumpLogin(tester, repo);
    await tester.enterText(field('Email'), 'nonvalida');
    await tester.enterText(field('Password'), 'x');
    await tester.tap(find.text('Accedi'));
    await tester.pump();
    expect(find.text('Email non valida'), findsOneWidget);
    expect(repo.signIns, isEmpty);
  });

  testWidgets('password oscurata e suggerimenti di autofill', (tester) async {
    await pumpLogin(tester, FakeAuthRepository());
    final pw = tester.widget<TextField>(find.descendant(
        of: field('Password'), matching: find.byType(TextField)));
    expect(pw.obscureText, isTrue);
    expect(pw.autofillHints, contains(AutofillHints.password));
    final em = tester.widget<TextField>(find.descendant(
        of: field('Email'), matching: find.byType(TextField)));
    expect(em.autofillHints, contains(AutofillHints.username));
  });

  testWidgets('successo: signIn con i valori esatti (email ripulita, password intatta)',
      (tester) async {
    final repo = FakeAuthRepository();
    await pumpLogin(tester, repo);
    await tester.enterText(field('Email'), '  a@b.it ');
    await tester.enterText(field('Password'), ' pw 1 ');
    await tester.tap(find.text('Accedi'));
    await tester.pump();
    expect(repo.signIns, hasLength(1));
    expect(repo.signIns.single.email, 'a@b.it');
    expect(repo.signIns.single.password, ' pw 1 ');
  });

  testWidgets('Invio nel campo password invia il modulo', (tester) async {
    final repo = FakeAuthRepository();
    await pumpLogin(tester, repo);
    await tester.enterText(field('Email'), 'a@b.it');
    await tester.enterText(field('Password'), 'pw');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(repo.signIns, hasLength(1));
  });

  testWidgets('errore: messaggio fisso, nessun testo del server, pulsante riabilitato',
      (tester) async {
    final repo = FakeAuthRepository()..signInError = Exception('SERVER SEGRETO 500 invalid_grant');
    await pumpLogin(tester, repo);
    await tester.enterText(field('Email'), 'a@b.it');
    await tester.enterText(field('Password'), 'pw');
    await tester.tap(find.text('Accedi'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Credenziali non valide'), findsOneWidget);
    expect(find.textContaining('SEGRETO'), findsNothing);
    expect(find.textContaining('invalid_grant'), findsNothing);
    final button = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(button.onPressed, isNotNull);
  });

  testWidgets('durante l\'accesso: pulsante disabilitato, progress, secondo invio bloccato',
      (tester) async {
    final gate = Completer<void>();
    final repo = FakeAuthRepository()..signInGate = gate;
    await pumpLogin(tester, repo);
    await tester.enterText(field('Email'), 'a@b.it');
    await tester.enterText(field('Password'), 'pw');
    await tester.tap(find.text('Accedi'));
    await tester.pump();
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    // Secondo invio (Invio da tastiera) mentre il primo è in corso.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(repo.signIns, hasLength(1));
    gate.complete();
    await tester.pump();
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);
  });
}
