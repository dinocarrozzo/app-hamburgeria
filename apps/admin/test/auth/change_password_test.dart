import 'dart:async';

import 'package:admin/auth/role_provider.dart';
import 'package:admin/push/push_registrar.dart';
import 'package:admin/shell/admin_shell.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/fakes.dart';

Future<FakeAuthRepository> pumpShell(WidgetTester tester, {Profile profile = adminProfile}) async {
  final repo = FakeAuthRepository();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      authRepositoryProvider.overrideWithValue(repo),
      pushBackendProvider.overrideWithValue(FakePushBackend()),
    ],
    child: MaterialApp(home: AdminShell(profile: profile)),
  ));
  await tester.pump();
  return repo;
}

Finder field(String label) => find.widgetWithText(TextFormField, label);

Future<void> open(WidgetTester tester) async {
  await tester.tap(find.text('Cambia password'));
  await tester.pumpAndSettle();
}

Future<void> save(WidgetTester tester, String a, String b) async {
  await tester.enterText(field('Nuova password'), a);
  await tester.enterText(field('Ripeti la nuova password'), b);
  await tester.tap(find.text('Salva la nuova password'));
  await tester.pump();
  await tester.pump();
}

void main() {
  for (final profile in [adminProfile, staffProfile]) {
    testWidgets('«Cambia password» nel pannello (${profile.role.name}) senza chiedere quella attuale',
        (tester) async {
      final repo = await pumpShell(tester, profile: profile);
      await open(tester);
      expect(field('Nuova password'), findsOneWidget);
      expect(field('Ripeti la nuova password'), findsOneWidget);
      expect(find.textContaining('attuale', findRichText: true), findsOneWidget); // solo il testo guida
      expect(field('Password attuale'), findsNothing);
      await save(tester, 'nuovapass1', 'nuovapass1');
      expect(repo.passwordUpdates, ['nuovapass1']);
      await tester.pumpAndSettle();
      expect(find.byType(AdminShell), findsOneWidget);
      expect(field('Nuova password'), findsNothing);
      expect(find.text('Password cambiata'), findsOneWidget);
    });
  }

  testWidgets('regole: almeno 8 caratteri e doppio inserimento uguale', (tester) async {
    final repo = await pumpShell(tester);
    await open(tester);
    await save(tester, 'corta', 'corta');
    expect(find.text('La password deve avere almeno 8 caratteri'), findsOneWidget);
    await save(tester, 'abcdefgh1', 'diversa123');
    expect(find.text('Le due password non coincidono'), findsOneWidget);
    expect(repo.passwordUpdates, isEmpty);
  });

  testWidgets('errori in italiano, mai il testo del server; si può ritentare', (tester) async {
    final repo = await pumpShell(tester);
    await open(tester);
    repo.updateError = const AuthException('SEGRETO', code: 'reauthentication_needed');
    await save(tester, 'nuovapass1', 'nuovapass1');
    expect(find.text('Per sicurezza esci e accedi di nuovo, poi riprova a cambiare la password'),
        findsOneWidget);
    expect(find.textContaining('SEGRETO'), findsNothing);

    repo.updateError = const AuthException('x', code: 'weak_password');
    await tester.tap(find.text('Salva la nuova password'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Password troppo debole: scegline una più lunga e meno comune'), findsOneWidget);

    repo.updateError = TimeoutException('t');
    await tester.tap(find.text('Salva la nuova password'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Impossibile collegarsi al server'), findsOneWidget);

    repo.updateError = null;
    await tester.tap(find.text('Salva la nuova password'));
    await tester.pumpAndSettle();
    expect(find.byType(AdminShell), findsOneWidget);
    expect(find.text('Password cambiata'), findsOneWidget);
  });

  testWidgets('doppio invio: una sola chiamata', (tester) async {
    final repo = await pumpShell(tester);
    await open(tester);
    final gate = Completer<void>();
    repo.updateGate = gate;
    await tester.enterText(field('Nuova password'), 'nuovapass1');
    await tester.enterText(field('Ripeti la nuova password'), 'nuovapass1');
    await tester.tap(find.text('Salva la nuova password'));
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(repo.passwordUpdates, hasLength(1));
    gate.complete();
    await tester.pumpAndSettle();
  });
}
