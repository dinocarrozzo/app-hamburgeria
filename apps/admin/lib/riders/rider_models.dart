/// Modelli della sezione "Rider e report" e della mappa delle consegne in corso
/// (tabelle `rider_shifts`, `orders`, `rider_locations`; RPC `shift_report_rows/summary`).
library;

import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../orders/order_models.dart' show parseCents;

DateTime? _time(Object? v) => v == null ? null : DateTime.parse(v as String).toUtc();

double? _double(Object? v) => switch (v) {
      num n => n.toDouble(),
      String s => double.tryParse(s),
      _ => null,
    };

int? _int(Object? v) => switch (v) {
      int n => n,
      num n => n.toInt(),
      String s => int.tryParse(s),
      _ => null,
    };

class RiderShift {
  const RiderShift({
    required this.id,
    required this.riderId,
    required this.locationId,
    required this.startedAt,
    this.endedAt,
  });

  final String id;

  /// null: account del rider cancellato (il turno resta per il report).
  final String? riderId;
  final String locationId;
  final DateTime startedAt;
  final DateTime? endedAt;

  bool get isOpen => endedAt == null;

  factory RiderShift.fromJson(Map<String, dynamic> j) => RiderShift(
        id: j['id'] as String,
        riderId: j['rider_id'] as String?,
        locationId: j['location_id'] as String,
        startedAt: _time(j['started_at'])!,
        endedAt: _time(j['ended_at']),
      );
}

/// Ultima posizione del rider per una consegna (`rider_locations`).
class RiderPosition {
  const RiderPosition({required this.lat, required this.lng, required this.recordedAt, this.accuracyM});

  final double lat;
  final double lng;
  final DateTime recordedAt;
  final double? accuracyM;

  factory RiderPosition.fromJson(Map<String, dynamic> j) => RiderPosition(
        lat: _double(j['lat'])!,
        lng: _double(j['lng'])!,
        recordedAt: _time(j['recorded_at'])!,
        accuracyM: _double(j['accuracy_m']),
      );
}

/// Consegna `in_consegna` (vista da staff della sede e admin).
class ActiveDelivery {
  const ActiveDelivery({
    required this.orderId,
    required this.locationId,
    required this.totalCents,
    this.customerName,
    this.address,
    this.riderId,
    this.riderShiftId,
    this.claimedAt,
    this.destLat,
    this.destLng,
    this.position,
  });

  final String orderId;
  final String locationId;
  final int totalCents;
  final String? customerName;
  final String? address;

  /// null: consegna senza rider (account cancellato o messa a mano): lo staff la rilascia.
  final String? riderId;
  final String? riderShiftId;
  final DateTime? claimedAt;
  final double? destLat;
  final double? destLng;
  final RiderPosition? position;

  bool get hasDestination => destLat != null && destLng != null;

  factory ActiveDelivery.fromJson(Map<String, dynamic> j) => ActiveDelivery(
        orderId: j['id'] as String,
        locationId: j['location_id'] as String,
        totalCents: parseCents(j['total']),
        customerName: j['customer_name'] as String?,
        address: j['address'] as String?,
        riderId: j['rider_id'] as String?,
        riderShiftId: j['rider_shift_id'] as String?,
        claimedAt: _time(j['rider_claimed_at']),
        destLat: _double(j['dest_lat']),
        destLng: _double(j['dest_lng']),
      );

  ActiveDelivery withPosition(RiderPosition? p) => ActiveDelivery(
        orderId: orderId,
        locationId: locationId,
        totalCents: totalCents,
        customerName: customerName,
        address: address,
        riderId: riderId,
        riderShiftId: riderShiftId,
        claimedAt: claimedAt,
        destLat: destLat,
        destLng: destLng,
        position: p,
      );
}

enum PaidWith {
  cash('Contanti'),
  pos('POS');

  const PaidWith(this.label);
  final String label;

  static PaidWith? fromDb(Object? v) => switch (v) {
        'cash' => PaidWith.cash,
        'pos' => PaidWith.pos,
        _ => null,
      };
}

enum ReportRowStatus {
  delivered('Consegnata'),
  cancelled('Annullata'),
  inProgress('In corso');

  const ReportRowStatus(this.label);
  final String label;

  static ReportRowStatus fromDb(Object? v) => switch (v) {
        'completato' => ReportRowStatus.delivered,
        'annullato' => ReportRowStatus.cancelled,
        'in_consegna' => ReportRowStatus.inProgress,
        _ => throw FormatException('Stato del report sconosciuto: $v'),
      };
}

class ShiftReportRow {
  const ShiftReportRow({
    required this.orderId,
    required this.status,
    required this.totalCents,
    this.customerName,
    this.address,
    this.claimedAt,
    this.deliveredAt,
    this.durationSeconds,
    this.paidWith,
  });

