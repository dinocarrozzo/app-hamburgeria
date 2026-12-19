import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rider/auth/account_gate.dart';

import '../support/harness.dart';

void main() {
  testWidgets('senza accesso si apre la pagina di accesso (nessuna registrazione)', (t) async {
    final app = await pumpRiderApp(t);
    expect(app.location, startsWith('/login'));
    expect(find.byKey(const Key('login-submit')), findsOneWidget);
    expect(find.textContaining('Crea account'), findsNothing);
    expect(find.textContaining('Registrati'), findsNothing);
  });

  testWidgets('rider: dopo l\'accesso la home è «Turno» con tre voci di navigazione', (t) async {
    final app = await pumpRiderApp(t, userId: 'r-1');
    expect(app.location, homePath);
    expect(find.text('Turno'), findsWidgets);
    expect(find.text('Consegne'), findsOneWidget);
    expect(find.text('Profilo'), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets('la barra porta a Consegne, Turno e Profilo', (t) async {
    final app = await pumpRiderApp(t, userId: 'r-1');
    await t.tap(find.text('Consegne'));
    await t.pumpAndSettle();
    expect(app.location, '/deliveries');
    await t.tap(find.text('Profilo'));
    await t.pumpAndSettle();
    expect(app.location, '/profile');
    expect(find.byKey(const Key('profile-card')), findsOneWidget);
    await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Turno')));
    await t.pumpAndSettle();
    expect(app.location, '/shift');
  });

  testWidgets('/ porta alla home; percorsi sconosciuti mostrano «Pagina non trovata»', (t) async {
    final app = await pumpRiderApp(t, userId: 'r-1');
    await app.go('/');
    expect(app.location, homePath);
    await app.go('/signup');
    expect(find.text('Pagina non trovata'), findsOneWidget);
  });

  testWidgets('account non rider: messaggio e uscita, nessuna shell', (t) async {
    final app = await pumpRiderApp(t, userId: 'c-1');
    expect(app.location, notRiderPath);
    expect(find.text('Questo account non è abilitato come rider.'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await app.go('/shift');
    expect(app.location, notRiderPath);
    expect(app.push.registered, isEmpty);
  });

  testWidgets('uscita: torna all\'accesso', (t) async {
    final app = await pumpRiderApp(t, userId: 'r-1');
    await app.go('/profile');
    await t.tap(find.byKey(const Key('profile-signout')));
    await t.pumpAndSettle();
    expect(app.location, startsWith('/login'));
  });
}
