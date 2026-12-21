import 'dart:async';

import 'package:admin/auth/role_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'zone_fakes.dart';

bool saveEnabled(WidgetTester tester) =>
    tester.widget<FilledButton>(key('save-zone')).onPressed != null;

void main() {
  group('accesso', () {
    for (final role in [AppRole.staff, AppRole.customer, AppRole.rider]) {
      testWidgets('ruolo ${role.name}: «Non autorizzato», nessuna lettura', (tester) async {
        final repo = await pumpZones(tester,
            profile: Profile(id: 'u', role: role, locationId: 'loc-1'),
            repo: FakeZoneRepository(zones: [zone('a')]));
        expect(find.text('Non autorizzato'), findsOneWidget);
        expect(key('add-zone'), findsNothing);
        expect(repo.listedFor, isEmpty);
      });
    }
  });

  group('elenco', () {
    testWidgets('mostra le zone della prima sede, anche non attive, per ordine', (tester) async {
      final repo = FakeZoneRepository(zones: [
        zone('b', name: 'Seconda', sort: 2, fee: 350, min: 1500),
        zone('a', name: 'Prima', sort: 1, active: false),
        zone('x', loc: 'loc-2', name: 'Di Lecce'),
      ]);
      await pumpZones(tester, repo: repo);
      expect(repo.listedFor, ['loc-1']);
      expect(find.text('Di Lecce'), findsNothing);
      expect(tester.getTopLeft(find.text('Prima')).dy < tester.getTopLeft(find.text('Seconda')).dy, isTrue);
      expect(find.textContaining('3,50 €'), findsOneWidget);
      expect(find.textContaining('15,00 €'), findsOneWidget);
      expect(find.text('Non attiva'), findsOneWidget);
    });

    testWidgets('la zona «fuori zona» ha la sua etichetta', (tester) async {
      await pumpZones(tester, repo: FakeZoneRepository(zones: [zone('f', fallback: true)]));
      expect(find.text('Fuori zona'), findsOneWidget);
    });

    testWidgets('cambiando sede si rilegge', (tester) async {
      final repo = FakeZoneRepository(zones: [zone('a', name: 'Aaa'), zone('x', loc: 'loc-2', name: 'Di Lecce')]);
      await pumpZones(tester, repo: repo);
      await tester.tap(key('zone-location'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lecce').last);
      await tester.pumpAndSettle();
      expect(repo.listedFor, ['loc-1', 'loc-2']);
      expect(find.text('Di Lecce'), findsOneWidget);
      expect(find.text('Aaa'), findsNothing);
    });

    testWidgets('vuoto: messaggio', (tester) async {
      await pumpZones(tester);
      expect(find.text('Nessuna zona per questa sede'), findsOneWidget);
    });

    testWidgets('errore di lettura: messaggio e «Riprova»', (tester) async {
      final repo = FakeZoneRepository(zones: [zone('a')])..loadError = StateError('x');
      await pumpZones(tester, repo: repo);
      expect(find.text('Impossibile caricare le zone'), findsOneWidget);
      repo.loadError = null;
      await tester.tap(find.text('Riprova'));
      await tester.pumpAndSettle();
      expect(find.text('Zona a'), findsOneWidget);
    });
  });

  group('aggiunta', () {
    testWidgets('salva con importi in centesimi e sede scelta', (tester) async {
      final repo = await pumpZones(tester);
      await tester.tap(key('add-zone'));
      await tester.pumpAndSettle();
      expect(saveEnabled(tester), isFalse);
      await enterKey(tester, 'zone-name', ' Cavallino ');
      await enterKey(tester, 'zone-fee', '3,5');
      await enterKey(tester, 'zone-min', '12');
      await enterKey(tester, 'zone-order', '4');
      await tester.tap(key('save-zone'));
      await tester.pumpAndSettle();
      final z = repo.saved.single;
      expect((z.id, z.locationId, z.name, z.feeCents, z.minOrderCents, z.sortOrder, z.active, z.isFallback),
          (null, 'loc-1', 'Cavallino', 350, 1200, 4, true, false));
      expect(find.text('Cavallino'), findsOneWidget);
    });

    testWidgets('valori non validi: Salva disattivato', (tester) async {
      await pumpZones(tester);
      await tester.tap(key('add-zone'));
      await tester.pumpAndSettle();
      await enterKey(tester, 'zone-name', 'Ok');
      await enterKey(tester, 'zone-fee', '-2');
      expect(saveEnabled(tester), isFalse);
      await enterKey(tester, 'zone-fee', '2');
      await enterKey(tester, 'zone-min', 'abc');
      expect(saveEnabled(tester), isFalse);
      await enterKey(tester, 'zone-min', '0');
      expect(saveEnabled(tester), isTrue);
    });

    testWidgets('«Fuori zona» si offre solo se la sede non ne ha già una', (tester) async {
      await pumpZones(tester, repo: FakeZoneRepository(zones: [zone('f', fallback: true)]));
      await tester.tap(key('add-zone'));
      await tester.pumpAndSettle();
      expect(key('zone-fallback'), findsNothing);
    });

    testWidgets('«Fuori zona» scelto alla creazione', (tester) async {
      final repo = await pumpZones(tester);
      await tester.tap(key('add-zone'));
      await tester.pumpAndSettle();
      await enterKey(tester, 'zone-name', 'Resto');
      await enterKey(tester, 'zone-fee', '5');
      await enterKey(tester, 'zone-min', '20');
      await tester.tap(key('zone-fallback'));
      await tester.pump();
      await tester.tap(key('save-zone'));
      await tester.pumpAndSettle();
      expect(repo.saved.single.isFallback, isTrue);
    });

    testWidgets('nome già usato: messaggio italiano, elenco riletto', (tester) async {
      final repo = FakeZoneRepository()
        ..saveError = PostgrestException(message: 'duplicate key raw', code: '23505');
      await pumpZones(tester, repo: repo);
      await tester.tap(key('add-zone'));
      await tester.pumpAndSettle();
      await enterKey(tester, 'zone-name', 'Dup');
      await enterKey(tester, 'zone-fee', '1');
      await enterKey(tester, 'zone-min', '0');
      await tester.tap(key('save-zone'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Esiste già'), findsOneWidget);
      expect(find.textContaining('duplicate key raw'), findsNothing);
    });
  });

  group('modifica', () {
    testWidgets('precompila e salva i campi cambiati, conserva sede e fuori zona', (tester) async {
      final repo = await pumpZones(tester,
          repo: FakeZoneRepository(zones: [zone('a', name: 'Vecchia', fee: 250, min: 1000, sort: 3, fallback: true)]));
      await tester.tap(key('edit-zone-a'));
      await tester.pumpAndSettle();
      expect(find.text('Vecchia'), findsWidgets);
      expect(find.text('2,50'), findsOneWidget);
      expect(find.text('10,00'), findsOneWidget);
      expect(key('zone-fallback'), findsNothing);
      await enterKey(tester, 'zone-name', 'Nuova');
      await tester.tap(key('save-zone'));
      await tester.pumpAndSettle();
      final z = repo.saved.single;
      expect((z.id, z.name, z.feeCents, z.minOrderCents, z.sortOrder, z.isFallback, z.locationId),
          ('a', 'Nuova', 250, 1000, 3, true, 'loc-1'));
    });

    testWidgets('interruttore attiva/disattiva salva subito', (tester) async {
      final repo = await pumpZones(tester, repo: FakeZoneRepository(zones: [zone('a')]));
      await tester.tap(key('toggle-zone-a'));
      await tester.pumpAndSettle();
      expect(repo.saved.single.active, isFalse);
      expect(find.text('Non attiva'), findsOneWidget);
    });

    testWidgets('errore di salvataggio: avviso e stato riletto dal server', (tester) async {
      final repo = FakeZoneRepository(zones: [zone('a')])..saveError = StateError('x');
      await pumpZones(tester, repo: repo);
      await tester.tap(key('toggle-zone-a'));
      await tester.pumpAndSettle();
      expect(find.text('Operazione non riuscita. Riprova.'), findsOneWidget);
      expect(find.text('Non attiva'), findsNothing);
    });

    testWidgets('una scrittura alla volta', (tester) async {
      final repo = FakeZoneRepository(zones: [zone('a')])..saveGate = Completer<void>();
      await pumpZones(tester, repo: repo);
      await tester.tap(key('toggle-zone-a'));
      await tester.pump();
      await tester.tap(key('toggle-zone-a'), warnIfMissed: false);
      await tester.pump();
      expect(repo.saved, hasLength(1));
      repo.saveGate!.complete();
      await tester.pumpAndSettle();
    });
  });

  group('eliminazione', () {
    testWidgets('chiede conferma; «Annulla» non cancella', (tester) async {
      final repo = await pumpZones(tester, repo: FakeZoneRepository(zones: [zone('a', name: 'Alfa')]));
      await tester.tap(key('delete-zone-a'));
      await tester.pumpAndSettle();
      expect(find.text('Eliminare la zona "Alfa"?'), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
      expect(repo.calls, isEmpty);
      expect(find.text('Alfa'), findsOneWidget);
    });

    testWidgets('«Elimina» cancella e rilegge', (tester) async {
      final repo = await pumpZones(tester, repo: FakeZoneRepository(zones: [zone('a', name: 'Alfa')]));
      await tester.tap(key('delete-zone-a'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Elimina'));
      await tester.pumpAndSettle();
      expect(repo.calls, ['delete:a']);
      expect(find.text('Alfa'), findsNothing);
    });

    testWidgets('errore: avviso italiano', (tester) async {
      final repo = FakeZoneRepository(zones: [zone('a', name: 'Alfa')])
        ..deleteError = PostgrestException(message: 'raw', code: '42501');
      await pumpZones(tester, repo: repo);
      await tester.tap(key('delete-zone-a'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Elimina'));
      await tester.pumpAndSettle();
      expect(find.text('Operazione non consentita'), findsOneWidget);
      expect(find.text('Alfa'), findsOneWidget);
    });
  });
}
