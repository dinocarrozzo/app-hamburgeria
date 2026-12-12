import 'dart:async';

import 'package:admin/auth/auth_gate.dart';
import 'package:admin/auth/login_page.dart';
import 'package:admin/auth/role_provider.dart';
import 'package:admin/push/push_registrar.dart';
import 'package:admin/shell/admin_shell.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';

Future<void> pumpGate(WidgetTester tester, FakeAuthRepository repo) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [
      authRepositoryProvider.overrideWithValue(repo),
      pushBackendProvider.overrideWithValue(FakePushBackend()),
    ],
    child: const MaterialApp(home: AuthGate()),
  ));
  await tester.pump();
  await tester.pump();
}

FakeAuthRepository repoFor(String? userId) => FakeAuthRepository(
      userId: userId,
      profiles: {
        'u-staff': staffProfile,
        'u-admin': adminProfile,
        'u-cust': customerProfile,
        'u-rider': riderProfile,
        'u-nolocation': const Profile(id: 'u-nolocation', role: AppRole.staff),
      },
    );

Finder get shell => find.byType(AdminShell);

void main() {
  testWidgets('senza sessione mostra il login', (tester) async {
    await pumpGate(tester, repoFor(null));
    expect(find.byType(LoginPage), findsOneWidget);
    expect(shell, findsNothing);
  });

  testWidgets('customer: non autorizzato, nessuna shell, "Esci" torna al login', (tester) async {
    final repo = repoFor('u-cust');
    await pumpGate(tester, repo);
    expect(find.text('Accesso non autorizzato'), findsOneWidget);
    expect(shell, findsNothing);
    await tester.tap(find.text('Esci'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(LoginPage), findsOneWidget);
    expect(find.text('Accesso non autorizzato'), findsNothing);
  });

  testWidgets('rider: "Accesso non autorizzato" (non errore), nessuna shell, niente "Riprova"', (tester) async {
    final repo = repoFor('u-rider');
    await pumpGate(tester, repo);
    expect(find.text('Accesso non autorizzato'), findsOneWidget);
    expect(find.text('Riprova'), findsNothing);
    expect(shell, findsNothing);
    await tester.tap(find.text('Esci'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(LoginPage), findsOneWidget);
  });

  testWidgets('staff: shell con esattamente 4 destinazioni (Ordini, Menu, Rider, Mappa)', (tester) async {
    await pumpGate(tester, repoFor('u-staff'));
    expect(shell, findsOneWidget);
    final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(rail.destinations, hasLength(4));
    expect(find.text('Promozioni'), findsNothing);
    expect(find.text('Rider'), findsOneWidget);
    expect(find.text('Mappa'), findsOneWidget);
    expect(find.text('Ordini'), findsWidgets);
    expect(find.text('Menu'), findsOneWidget);
    expect(find.text('Fedeltà'), findsNothing);
    expect(find.text('Novità'), findsNothing);
  });

  testWidgets('admin: shell con 7 destinazioni', (tester) async {
    await pumpGate(tester, repoFor('u-admin'));
    final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(rail.destinations, hasLength(7));
    expect(find.text('Promozioni'), findsOneWidget);
    expect(find.text('Fedeltà'), findsOneWidget);
    expect(find.text('Novità'), findsOneWidget);
  });

  testWidgets('staff senza sede: pagina di errore, nessuna shell, nessuna eccezione', (tester) async {
    await pumpGate(tester, repoFor('u-nolocation'));
    expect(shell, findsNothing);
    expect(find.text('Riprova'), findsOneWidget);
    expect(find.text('Esci'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ruolo sconosciuto: errore, nessuna shell', (tester) async {
    final repo = repoFor('u-x')..loadError = const FormatException('Ruolo sconosciuto: boss');
    await pumpGate(tester, repo);
    expect(shell, findsNothing);
    expect(find.text('Riprova'), findsOneWidget);
    expect(find.text('Esci'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('errore di caricamento stabile (niente retry) e "Riprova" riesce', (tester) async {
    final repo = repoFor('u-staff')..loadError = StateError('rete');
    await pumpGate(tester, repo);
    expect(find.text('Riprova'), findsOneWidget);
    // Nessun retry automatico: dopo molto tempo una sola chiamata.
    await tester.pump(const Duration(seconds: 30));
    expect(repo.loadCount, 1);
    expect(shell, findsNothing);

    repo.loadError = null;
    await tester.tap(find.text('Riprova'));
    await tester.pump();
    await tester.pump();
    expect(repo.loadCount, 2);
    expect(shell, findsOneWidget);
  });

  testWidgets('uscita a metà sessione: torna al login', (tester) async {
    final repo = repoFor('u-admin');
    await pumpGate(tester, repo);
    expect(shell, findsOneWidget);
    repo.emitRaw(null);
    await tester.pump();
    await tester.pump();
    expect(shell, findsNothing);
    expect(find.byType(LoginPage), findsOneWidget);
  });

  testWidgets('cambio account: il profilo precedente non compare mai', (tester) async {
    final repo = repoFor('u-admin');
    await pumpGate(tester, repo);
    expect(shell, findsOneWidget);

    final gate = Completer<void>();
    repo.loadGate = gate;
    repo.emitRaw('u-cust');
    await tester.pump();
    await tester.pump();
    // Profilo del nuovo utente in caricamento: né shell né pagina del cliente.
    expect(shell, findsNothing);
    expect(find.text('Accesso non autorizzato'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    gate.complete();
    await tester.pump();
    await tester.pump();
    expect(repo.loadedIds.last, 'u-cust');
    expect(find.text('Accesso non autorizzato'), findsOneWidget);
    expect(shell, findsNothing);
  });

  testWidgets('un customer non vede mai la shell durante il caricamento', (tester) async {
    final repo = repoFor(null);
    await pumpGate(tester, repo);
    final gate = Completer<void>();
    repo.loadGate = gate;
    final seen = <bool>[];
    repo.emitRaw('u-cust');
    for (var i = 0; i < 3; i++) {
      await tester.pump();
      seen.add(shell.evaluate().isNotEmpty);
    }
    gate.complete();
    for (var i = 0; i < 3; i++) {
      await tester.pump();
      seen.add(shell.evaluate().isNotEmpty);
    }
    expect(seen, everyElement(isFalse));
    expect(find.text('Accesso non autorizzato'), findsOneWidget);
  });

  testWidgets('eventi auth ripetuti con lo stesso id non ricaricano il profilo né rimontano la shell',
      (tester) async {
    final repo = repoFor('u-staff');
    await pumpGate(tester, repo);
    expect(repo.loadCount, 1);
    final stateBefore = tester.state(shell);
    for (var i = 0; i < 3; i++) {
      repo.emitRaw('u-staff'); // rinnovo del token
      await tester.pump();
    }
    await tester.pump();
    expect(repo.loadCount, 1);
    expect(tester.state(shell), same(stateBefore));
  });
}
