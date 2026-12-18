import 'package:customer/auth/session.dart';
import 'package:customer/profile/profile_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import '../support/harness.dart';

void main() {
  testWidgets('profilo del registrato: nome ed email', (t) async {
    final app = await pumpCustomerApp(t, userId: 'u-1');
    await app.go('/profile');
    expect(find.text('Mario Rossi'), findsOneWidget);
    expect(find.textContaining('mario@posta.it'), findsOneWidget);
  });

  testWidgets('un rinnovo del token (stesso id) non ricarica il profilo', (t) async {
    final app = await pumpCustomerApp(t, userId: 'u-1');
    await app.go('/profile');
    expect(app.profiles.loadCount, 1);
    app.auth.emitRaw('u-1');
    app.auth.emitRaw('u-1');
    await t.pumpAndSettle();
    expect(app.profiles.loadCount, 1);
    expect(find.text('Mario Rossi'), findsOneWidget);
  });

  testWidgets('errore del profilo: messaggio generico e «Riprova»', (t) async {
    final profiles = FakeProfileRepository({'u-1': profile1})..error = StateError('PGRST116 raw');
    final app = await pumpCustomerApp(t, userId: 'u-1', profiles: profiles);
    await app.go('/profile');
    expect(find.text('Qualcosa non ha funzionato. Riprova tra poco.'), findsOneWidget);
    expect(find.textContaining('PGRST'), findsNothing);
    profiles.error = null;
    await t.tap(find.text('Riprova'));
    await t.pumpAndSettle();
    expect(find.text('Mario Rossi'), findsOneWidget);
  });

  testWidgets('ospite: invito ad accedere, ritorno al profilo', (t) async {
    final app = await pumpCustomerApp(t);
    await app.go('/profile');
    await t.tap(find.byKey(const Key('profile-login')));
    await t.pumpAndSettle();
    expect(app.location, '/login?next=%2Fprofile');
  });

  test('CustomerProfile: solo customer può eliminare (D10)', () {
    expect(CustomerProfile.fromRow({'id': 'a', 'role': 'customer'}).isCustomer, isTrue);
    expect(CustomerProfile.fromRow({'id': 'a', 'role': 'staff'}).isCustomer, isFalse);
    expect(CustomerProfile.fromRow({'id': 'a'}).isCustomer, isFalse,
        reason: 'ruolo mancante: trattato come non cliente (ripiego restrittivo)');
  });

  testWidgets('pendingEmail parte vuota', (t) async {
    final app = await pumpCustomerApp(t);
    expect(app.container.read(pendingEmailProvider), isNull);
  });
}
