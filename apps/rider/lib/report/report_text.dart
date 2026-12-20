import '../core/money.dart';
import '../core/rome_time.dart';
import '../deliveries/delivery_labels.dart' show paidWithLabel;
import '../shift/shift_controller.dart' show formatDuration;
import 'report_models.dart';

/// `19/12 · 18:00–23:10` oppure `19/12 · dalle 18:00 (in corso)`: l'etichetta di un turno.
String shiftLabel(ShiftRef s) {
  final day = formatRomeDayMonth(s.startedAt);
  final end = s.endedAt;
  return end == null
      ? '$day · dalle ${formatRomeHm(s.startedAt)} (in corso)'
      : '$day · ${formatRomeHm(s.startedAt)}–${formatRomeHm(end)}';
}

/// Orario da mostrare accanto a una riga: consegna se c'è, altrimenti presa in carico.
DateTime? rowTime(ReportRow r) => r.deliveredAt ?? r.claimedAt;

/// Stato e pagamento di una riga in parole: `Contanti`, `POS`, `Pagamento non indicato`
/// (mai «Contanti» per un valore mancante), `Annullata`, `In corso`.
String rowOutcomeLabel(ReportRow r) => switch (r.status) {
  ReportRowStatus.completed => paidWithLabel(r.paidWith),
  ReportRowStatus.cancelled => 'Annullata',
  ReportRowStatus.inProgress => 'In corso',
  ReportRowStatus.other => 'Conclusa',
};

/// Testo semplice del report, da condividere con il foglio di sistema (decisions §35).
///
/// **Contiene solo**: data e orari del turno, numero di consegne, totali contanti / POS (e le
/// somme «non indicato»), numero di annullate e in corso, e per ogni consegna **nome del cliente,
/// importo, pagamento e orario**. **Mai**: indirizzi, telefoni, email, note, nome del rider,
/// coordinate. Con i nomi non più visibili (oltre 12 ore) l'elenco manca e c'è solo il riepilogo.
String buildReportText(ShiftReport report) {
  final s = report.summary;
  final b = StringBuffer()
    ..writeln('Report di fine turno')
    ..writeln('Data: ${formatRomeDate(s.startedAt)}');
  final end = s.endedAt;
  if (end == null) {
    b.writeln(
      'Turno: dalle ${formatRomeHm(s.startedAt)} (ancora aperto, dati parziali)',
    );
  } else {
    b.writeln(
      'Turno: ${formatRomeHm(s.startedAt)}–${formatRomeHm(end)} (${formatDuration(end.difference(s.startedAt))})',
    );
  }
  b
    ..writeln('Consegne: ${s.deliveries}')
    ..writeln('Contanti: ${formatEuro(s.cashCents)}')
    ..writeln('POS: ${formatEuro(s.posCents)}');
  if (s.unspecifiedCents > 0) {
    b.writeln('Pagamento non indicato: ${formatEuro(s.unspecifiedCents)}');
  }
  if (s.cancelled > 0) b.writeln('Annullate: ${s.cancelled}');
  if (s.inProgress > 0) b.writeln('In corso: ${s.inProgress}');
  final avg = s.avgDurationSeconds;
  if (avg != null) {
    b.writeln('Durata media: ${formatDuration(Duration(seconds: avg))}');
  }
  if (report.rows.isNotEmpty) {
    b
      ..writeln()
      ..writeln('Elenco:');
    var i = 0;
    for (final r in report.rows) {
      i++;
      final at = rowTime(r);
      final name = r.customerName.isEmpty ? 'Cliente' : r.customerName;
      b.writeln(
        '$i. $name · ${formatEuro(r.totalCents)} · ${rowOutcomeLabel(r)}${at == null ? '' : ' · ${formatRomeHm(at)}'}',
      );
    }
  } else if (report.namesHidden) {
    b
      ..writeln()
      ..writeln(
        'Elenco non disponibile: i nomi dei clienti restano visibili per 12 ore dalla presa della consegna.',
      );
  }
  return b.toString().trimRight();
}
