import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rider/auth/account_gate.dart';
import 'package:rider/auth/not_a_rider_page.dart';
import 'package:rider/auth/rider_access.dart';

import '../support/fakes.dart';
import '../support/harness.dart';

void main() {
  group('controllo del ruolo', () {
    testWidgets('rider: entra su «Turno» e il token push si registra con app=rider', (t) async {
      final app = await pumpRiderApp(t, userId: 'r-1');
      expect(app.location, '/shift');
      expect(find.text('Turno'), findsWidgets);
      expect(app.push.registered.single, (token: 'tok-1', platform: 'android', app: 'rider'));
      expect(app.push.rows['tok-1'], 'r-1');
    });

    for (final (userId, role) in [('c-1', 'cliente'), ('s-1', 'staff'), ('a-1', 'admin')]) {
      testWidgets('account $role: «Questo account non è abilitato come rider», NESSUN token push', (t) async {
        final app = await pumpRiderApp(t, userId: userId);
        expect(app.location, notRiderPath);
        expect(find.byType(NotARiderPage), findsOneWidget);
        expect(find.text('Questo account non è abilitato come rider.'), findsOneWidget);
        expect(find.text('Chiedi al locale.'), findsOneWidget);
        expect(app.push.log.entries.where((e) => e.startsWith('register:')), isEmpty);
        expect(app.push.rows, isEmpty);
        // nessuna navigazione verso le schermate dei rider
        await app.go('/deliveries');
        expect(app.location, notRiderPath);
        await app.go('/shift');
        expect(app.location, notRiderPath);
        // solo «Esci»
        expect(find.byType(NavigationBar), findsNothing);
        expect(find.byKey(const Key('not-rider-signout')), findsOneWidget);
      });
    }

    testWidgets('accesso con un account cliente: «non abilitato» e nessun token', (t) async {
      final app = await pumpRiderApp(t);
      app.auth.signedInUserId = 'c-1';
      await app.go('/login');
      await t.enterText(find.byKey(const Key('login-email')), 'cliente@posta.it');
      await t.enterText(find.byKey(const Key('login-password')), 'segreta123');
      await t.tap(find.byKey(const Key('login-submit')));
      await t.pumpAndSettle();
      expect(find.byType(NotARiderPage), findsOneWidget);
      expect(app.push.log.entries.where((e) => e.startsWith('register:')), isEmpty);
    });

    testWidgets('«Esci» da un account non rider: uscita, nessun token mai registrato', (t) async {
      final app = await pumpRiderApp(t, userId: 'c-1');
      await t.tap(find.byKey(const Key('not-rider-signout')));
      await t.pumpAndSettle();
      expect(app.auth.userId, isNull);
      expect(app.location, startsWith('/login'));
      expect(app.push.log.entries.where((e) => e.startsWith('register:')), isEmpty);
    });

    testWidgets('profilo in lettura: nessun token fino alla conferma del ruolo', (t) async {
      final profiles = FakeRiderProfileRepository({'r-1': rider1})..gate = Completer<void>();
      final app = await pumpRiderApp(t, userId: 'r-1', profiles: profiles, settle: false);
      await t.pump(const Duration(milliseconds: 50));
      await t.pump(const Duration(milliseconds: 50));
      expect(app.push.log.entries, isEmpty);
      expect(app.location, '/splash');
      profiles.gate!.complete();
      await t.pumpAndSettle();
      expect(app.location, '/shift');
      expect(app.push.registered, hasLength(1));
    });

    testWidgets('profilo non leggibile: «Riprova» ricarica; nessun token prima', (t) async {
      final profiles = FakeRiderProfileRepository({'r-1': rider1})..error = StateError('rete');
      final app = await pumpRiderApp(t, userId: 'r-1', profiles: profiles);
      expect(app.location, accessErrorPath);
      expect(find.text('Non riesco a leggere il tuo profilo. Controlla la connessione e riprova.'), findsOneWidget);
      expect(app.push.log.entries, isEmpty);
      profiles.error = null;
      await t.tap(find.byKey(const Key('access-retry')));
      await t.pumpAndSettle();
      expect(app.location, '/shift');
      expect(app.push.registered.single.app, 'rider');
    });

    testWidgets('profilo di un utente senza riga o ruolo vuoto: non è un rider', (t) async {
      final profiles = FakeRiderProfileRepository({
        'x-1': const RiderProfile(id: 'x-1', role: ''),
      });
      final app = await pumpRiderApp(t, userId: 'x-1', profiles: profiles);
      expect(app.location, notRiderPath);
      expect(app.push.log.entries, isEmpty);
    });
  });

  group('RiderProfile.fromRow', () {
    test('ruolo mancante: ripiego restrittivo', () {
      final p = RiderProfile.fromRow({'id': 'u', 'role': null});
      expect(p.isRider, isFalse);
      expect(RiderProfile.fromRow({'id': 'u', 'role': 'rider', 'location_id': 'l'}).isRider, isTrue);
      for (final r in ['customer', 'staff', 'admin', 'Rider', 'rider ']) {
        expect(RiderProfile.fromRow({'id': 'u', 'role': r}).isRider, isFalse, reason: r);
      }
    });
  });
}
