import '../core/money.dart';

/// Un turno del rider (riga di `rider_shifts`), per l'elenco dei report recenti.
class ShiftRef {
  const ShiftRef({required this.id, required this.startedAt, this.endedAt});

  final String id;
  final DateTime startedAt;

  /// null = turno ancora aperto (report parziale).
  final DateTime? endedAt;

  bool get isOpen => endedAt == null;

  factory ShiftRef.fromRow(Map<String, dynamic> row) => ShiftRef(
    id: row['id'] as String,
    startedAt: DateTime.parse(row['started_at'] as String).toUtc(),
    endedAt: row['ended_at'] == null
        ? null
        : DateTime.parse(row['ended_at'] as String).toUtc(),
  );
}

/// Stato di una riga del report (`shift_report_rows`, migrazione 0014).
enum ReportRowStatus {
  completed('completato'),
  cancelled('annullato'),
  inProgress('in_consegna'),
  other('');

  const ReportRowStatus(this.wire);

  final String wire;

  static ReportRowStatus parse(Object? v) {
    for (final s in values) {
      if (s.wire.isNotEmpty && s.wire == v) return s;
    }
    return other;
  }
}

/// Una consegna del turno. Solo ciò che la RPC dà: **mai** telefono, email o note (il server non
/// li manda e il modello non li ha).
class ReportRow {
  const ReportRow({
    required this.orderId,
    required this.status,
    required this.customerName,
    required this.address,
    required this.totalCents,
    this.claimedAt,
    this.deliveredAt,
    this.durationSeconds,
    this.paidWith,
  });

  final String orderId;
  final ReportRowStatus status;
  final String customerName;
  final String address;
  final int totalCents;
  final DateTime? claimedAt;
  final DateTime? deliveredAt;
  final int? durationSeconds;

  /// `cash`, `pos` o null = «non indicato» (mai trattato come contanti).
  final String? paidWith;

  factory ReportRow.fromJson(Map<String, dynamic> j) => ReportRow(
    orderId: (j['order_id'] as String?) ?? '',
    status: ReportRowStatus.parse(j['status']),
    customerName: ((j['customer_name'] as String?) ?? '').trim(),
    address: ((j['address'] as String?) ?? '').trim(),
    totalCents: j['total'] == null ? 0 : parseCents(j['total']),
    claimedAt: _time(j['claimed_at']),
    deliveredAt: _time(j['delivered_at']),
    durationSeconds: (j['duration_seconds'] as num?)?.toInt(),
    paidWith: j['paid_with'] is String ? j['paid_with'] as String : null,
  );
}

DateTime? _time(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toUtc() : null;

/// Riepilogo del turno (`shift_report_summary`): nessun dato personale.
class ReportSummary {
  const ReportSummary({
    required this.shiftId,
    required this.startedAt,
    this.endedAt,
    this.partial = false,
    this.deliveries = 0,
    this.avgDurationSeconds,
    this.cashCents = 0,
    this.posCents = 0,
    this.unspecifiedCents = 0,
    this.cancelled = 0,
    this.inProgress = 0,
  });

  final String shiftId;
  final DateTime startedAt;
  final DateTime? endedAt;

  /// Turno ancora aperto: i numeri sono parziali.
  final bool partial;
  final int deliveries;
  final int? avgDurationSeconds;
  final int cashCents;
  final int posCents;

  /// Consegne completate senza pagamento indicato (si mostrano a parte, mai come contanti).
  final int unspecifiedCents;
  final int cancelled;
  final int inProgress;

  /// Quante righe elenca il server per questo turno (completate, annullate, in corso).
  int get listedCount => deliveries + cancelled + inProgress;

  factory ReportSummary.fromJson(Map<String, dynamic> j) => ReportSummary(
    shiftId: (j['shift_id'] as String?) ?? '',
    startedAt: DateTime.parse(j['started_at'] as String).toUtc(),
    endedAt: _time(j['ended_at']),
    partial: j['partial'] == true,
    deliveries: (j['deliveries'] as num?)?.toInt() ?? 0,
    avgDurationSeconds: (j['avg_duration_seconds'] as num?)?.toInt(),
    cashCents: j['cash_total'] == null ? 0 : parseCents(j['cash_total']),
    posCents: j['pos_total'] == null ? 0 : parseCents(j['pos_total']),
    unspecifiedCents: j['unspecified_total'] == null
        ? 0
        : parseCents(j['unspecified_total']),
    cancelled: (j['cancelled'] as num?)?.toInt() ?? 0,
    inProgress: (j['in_progress'] as num?)?.toInt() ?? 0,
  );
}

/// Il report completo di un turno, come lo mostra la schermata.
class ShiftReport {
  const ShiftReport({
    required this.summary,
    required this.rows,
    required this.namesHidden,
  });

  final ReportSummary summary;
  final List<ReportRow> rows;

  /// I nomi dei clienti non si possono più mostrare (oltre 12 ore dalla presa della consegna: per riservatezza
  /// il server non li dà). L'app non cerca di ricostruirli.
  final bool namesHidden;
}