  final String orderId;
  final ReportRowStatus status;
  final int totalCents;
  final String? customerName;
  final String? address;
  final DateTime? claimedAt;
  final DateTime? deliveredAt;
  final int? durationSeconds;
  final PaidWith? paidWith;

  factory ShiftReportRow.fromJson(Map<String, dynamic> j) => ShiftReportRow(
        orderId: j['order_id'] as String,
        status: ReportRowStatus.fromDb(j['status']),
        totalCents: parseCents(j['total']),
        customerName: j['customer_name'] as String?,
        address: j['address'] as String?,
        claimedAt: _time(j['claimed_at']),
        deliveredAt: _time(j['delivered_at']),
        durationSeconds: _int(j['duration_seconds']),
        paidWith: PaidWith.fromDb(j['paid_with']),
      );
}

/// "Contanti", "POS", "Non indicato" (consegnata senza pagamento: completata dallo staff) o
/// vuoto per le consegne annullate o in corso.
String paymentLabel(ShiftReportRow r) {
  if (r.status != ReportRowStatus.delivered) return '';
  return r.paidWith?.label ?? 'Non indicato';
}

class ShiftReportSummary {
  const ShiftReportSummary({
    required this.shiftId,
    required this.startedAt,
    required this.endedAt,
    required this.partial,
    required this.deliveries,
    required this.avgDurationSeconds,
    required this.cashCents,
    required this.posCents,
    required this.unspecifiedCents,
    required this.cancelled,
    required this.inProgress,
  });

  final String shiftId;
  final DateTime startedAt;
  final DateTime? endedAt;

  /// Turno ancora aperto: il report è parziale.
  final bool partial;
  final int deliveries;
  final int? avgDurationSeconds;
  final int cashCents;
  final int posCents;
  final int unspecifiedCents;
  final int cancelled;
  final int inProgress;

  factory ShiftReportSummary.fromJson(Map<String, dynamic> j) => ShiftReportSummary(
        shiftId: j['shift_id'] as String,
        startedAt: _time(j['started_at'])!,
        endedAt: _time(j['ended_at']),
        partial: j['partial'] == true,
        deliveries: _int(j['deliveries']) ?? 0,
        avgDurationSeconds: _int(j['avg_duration_seconds']),
        cashCents: parseCents(j['cash_total'] ?? 0),
        posCents: parseCents(j['pos_total'] ?? 0),
        unspecifiedCents: parseCents(j['unspecified_total'] ?? 0),
        cancelled: _int(j['cancelled']) ?? 0,
        inProgress: _int(j['in_progress']) ?? 0,
      );
}

class ShiftReport {
  const ShiftReport(this.summary, this.rows);

  final ShiftReportSummary summary;
  final List<ShiftReportRow> rows;
}

/// Nome del rider dal profilo (leggibile solo dall'admin, vedi decisions §18); altrimenti un
/// codice breve stabile, oppure "Rider eliminato" se l'account non esiste più.
String riderLabel(String? riderId, Map<String, String> names) {
  if (riderId == null) return 'Rider eliminato';
  final name = names[riderId]?.trim();
  if (name != null && name.isNotEmpty) return name;
  final short = riderId.length > 6 ? riderId.substring(0, 6) : riderId;
  return 'Rider $short';
}

/// `25 min`, `1 h 05 min`, `—` se assente.
String durationLabel(int? seconds) {
  if (seconds == null) return '—';
  final minutes = seconds ~/ 60;
  if (minutes < 60) return '$minutes min';
  return '${minutes ~/ 60} h ${(minutes % 60).toString().padLeft(2, '0')} min';
}

const _genericError = 'Operazione non riuscita. Riprova.';

const _riderErrors = {
  'not_authenticated': 'Sessione scaduta: accedi di nuovo',
  'forbidden': 'Operazione non consentita',
  'no_open_shift': 'Il turno è già chiuso',
  'delivery_in_progress': 'Il rider ha una consegna in corso: rilasciala prima di chiudere il turno',
  'order_not_found': 'Consegna non trovata',
  'invalid_transition': 'La consegna non è più in corso: aggiorna l\'elenco',
  'shift_not_found': 'Turno non trovato',
};

/// Messaggi italiani per gli errori di turni, consegne e report; mai testo grezzo.
String describeRiderError(Object error) {
  final code = error is PostgrestException ? error.message.trim() : null;
  return _riderErrors[code] ?? _genericError;
}

/// Collegamento a Google Maps (ricerca): coordinate se presenti, altrimenti l'indirizzo.
Uri? googleMapsUrl({double? lat, double? lng, String? address}) {
  final String query;
  if (lat != null && lng != null) {
    query = '$lat,$lng';
  } else if (address != null && address.trim().isNotEmpty) {
    query = address.trim();
  } else {
    return null;
  }
  return Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': query});
}
