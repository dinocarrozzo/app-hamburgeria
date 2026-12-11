import 'dart:convert';

import 'package:admin/riders/rider_models.dart';
import 'package:admin/riders/shift_report_csv.dart';
import 'package:flutter_test/flutter_test.dart';

ShiftReportRow row({
  String id = 'o1',
  String status = 'completato',
  String? name = 'Mario Rossi',
  String? address = 'Via Roma 1, Lequile',
  DateTime? claimed,
  DateTime? delivered,
  int? duration = 1530,
  int total = 1250,
  PaidWith? paid = PaidWith.cash,
}) =>
    ShiftReportRow(
      orderId: id,
      status: ReportRowStatus.fromDb(status),
      customerName: name,
      address: address,
      claimedAt: claimed ?? DateTime.utc(2026, 12, 10, 18, 0),
      deliveredAt: delivered ?? (status == 'completato' ? DateTime.utc(2026, 12, 10, 18, 25, 30) : null),
      durationSeconds: status == 'completato' ? duration : null,
      totalCents: total,
      paidWith: paid,
    );

ShiftReportSummary summary({bool partial = false}) => ShiftReportSummary(
      shiftId: 's1',
      startedAt: DateTime.utc(2026, 12, 10, 17, 0),
      endedAt: partial ? null : DateTime.utc(2026, 12, 10, 22, 0),
      partial: partial,
      deliveries: 2,
      avgDurationSeconds: 1500,
      cashCents: 1250,
      posCents: 900,
      unspecifiedCents: 0,
      cancelled: 1,
      inProgress: 0,
    );

void main() {
  group('csvCell: difesa dalla formula injection', () {
    for (final c in ['=', '+', '-', '@']) {
      test('"${c}SOMMA(1;2)" -> prefisso apostrofo', () {
        expect(csvCell('${c}SOMMA(A1)'), "'${c}SOMMA(A1)");
      });
    }
    test('tab e ritorno a capo iniziali -> apostrofo (e virgolette per \\r)', () {
      expect(csvCell('\t=1'), "'\t=1");
      expect(csvCell('\r=1'), '"\'\r=1"');
    });
    test('spazi prima della formula: apostrofo comunque', () {
      expect(csvCell('  =1+1'), "'  =1+1");
    });
    test('testo normale invariato; simboli non iniziali invariati', () {
      expect(csvCell('Mario Rossi'), 'Mario Rossi');
      expect(csvCell('Via Roma 1 - int. 3'), 'Via Roma 1 - int. 3');
      expect(csvCell('mario@esempio.it'), 'mario@esempio.it');
      expect(csvCell(''), '');
    });
    test('separatore, virgolette e a capo -> tra virgolette con "" raddoppiate', () {
      expect(csvCell('a;b'), '"a;b"');
      expect(csvCell('di "Gino"'), '"di ""Gino"""');
      expect(csvCell('riga1\nriga2'), '"riga1\nriga2"');
    });
    test('formula con separatore: prima l\'apostrofo, poi le virgolette', () {
      expect(csvCell('=HYPERLINK("x";"y")'), '"\'=HYPERLINK(""x"";""y"")"');
    });
  });

  group('buildShiftReportCsv', () {
    test('intestazione, righe, riepilogo; separatore ; e CRLF', () {
      final csv = buildShiftReportCsv(
        riderLabel: 'Luca',
        summary: summary(),
        rows: [
          row(),
          row(id: 'o2', name: 'Anna', paid: PaidWith.pos, total: 900, duration: 1470,
              delivered: DateTime.utc(2026, 12, 10, 18, 24, 30)),
          row(id: 'o3', status: 'annullato', name: 'Gino', paid: null),
          row(id: 'o4', name: 'Pia', paid: null, total: 0),
        ],
        toLocal: (t) => t.toUtc(),
      );
      final lines = csv.split('\r\n');
      expect(lines.first,
          'Cliente;Indirizzo;Presa in carico;Consegnata;Durata (min);Totale (€);Pagamento;Stato');
      expect(lines[1], 'Mario Rossi;Via Roma 1, Lequile;10/12/2026 18:00;10/12/2026 18:25;25,5;12,50;Contanti;Consegnata');
      expect(lines[2], 'Anna;Via Roma 1, Lequile;10/12/2026 18:00;10/12/2026 18:24;24,5;9,00;POS;Consegnata');
      expect(lines[3], 'Gino;Via Roma 1, Lequile;10/12/2026 18:00;;;12,50;;Annullata');
      expect(lines[4], 'Pia;Via Roma 1, Lequile;10/12/2026 18:00;10/12/2026 18:25;25,5;0,00;Non indicato;Consegnata');
      expect(lines.sublist(5), [
        '',
        'Riepilogo',
        'Rider;Luca',
        'Inizio turno;10/12/2026 17:00',
        'Fine turno;10/12/2026 22:00',
        'Consegne completate;2',
        'Durata media (min);25,0',
        'Totale contanti (€);12,50',
        'Totale POS (€);9,00',
        'Totale non indicato (€);0,00',
        'Annullate;1',
        'In corso;0',
        '',
      ]);
    });

    test('turno aperto: "in corso (report parziale)"; in corso senza durata', () {
      final csv = buildShiftReportCsv(
        riderLabel: 'Luca',
        summary: summary(partial: true),
        rows: [row(status: 'in_consegna', paid: null)],
        toLocal: (t) => t.toUtc(),
      );
      expect(csv, contains('Fine turno;in corso (report parziale)'));
      expect(csv, contains('Mario Rossi;Via Roma 1, Lequile;10/12/2026 18:00;;;12,50;;In corso'));
    });

    test('nomi e indirizzi ostili non diventano formule; nome mancante -> vuoto', () {
      final csv = buildShiftReportCsv(
        riderLabel: '@rider',
        summary: summary(),
        rows: [row(name: '=cmd|"/c calc"!A1', address: '+39 Via; 2'), row(name: null, address: null)],
        toLocal: (t) => t.toUtc(),
      );
      final lines = csv.split('\r\n');
      expect(lines[1], startsWith('"\'=cmd|""/c calc""!A1";"\'+39 Via; 2";'));
      expect(lines[2], startsWith(';;10/12/2026 18:00'));
      expect(csv, contains("Rider;'@rider"));
      for (final line in lines) {
        for (final cell in line.split(';')) {
          expect(cell, isNot(matches(RegExp(r'^[=+\-@]'))), reason: 'cella "$cell"');
        }
      }
    });
  });

  test('shiftReportCsvBytes: UTF-8 con BOM (Excel riconosce gli accenti)', () {
    final bytes = shiftReportCsvBytes('Città;€');
    expect(bytes.take(3), [0xEF, 0xBB, 0xBF]);
    expect(utf8.decode(bytes.sublist(3)), 'Città;€');
  });

  test('nome del file: data e ora locali dell\'inizio turno, solo caratteri sicuri', () {
    expect(shiftReportFileName(DateTime.utc(2026, 12, 10, 17, 5), toLocal: (t) => t),
        'report-turno-2026-12-10-1705.csv');
  });
}
