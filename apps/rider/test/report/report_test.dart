import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rider/core/text_sharer.dart';
import 'package:rider/report/report_models.dart';
import 'package:rider/report/report_page.dart';
import 'package:rider/report/report_repository.dart';
import 'package:rider/report/report_text.dart';
import 'package:rider/shift/shift_controller.dart';

import '../support/delivery_fakes.dart';
import '../support/harness.dart';
import '../support/report_fakes.dart';

Finder key(String k) => find.byKey(Key(k));

// 19:00 a Roma = 18:00 UTC; turno chiuso alle 22:10.
final _now = t0.add(const Duration(hours: 3, minutes: 30));

Future<TestApp> _openReport(
  WidgetTester t, {
  FakeReportRepository? reports,
  FakeTextSharer? sharer,
  String id = 'sh-1',
  double textScale = 1,
}) async {
  final app = await pumpRiderApp(
    t,
    userId: 'r-1',
    reports: reports,
    sharer: sharer,
    now: _now,
    textScale: textScale,
  );
  await app.go('/shift/report/$id');
  return app;
}

void main() {
  group('modelli (contratto di 0014)', () {
    test(
      'ReportRow: importi numeric, pagamento mancante = null (mai contanti)',
      () {
        final r = ReportRow.fromJson({
          'order_id': 'o-1',
          'status': 'completato',
          'customer_name': ' Mario Rossi ',
          'address': 'Via Roma 12',
          'claimed_at': '2026-12-19T18:10:00+00:00',
          'delivered_at': '2026-12-19T18:30:00+00:00',
          'duration_seconds': 1200,
          'total': '23.50',
          'paid_with': null,
        });
        expect(
          (r.customerName, r.totalCents, r.paidWith, r.status),
          ('Mario Rossi', 2350, null, ReportRowStatus.completed),
        );
        expect(rowOutcomeLabel(r), 'Pagamento non indicato');
        expect(rowOutcomeLabel(r), isNot('Contanti'));
      },
    );

    test('ReportSummary: totali e conteggio delle righe attese', () {
      final s = ReportSummary.fromJson({
        'shift_id': 'sh-1',
        'started_at': '2026-12-19T18:00:00+00:00',
        'ended_at': null,
        'partial': true,
        'deliveries': 3,
        'avg_duration_seconds': 900,
        'cash_total': 40.5,
        'pos_total': '10.00',
        'unspecified_total': 0,
        'cancelled': 1,
        'in_progress': 2,
      });
      expect(
        (s.cashCents, s.posCents, s.unspecifiedCents, s.listedCount, s.partial),
        (4050, 1000, 0, 6, true),
      );
    });

    test('il modello della riga non ha telefono, email né note (il server non li dà)', () {
      final src = File('lib/report/report_models.dart').readAsStringSync();
      for (final w in ['phone', 'email', 'note', 'notes']) {
        expect(
          RegExp("\\b$w\\b").hasMatch(
            src
                .split('\n')
                .where((l) => !l.trimLeft().startsWith('///'))
                .join('\n'),
          ),
          isFalse,
          reason: w,
        );
      }
    });
  });

  group('loadShiftReport', () {
    test('righe negate (forbidden, oltre 12 ore): restano i totali e i nomi sono nascosti', () async {
      final repo = FakeReportRepository()..rowsError = rpcError('forbidden');
      final r = await loadShiftReport(repo, 'sh-1');
      expect(r.rows, isEmpty);
      expect((r.namesHidden, r.summary.deliveries), (true, 2));
    });

    test('server con meno righe del previsto (consegne di oltre 12 ore): nomi nascosti', () async {
      final repo = FakeReportRepository()
        ..rowsByShift['sh-1'] = [reportRow('o-1')];
      final r = await loadShiftReport(repo, 'sh-1');
      expect(r.rows, hasLength(1));
      expect(r.namesHidden, isTrue);
    });

    test('tutte le righe: nessun avviso', () async {
      final r = await loadShiftReport(FakeReportRepository(), 'sh-1');
      expect(r.rows, hasLength(2));
      expect(r.namesHidden, isFalse);
    });

    test(
      'errore di rete sulle righe: l\'intero report fallisce (mai a metà)',
      () async {
        final repo = FakeReportRepository()..rowsError = FakeSocketException();
        await expectLater(
          loadShiftReport(repo, 'sh-1'),
          throwsA(isA<FakeSocketException>()),
        );
      },
    );
  });

  group('testo da condividere', () {
    ShiftReport full() => ShiftReport(
      summary: reportSummary(unspecified: 1500, cancelled: 1, inProgress: 0),
      rows: [
        reportRow('o-1', name: 'Mario Rossi', address: 'Via Roma 12, Lequile'),
        reportRow('o-2', name: 'Anna Verdi', paidWith: 'pos', cents: 1800),
        reportRow('o-3', name: 'Luigi Neri', paidWith: null, cents: 1500),
        reportRow(
          'o-4',
          name: 'Sara Blu',
          status: ReportRowStatus.cancelled,
          paidWith: null,
          cents: 900,
        ),
      ],
      namesHidden: false,
    );

    test(
      'contiene nomi, importi, contanti e POS, numero di consegne, orari',
      () {
        final text = buildReportText(full());
        expect(text, contains('Report di fine turno'));
        expect(text, contains('Data: 19/12/2026'));
        expect(text, contains('Turno: 19:00–22:10 (3 h 10 min)'));
        expect(text, contains('Consegne: 2'));
        expect(text, contains('Contanti: 23,50 €'));
        expect(text, contains('POS: 18 €'));
        expect(text, contains('Pagamento non indicato: 15 €'));
        expect(text, contains('Annullate: 1'));
        expect(text, contains('1. Mario Rossi · 23,50 € · Contanti · 19:30'));
        expect(text, contains('2. Anna Verdi · 18 € · POS'));
        expect(text, contains('3. Luigi Neri · 15 € · Pagamento non indicato'));
        expect(text, contains('4. Sara Blu · 9 € · Annullata'));
      },
    );

    test('«non indicato» non diventa mai «Contanti» nel testo', () {
      final line = buildReportText(full())
          .split('\n')
          .firstWhere((l) => l.startsWith('3.'));
      expect(line, isNot(contains('Contanti')));
    });

    test('NESSUN dato in più: né indirizzi, né telefoni, né email, né il nome del rider', () {
      final text = buildReportText(full());
      for (final extra in [
        'Via Roma',
        'Lequile',
        '+39',
        '333',
        '@',
        'Luca',
        'Bianchi',
        'Citofono',
        'citofono',
      ]) {
        expect(text, isNot(contains(extra)), reason: extra);
      }
    });

    test('turno aperto: dati parziali, nessun orario di fine', () {
      final text = buildReportText(
        ShiftReport(
          summary: reportSummary(partial: true),
          rows: const [],
          namesHidden: false,
        ),
      );
      expect(
        text,
        contains('Turno: dalle 19:00 (ancora aperto, dati parziali)'),
      );
    });

    test('nomi non più visibili: solo il riepilogo, con il motivo', () {
      final text = buildReportText(
        ShiftReport(
          summary: reportSummary(),
          rows: const [],
          namesHidden: true,
        ),
      );
      expect(text, contains('Elenco non disponibile'));
      expect(text, isNot(contains('1.')));
    });
  });

  group('schermata del report', () {
    testWidgets(
      'totali, numero di consegne, orari e NOME DEL CLIENTE di ogni consegna',
      (t) async {
        await _openReport(t);
        expect(find.text('Report del turno'), findsOneWidget);
        expect(find.text('19/12/2026'), findsOneWidget);
        expect(
          find.text('Dalle 19:00 alle 22:10 · 3 h 10 min'),
          findsOneWidget,
        );
        expect(key('report-deliveries'), findsOneWidget);
        expect(t.widget<Text>(key('report-deliveries')).data, '2');
        expect(t.widget<Text>(key('report-cash')).data, '23,50 €');
        expect(t.widget<Text>(key('report-pos')).data, '18 €');
        expect(t.widget<Text>(key('report-avg')).data, '20 min');
        expect(find.text('Mario Rossi'), findsOneWidget);
        expect(find.text('Anna Verdi'), findsOneWidget);
        expect(find.text('Contanti'), findsOneWidget);
        expect(find.text('POS'), findsOneWidget);
        expect(key('report-hidden-note'), findsNothing);
        expect(key('report-partial-note'), findsNothing);
      },
    );

    testWidgets('«non indicato», annullata e in corso sono scritte come tali', (
      t,
    ) async {
      final reports = FakeReportRepository()
        ..summaries['sh-1'] = reportSummary(
          deliveries: 1,
          cash: 0,
          pos: 0,
          unspecified: 1500,
          cancelled: 1,
          inProgress: 1,
        )
        ..rowsByShift['sh-1'] = [
          reportRow('o-1', name: 'Luigi Neri', paidWith: null, cents: 1500),
          reportRow(
            'o-2',
            name: 'Sara Blu',
            status: ReportRowStatus.cancelled,
            paidWith: null,
          ),
          reportRow(
            'o-3',
            name: 'Piero Gialli',
            status: ReportRowStatus.inProgress,
            paidWith: null,
          ),
        ];
      await _openReport(t, reports: reports);
      expect(
        find.text('Pagamento non indicato'),
        findsNWidgets(2),
        reason: 'riepilogo e riga',
      );
      expect(find.text('Annullata'), findsOneWidget);
      expect(find.text('In corso'), findsOneWidget);
      expect(
        find.text('Contanti'),
        findsNothing,
        reason: 'un pagamento mancante non è «Contanti»',
      );
      expect(t.widget<Text>(key('report-unspecified')).data, '15 €');
      expect(t.widget<Text>(key('report-cash')).data, '0 €');
    });

    testWidgets('etichetta unica per lettori di schermo con nome e importo', (
      t,
    ) async {
      final handle = t.ensureSemantics();
      await _openReport(t);
      expect(
        find.bySemanticsLabel(
          RegExp('Mario Rossi\\. Contanti\\. 23 euro e 50'),
        ),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets(
      'oltre 12 ore: restano i totali e compare il messaggio sulla riservatezza',
      (t) async {
        final reports = FakeReportRepository()
          ..rowsError = rpcError('forbidden');
        await _openReport(t, reports: reports);
        expect(find.text(reportHiddenNamesMessage), findsOneWidget);
        expect(
          find.text(
            'Per riservatezza i nomi dei clienti sono visibili per 12 ore dalla presa della consegna.',
          ),
          findsOneWidget,
        );
        expect(find.text('Mario Rossi'), findsNothing);
        expect(t.widget<Text>(key('report-cash')).data, '23,50 €');
      },
    );

    testWidgets('turno aperto: avviso «numeri parziali»', (t) async {
      final reports = FakeReportRepository()
        ..summaries['sh-1'] = reportSummary(
          partial: true,
          deliveries: 0,
          cash: 0,
          pos: 0,
        )
        ..rowsByShift['sh-1'] = [];
      await _openReport(t, reports: reports);
      expect(find.text(reportPartialMessage), findsOneWidget);
      expect(
        t.widget<Text>(key('report-times')).data,
        'Dalle 19:00 · ancora aperto',
      );
      expect(key('report-empty'), findsOneWidget);
    });

    testWidgets(
      'errore di lettura: messaggio semplice (mai testo del server) e «Riprova»',
      (t) async {
        final reports = FakeReportRepository()
          ..summaryError = StateError('boom interno');
        await _openReport(t, reports: reports);
        expect(
          find.text('Non riesco a leggere il report del turno.'),
          findsOneWidget,
        );
        expect(find.textContaining('boom'), findsNothing);
        reports.summaryError = null;
        await t.tap(key('report-retry'));
        await t.pumpAndSettle();
        expect(find.text('Mario Rossi'), findsOneWidget);
      },
    );

    testWidgets('rete assente: messaggio di rete', (t) async {
      final reports = FakeReportRepository()
        ..summaryError = FakeSocketException();
      await _openReport(t, reports: reports);
      expect(
        find.text('Connessione assente: controlla internet e riprova'),
        findsOneWidget,
      );
    });

    testWidgets('«indietro» torna alla pagina del turno', (t) async {
      final app = await _openReport(t);
      await t.tap(key('report-back'));
      await t.pumpAndSettle();
      expect(app.location, '/shift');
    });

    testWidgets('al 200% e in orizzontale senza tagli', (t) async {
      await _openReport(t, textScale: 2);
      expect(t.takeException(), isNull);
    });

    testWidgets('accessibilità: aree toccabili ≥ 48 dp, etichette, contrasto', (
      t,
    ) async {
      final handle = t.ensureSemantics();
      await _openReport(t);
      await expectLater(t, meetsGuideline(androidTapTargetGuideline));
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(t, meetsGuideline(textContrastGuideline));
      handle.dispose();
    });
  });

  group('condivisione', () {
    testWidgets(
      'mai da sola: serve il tocco del rider; poi foglio di sistema con testo semplice',
      (t) async {
        final sharer = FakeTextSharer();
        await _openReport(t, sharer: sharer);
        expect(sharer.shared, isEmpty);
        await t.ensureVisible(key('report-share'));
        await t.tap(key('report-share'));
        await t.pumpAndSettle();
        expect(sharer.shared, hasLength(1));
        expect(sharer.shared.single.subject, 'Report di fine turno');
        final text = sharer.shared.single.text;
        expect(text, contains('Mario Rossi'));
        expect(text, contains('Contanti: 23,50 €'));
        expect(text, isNot(contains('Via Roma')), reason: 'nessun indirizzo');
        expect(text, isNot(contains('+39')), reason: 'nessun telefono');
      },
    );

    testWidgets('doppio tocco: una sola condivisione', (t) async {
      final sharer = FakeTextSharer()..gate = Completer<void>();
      await _openReport(t, sharer: sharer);
      await t.ensureVisible(key('report-share'));
      await t.tap(key('report-share'));
      await t.tap(key('report-share'), warnIfMissed: false);
      await t.pump();
      expect(sharer.shared, hasLength(1));
      sharer.gate!.complete();
      await t.pumpAndSettle();
    });

    testWidgets('foglio chiuso senza scegliere: nessun errore', (t) async {
      final sharer = FakeTextSharer()..outcome = ShareOutcome.dismissed;
      await _openReport(t, sharer: sharer);
      await t.ensureVisible(key('report-share'));
      await t.tap(key('report-share'));
      await t.pumpAndSettle();
      expect(key('report-share-error'), findsNothing);
    });

    testWidgets('foglio che non si apre: messaggio chiaro', (t) async {
      final sharer = FakeTextSharer()..outcome = ShareOutcome.failed;
      await _openReport(t, sharer: sharer);
      await t.ensureVisible(key('report-share'));
      await t.tap(key('report-share'));
      await t.pumpAndSettle();
      expect(
        find.text('Non riesco ad aprire la condivisione. Riprova.'),
        findsOneWidget,
      );
    });

    test(
      'il pacchetto di condivisione è usato solo per testo (nessun file)',
      () {
        final src = File('lib/core/text_sharer.dart').readAsStringSync();
        expect(src.contains('files:'), isFalse);
        expect(src.contains('XFile'), isFalse);
      },
    );
  });

  group('report alla chiusura del turno e turni recenti', () {
    testWidgets(
      'chiusura riuscita: si apre il report di QUEL turno, una volta sola',
      (t) async {
        final shift = FakeShiftRepository(shift: shiftAt(t0, id: 'sh-1'));
        final app = await pumpRiderApp(
          t,
          userId: 'r-1',
          shift: shift,
          now: _now,
        );
        await app.go('/shift');
        await t.tap(key('shift-end'));
        await t.pumpAndSettle();
        await t.tap(key('shift-end-confirm'));
        await t.pumpAndSettle();
        expect(app.location, '/shift/report/sh-1');
        expect(find.text('Mario Rossi'), findsOneWidget);
        // Tornando al turno non si riapre da solo.
        await t.tap(key('report-back'));
        await t.pumpAndSettle();
        expect(app.location, '/shift');
        await t.pump(const Duration(seconds: 60));
        expect(app.location, '/shift');
      },
    );

    testWidgets(
      'chiuso dal locale (non dal rider): nessun report che si apre da solo',
      (t) async {
        final shift = FakeShiftRepository(shift: shiftAt(t0));
        final app = await pumpRiderApp(
          t,
          userId: 'r-1',
          shift: shift,
          now: _now,
        );
        await app.go('/shift');
        shift.shift = null;
        app.container.read(shiftControllerProvider.notifier).reload();
        await t.pumpAndSettle();
        expect(app.location, '/shift');
        expect(key('shift-closed-by-system'), findsOneWidget);
      },
    );

    testWidgets(
      'turno aperto: «Vedi il report fin qui» apre il report parziale',
      (t) async {
        final shift = FakeShiftRepository(shift: shiftAt(t0, id: 'sh-1'));
        final reports = FakeReportRepository()
          ..summaries['sh-1'] = reportSummary(partial: true)
          ..recent = [ShiftRef(id: 'sh-1', startedAt: t0)];
        final app = await pumpRiderApp(
          t,
          userId: 'r-1',
          shift: shift,
          reports: reports,
          now: _now,
        );
        await app.go('/shift');
        await t.ensureVisible(key('shift-report-current'));
        await t.tap(key('shift-report-current'));
        await t.pumpAndSettle();
        expect(app.location, '/shift/report/sh-1');
        expect(find.text(reportPartialMessage), findsOneWidget);
      },
    );

    testWidgets('«Report degli ultimi 7 giorni»: elenco dei turni e apertura', (
      t,
    ) async {
      final reports = FakeReportRepository()
        ..recent = [
          ShiftRef(
            id: 'sh-1',
            startedAt: t0,
            endedAt: t0.add(const Duration(hours: 3, minutes: 10)),
          ),
          ShiftRef(
            id: 'sh-0',
            startedAt: t0.subtract(const Duration(days: 1)),
            endedAt: t0.subtract(const Duration(hours: 20)),
          ),
        ]
        ..summaries['sh-0'] = reportSummary(
          shiftId: 'sh-0',
          start: t0.subtract(const Duration(days: 1)),
        );
      final app = await pumpRiderApp(
        t,
        userId: 'r-1',
        reports: reports,
        now: _now,
      );
      await app.go('/shift');
      expect(find.text('Report degli ultimi 7 giorni'), findsOneWidget);
      expect(find.text('19/12 · 19:00–22:10'), findsOneWidget);
      expect(find.text('18/12 · 19:00–23:00'), findsOneWidget);
      await t.ensureVisible(key('recent-sh-0'));
      await t.tap(key('recent-sh-0'));
      await t.pumpAndSettle();
      expect(app.location, '/shift/report/sh-0');
    });

    testWidgets(
      'turni recenti non leggibili: messaggio e «Riprova», il turno funziona lo stesso',
      (t) async {
        final reports = FakeReportRepository()
          ..recentError = FakeSocketException();
        final app = await pumpRiderApp(
          t,
          userId: 'r-1',
          reports: reports,
          now: _now,
        );
        await app.go('/shift');
        expect(key('recent-error'), findsOneWidget);
        expect(key('shift-start'), findsOneWidget);
        reports.recentError = null;
        await t.ensureVisible(key('recent-retry'));
        await t.tap(key('recent-retry'));
        await t.pumpAndSettle();
        expect(key('recent-reports'), findsOneWidget);
      },
    );
  });

  group('formato e fuso', () {
    test('shiftLabel usa sempre l\'ora di Roma', () {
      final s = ShiftRef(
        id: 'x',
        startedAt: DateTime.utc(2026, 12, 19, 22, 30),
        endedAt: DateTime.utc(2026, 12, 19, 23, 30),
      );
      expect(shiftLabel(s), '19/12 · 23:30–00:30');
      expect(
        shiftLabel(ShiftRef(id: 'y', startedAt: DateTime.utc(2026, 7, 1, 12))),
        '01/07 · dalle 14:00 (in corso)',
      );
    });
  });
}
