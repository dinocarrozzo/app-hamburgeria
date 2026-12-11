/// Esportazione CSV del report di turno (per Excel/LibreOffice in italiano).
///
/// Formato: separatore `;`, righe CRLF, importi e durate con la virgola decimale, date
/// `dd/MM/yyyy HH:mm` nell'ora locale del dispositivo, UTF-8 con BOM.
/// Sicurezza: ogni cella passa da [csvCell], che neutralizza le formule (CSV injection).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'rider_models.dart';

const _separator = ';';
const _newline = '\r\n';

/// Caratteri che un foglio di calcolo può interpretare come inizio di formula.
const _formulaStarts = {'=', '+', '-', '@'};

/// Una cella sicura: se il testo inizia (anche dopo spazi) con `=`, `+`, `-`, `@`, oppure con
/// tabulazione o ritorno a capo, si antepone un apostrofo, così il foglio lo mostra come testo
/// invece di eseguirlo; poi, se contiene separatore, virgolette o a capo, va tra virgolette con
/// le virgolette interne raddoppiate.
String csvCell(String value) {
  var v = value;
  final trimmed = v.trimLeft();
  final dangerous = v.startsWith('\t') ||
      v.startsWith('\r') ||
      (trimmed.isNotEmpty && _formulaStarts.contains(trimmed[0]));
  if (dangerous) v = "'$v";
  if (v.contains(_separator) || v.contains('"') || v.contains('\n') || v.contains('\r')) {
    v = '"${v.replaceAll('"', '""')}"';
  }
  return v;
}

String _two(int n) => n.toString().padLeft(2, '0');

String _date(DateTime? t, DateTime Function(DateTime) toLocal) {
  if (t == null) return '';
  final l = toLocal(t);
  return '${_two(l.day)}/${_two(l.month)}/${l.year} ${_two(l.hour)}:${_two(l.minute)}';
}

/// Importo senza simbolo: `12,50`.
String _amount(int cents) => '${cents ~/ 100},${_two(cents % 100)}';

/// Minuti con un decimale: `25,5`.
String _minutes(int? seconds) {
  if (seconds == null) return '';
  final tenths = (seconds / 6).round(); // decimi di minuto
  return '${tenths ~/ 10},${tenths % 10}';
}

String _line(List<String> cells) => cells.map(csvCell).join(_separator);

/// Testo del CSV. [toLocal] converte gli istanti nell'ora mostrata (predefinito: ora locale
/// del dispositivo; i test la fissano).
String buildShiftReportCsv({
  required String riderLabel,
  required ShiftReportSummary summary,
  required List<ShiftReportRow> rows,
  DateTime Function(DateTime)? toLocal,
}) {
  final local = toLocal ?? (DateTime t) => t.toLocal();
  final out = StringBuffer()
    ..write(_line(const [
      'Cliente',
      'Indirizzo',
      'Presa in carico',
      'Consegnata',
      'Durata (min)',
      'Totale (€)',
      'Pagamento',
      'Stato',
    ]))
    ..write(_newline);
  for (final r in rows) {
    out
      ..write(_line([
        r.customerName ?? '',
        r.address ?? '',
        _date(r.claimedAt, local),
        _date(r.deliveredAt, local),
        _minutes(r.durationSeconds),
        _amount(r.totalCents),
        paymentLabel(r),
        r.status.label,
      ]))
      ..write(_newline);
  }
  final s = summary;
  final summaryLines = [
    <String>[],
    ['Riepilogo'],
    ['Rider', riderLabel],
    ['Inizio turno', _date(s.startedAt, local)],
    ['Fine turno', s.partial || s.endedAt == null ? 'in corso (report parziale)' : _date(s.endedAt, local)],
    ['Consegne completate', '${s.deliveries}'],
    ['Durata media (min)', _minutes(s.avgDurationSeconds)],
    ['Totale contanti (€)', _amount(s.cashCents)],
    ['Totale POS (€)', _amount(s.posCents)],
    ['Totale non indicato (€)', _amount(s.unspecifiedCents)],
    ['Annullate', '${s.cancelled}'],
    ['In corso', '${s.inProgress}'],
  ];
  for (final l in summaryLines) {
    out
      ..write(_line(l))
      ..write(_newline);
  }
  return out.toString();
}

/// Byte del file: BOM UTF-8 (Excel riconosce così gli accenti e il simbolo €) + testo.
Uint8List shiftReportCsvBytes(String csv) =>
    Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(csv)]);

/// `report-turno-2026-12-10-1705.csv` (inizio turno, ora locale): nessun dato personale nel nome.
String shiftReportFileName(DateTime startedAt, {DateTime Function(DateTime)? toLocal}) {
  final l = (toLocal ?? (DateTime t) => t.toLocal())(startedAt);
  return 'report-turno-${l.year}-${_two(l.month)}-${_two(l.day)}-${_two(l.hour)}${_two(l.minute)}.csv';
}
