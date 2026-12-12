import 'dart:async';
import 'dart:convert';

import 'package:admin/core/live_feed.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../support/fakes.dart';
import 'riders_fakes.dart';

PostgrestException pgErr(String m) => PostgrestException(message: m, code: 'P0001');

Finder inKey(String k, Finder f) => find.descendant(of: key(k), matching: f);

Future<void> tapAndSettle(WidgetTester tester, Finder f) async {
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void main() {
  group('accesso', () {
    for (final p in [customerProfile, riderProfile]) {
      testWidgets('profilo ${p.role.name}: "Non autorizzato" e nessuna lettura', (tester) async {
        final repo = await pumpRiders(tester, profile: p, repo: FakeRidersRepository(shifts: [shift('s1')]));
        expect(find.text('Non autorizzato'), findsOneWidget);
        expect(repo.overviewCalls, 0);
      });
    }

    testWidgets('staff e admin vedono la sezione', (tester) async {
      for (final p in [staffProfile, adminProfile]) {
        final repo = await pumpRiders(tester, profile: p, repo: FakeRidersRepository(shifts: [shift('s1')]));
        expect(find.text('Rider e report'), findsOneWidget);
        expect(repo.overviewCalls, 1);
      }
    });
  });

  group('turni', () {
    testWidgets('aperti e chiusi, con nome del rider o codice breve (nome non disponibile), sede e orari', (tester) async {
      final repo = FakeRidersRepository(
        shifts: [
          shift('s1', rider: 'r1abcdefgh'),
          shift('s2', rider: 'r2zzzzzzzz', start: DateTime(2026, 12, 9, 18), end: DateTime(2026, 12, 9, 23, 30)),
        ],
        names: {'r1abcdefgh': 'Luca'},
      );
      await pumpRiders(tester, profile: adminProfile, repo: repo);
      expect(inKey('shift-s1', find.text('Luca')), findsOneWidget);
      expect(inKey('shift-s1', find.textContaining('Lequile')), findsOneWidget);
      expect(inKey('shift-s1', find.textContaining('In turno dalle 17:00')), findsOneWidget);
      expect(inKey('shift-s2', find.text('Rider r2zzzz')), findsOneWidget);
      expect(inKey('shift-s2', find.textContaining('09/12 18:00 – 09/12 23:30')), findsOneWidget);
      expect(key('close-shift-s2'), findsNothing, reason: 'un turno chiuso non si chiude');
      expect(tester.getTopLeft(key('shift-s1')).dy, lessThan(tester.getTopLeft(key('shift-s2')).dy));
    });

    testWidgets('staff: vede i nomi dei rider della sua sede (da location_riders)', (tester) async {
      final repo = FakeRidersRepository(
        shifts: [shift('s1', rider: 'r1abcdefgh')],
        names: {'r1abcdefgh': 'Luca'},
      );
      await pumpRiders(tester, profile: staffProfile, repo: repo);
      expect(inKey('shift-s1', find.text('Luca')), findsOneWidget);
      expect(find.text('Rider r1abcd'), findsNothing);
    });

    testWidgets('nessun turno: messaggi', (tester) async {
      await pumpRiders(tester);
      expect(find.text('Nessun turno aperto'), findsOneWidget);
      expect(find.text('Nessun turno negli ultimi 7 giorni'), findsOneWidget);
    });

    testWidgets('errore di caricamento con Riprova', (tester) async {
      final repo = FakeRidersRepository(shifts: [shift('s1')])..loadError = StateError('x');
      await pumpRiders(tester, repo: repo);
      expect(find.text('Impossibile caricare i turni'), findsOneWidget);
      repo.loadError = null;
      await tapAndSettle(tester, find.text('Riprova'));
      expect(key('shift-s1'), findsOneWidget);
    });

    testWidgets('admin: filtro per sede', (tester) async {
      final repo = FakeRidersRepository(shifts: [shift('s1'), shift('s3', rider: 'r3', location: 'loc-2')]);
      await pumpRiders(tester, profile: adminProfile, repo: repo);
      expect(key('shift-s3'), findsOneWidget);
      await tapAndSettle(tester, key('riders-location'));
      await tapAndSettle(tester, find.text('Lequile').last);
      expect(key('shift-s1'), findsOneWidget);
      expect(key('shift-s3'), findsNothing);
    });

    testWidgets('staff: nessun filtro sede', (tester) async {
      await pumpRiders(tester, repo: FakeRidersRepository(shifts: [shift('s1')]));
      expect(key('riders-location'), findsNothing);
    });

    testWidgets('si ricarica a un segnale Realtime (dopo la pausa minima)', (tester) async {
      final repo = FakeRidersRepository();
      await pumpRiders(tester, repo: repo);
      repo.shifts = [shift('s9')];
      repo.changesController.add(FeedSignal.full);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(key('shift-s9'), findsOneWidget);
    });

    testWidgets('il canale non segue le posizioni dei rider (la pagina non le mostra)', (tester) async {
      final repo = FakeRidersRepository();
      await pumpRiders(tester, repo: repo);
      expect(repo.channels, [false]);
      final before = repo.overviewCalls;
      repo.changesController.add(FeedSignal.partial);
      await tester.pump(const Duration(seconds: 3));
      expect(repo.overviewCalls, before);
      expect(repo.positionsCalls, 0);
    });

    testWidgets('raggruppa: 10 segnali in un secondo -> due caricamenti (il primo subito, gli altri insieme)', (tester) async {
      final repo = FakeRidersRepository();
      await pumpRiders(tester, repo: repo);
      await tester.pump(const Duration(seconds: 3));
      final before = repo.overviewCalls;
      for (var i = 0; i < 10; i++) {
        repo.changesController.add(FeedSignal.full);
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(seconds: 5));
      expect(repo.overviewCalls, before + 2);
    });

    testWidgets('sezione nascosta (IndexedStack della shell): niente caricamenti; tornando visibile ricarica',
        (tester) async {
      final visible = ValueNotifier(true);
      final repo = FakeRidersRepository();
      await pumpRiders(tester, repo: repo, visible: visible);
      visible.value = false;
      await tester.pump();
      final before = repo.overviewCalls;
      expect(repo.changesController.hasListener, isFalse, reason: 'canale Realtime chiuso');
      await tester.pump(const Duration(minutes: 2));
      expect(repo.overviewCalls, before, reason: 'né polling né Realtime a sezione nascosta');
      repo.shifts = [shift('s7')];
      visible.value = true;
      await tester.pumpAndSettle();
      expect(repo.overviewCalls, before + 1);
      expect(key('shift-s7'), findsOneWidget);
    });
  });

  group('chiudi turno', () {
    testWidgets('con conferma: chiude il turno visto (close_rider_shift con il suo id) e ricarica', (tester) async {
      final repo = FakeRidersRepository(shifts: [shift('s1')]);
      await pumpRiders(tester, repo: repo);
      final before = repo.overviewCalls;
      await tapAndSettle(tester, key('close-shift-s1'));
      expect(find.text('Chiudere il turno di Rider r1?'), findsOneWidget);
      await tapAndSettle(tester, find.text('Chiudi turno').last);
      expect(repo.calls, ['close:s1']);
      expect(repo.overviewCalls, greaterThan(before));
    });

    testWidgets('annullando la conferma non succede nulla', (tester) async {
      final repo = FakeRidersRepository(shifts: [shift('s1')]);
      await pumpRiders(tester, repo: repo);
      await tapAndSettle(tester, key('close-shift-s1'));
      await tapAndSettle(tester, find.text('Annulla'));
      expect(repo.calls, isEmpty);
    });

    testWidgets('consegna in corso: messaggio comprensibile, mai il codice', (tester) async {
      final repo = FakeRidersRepository(shifts: [shift('s1')])..actionError = pgErr('delivery_in_progress');
      await pumpRiders(tester, repo: repo);
      await tapAndSettle(tester, key('close-shift-s1'));
      await tapAndSettle(tester, find.text('Chiudi turno').last);
      expect(find.text('Il rider ha una consegna in corso: rilasciala prima di chiudere il turno'), findsOneWidget);
      expect(find.textContaining('delivery_in_progress'), findsNothing);
    });

    testWidgets('turno di un rider eliminato: nessun pulsante di chiusura', (tester) async {
      await pumpRiders(tester, repo: FakeRidersRepository(shifts: [shift('s1', rider: null)]));
      expect(find.text('Rider eliminato'), findsOneWidget);
      expect(key('close-shift-s1'), findsNothing);
    });
  });

  group('consegne in corso e rilascio', () {
    testWidgets('sotto il turno del rider: cliente, indirizzo, importo, ora della presa', (tester) async {
      final repo = FakeRidersRepository(shifts: [shift('s1')], deliveries: [delivery('o1')]);
      await pumpRiders(tester, repo: repo);
      expect(inKey('shift-s1', find.textContaining('Mario Rossi')), findsOneWidget);
      expect(inKey('shift-s1', find.textContaining('Via Roma 1, Lequile')), findsOneWidget);
      expect(inKey('shift-s1', find.textContaining('presa alle 19:30')), findsOneWidget);
      expect(inKey('shift-s1', find.textContaining('€12,50')), findsOneWidget);
    });

    testWidgets('Rilascia consegna: conferma, RPC e ricarica', (tester) async {
      final repo = FakeRidersRepository(shifts: [shift('s1')], deliveries: [delivery('o1')]);
      await pumpRiders(tester, repo: repo);
      await tapAndSettle(tester, key('release-o1'));
      expect(find.text('Rilasciare la consegna di Mario Rossi?'), findsOneWidget);
      await tapAndSettle(tester, find.text('Rilascia').last);
      expect(repo.calls, ['release:o1']);
      expect(key('release-o1'), findsNothing);
    });

    testWidgets('errore del rilascio: messaggio italiano', (tester) async {
      final repo = FakeRidersRepository(shifts: [shift('s1')], deliveries: [delivery('o1')])
        ..actionError = pgErr('invalid_transition');
      await pumpRiders(tester, repo: repo);
      await tapAndSettle(tester, key('release-o1'));
      await tapAndSettle(tester, find.text('Rilascia').last);
      expect(find.text('La consegna non è più in corso: aggiorna l\'elenco'), findsOneWidget);
    });

    testWidgets('consegne senza rider o senza turno aperto: sezione a parte, rilasciabili', (tester) async {
      final repo = FakeRidersRepository(
        shifts: [shift('s1')],
        deliveries: [delivery('o1'), delivery('o2', rider: null, shiftId: null, name: 'Anna'), delivery('o3', shiftId: 'chiuso', name: 'Pia')],
      );
      await pumpRiders(tester, repo: repo);
      expect(inKey('orphan-deliveries', find.textContaining('Anna')), findsOneWidget);
      expect(inKey('orphan-deliveries', find.textContaining('Senza rider')), findsOneWidget);
      expect(inKey('orphan-deliveries', find.textContaining('Pia')), findsOneWidget);
      expect(inKey('orphan-deliveries', find.textContaining('Mario Rossi')), findsNothing);
      expect(inKey('orphan-deliveries', key('release-o2')), findsOneWidget);
    });

    testWidgets('pulsanti disabilitati mentre un\'azione è in corso', (tester) async {
      final repo = FakeRidersRepository(shifts: [shift('s1')], deliveries: [delivery('o1')]);
      await pumpRiders(tester, repo: repo);
      repo.actionGate = Completer();
      await tapAndSettle(tester, key('release-o1'));
      await tester.tap(find.text('Rilascia').last);
      await tester.pump();
      expect(tester.widget<OutlinedButton>(key('close-shift-s1')).onPressed, isNull);
      repo.actionGate!.complete();
      await tester.pumpAndSettle();
      expect(tester.widget<OutlinedButton>(key('close-shift-s1')).onPressed, isNotNull);
    });
  });

  group('report di turno', () {
    testWidgets('riepilogo e righe; parziale se il turno è aperto', (tester) async {
      final repo = FakeRidersRepository(shifts: [shift('s1')])..shiftReport = sampleReport(partial: true);
      await pumpRiders(tester, repo: repo);
      await tapAndSettle(tester, key('report-s1'));
      expect(repo.calls, ['report:s1']);
      expect(find.text('Turno ancora aperto: report parziale'), findsOneWidget);
      expect(find.text('Contanti: €12,50'), findsOneWidget);
      expect(find.text('POS: €9,00'), findsOneWidget);
      expect(find.text('Non indicato: €3,00'), findsOneWidget);
      expect(find.text('Consegne: 2'), findsOneWidget);
      expect(find.text('Durata media: 25 min'), findsOneWidget);
      expect(find.text('Annullate: 1'), findsOneWidget);
      expect(find.text('In corso: 0'), findsOneWidget);
      expect(find.text('Mario Rossi'), findsOneWidget);
      expect(find.textContaining('18:00 → 18:25'), findsOneWidget);
      expect(find.text('Annullata'), findsOneWidget);
    });

    testWidgets('esporta CSV: file con nome sicuro, BOM, celle neutralizzate; avviso di salvataggio', (tester) async {
      final saver = FakeFileSaver();
      final repo = FakeRidersRepository(shifts: [shift('s1')], names: {'r1': 'Luca'});
      await pumpRiders(tester, repo: repo, saver: saver, profile: adminProfile);
      await tapAndSettle(tester, key('report-s1'));
      await tapAndSettle(tester, key('export-csv'));
      final f = saver.saved.single;
      expect(f.fileName, 'report-turno-2026-12-10-1700.csv');
      expect(f.mimeType, 'text/csv');
      expect(f.bytes.take(3), [0xEF, 0xBB, 0xBF]);
      final text = utf8.decode(f.bytes.sublist(3));
      expect(text, contains("'=SOMMA(A1)"));
      expect(text, contains('Rider;Luca'));
      // avviso DENTRO la finestra (una SnackBar resterebbe dietro la barriera del dialogo)
      expect(find.descendant(of: find.byType(AlertDialog), matching: key('export-status')), findsOneWidget);
      expect(find.text('Report salvato'), findsOneWidget);
    });

    testWidgets('esportazione annullata: nessun avviso; errore: messaggio', (tester) async {
      final saver = FakeFileSaver()..result = false;
      await pumpRiders(tester, repo: FakeRidersRepository(shifts: [shift('s1')]), saver: saver);
      await tapAndSettle(tester, key('report-s1'));
      await tapAndSettle(tester, key('export-csv'));
      expect(find.text('Report salvato'), findsNothing);
      expect(key('export-status'), findsNothing);
      saver.error = StateError('disco');
      await tapAndSettle(tester, key('export-csv'));
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.text('Impossibile salvare il file')),
          findsOneWidget);
    });

    testWidgets('errore del report: messaggio, nessun dato', (tester) async {
      final repo = FakeRidersRepository(shifts: [shift('s1')])..reportError = pgErr('forbidden');
      await pumpRiders(tester, repo: repo);
      await tapAndSettle(tester, key('report-s1'));
      expect(find.text('Operazione non consentita'), findsOneWidget);
      expect(key('export-csv'), findsNothing);
    });
  });
}
