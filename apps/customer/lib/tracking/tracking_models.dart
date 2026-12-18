/// Tracciamento di un ordine in consegna come lo restituisce `my_order_tracking` (0019, campo
/// `reason` di decisions §20.1). Nessun identificativo del rider: il server non lo manda e il
/// modello non lo leggerebbe comunque.
library;

import '../core/rome_time.dart';
import '../orders/orders_models.dart';

/// Perché la posizione del rider non c'è (null nel modello = posizione visibile).
enum TrackingReason {
  /// Il rider ha un'altra consegna in corso: la sua posizione rivelerebbe le altre fermate.
  otherDeliveryFirst,

  /// Ultima posizione più vecchia di 5 minuti (decisa dal server).
  stale,

  /// Nessuna posizione: non in consegna, senza rider, senza posizione o codice sconosciuto.
  none,
}

class TrackPoint {
  const TrackPoint(this.lat, this.lng);

  final double lat;
  final double lng;

  /// Coordinate numeriche nei limiti, altrimenti null.
  static TrackPoint? tryParse(Object? json) {
    if (json is! Map) return null;
    final lat = json['lat'];
    final lng = json['lng'];
    if (lat is! num || lng is! num) return null;
    if (lat.abs() > 90 || lng.abs() > 180) return null;
    return TrackPoint(lat.toDouble(), lng.toDouble());
  }
}

/// Ultima posizione del rider (con l'istante in cui l'ha inviata).
class RiderFix extends TrackPoint {
  const RiderFix(super.lat, super.lng, {required this.recordedAt});

  final DateTime recordedAt;

  static RiderFix? tryParse(Object? json) {
    final p = TrackPoint.tryParse(json);
    if (p == null) return null;
    final at = DateTime.tryParse((json as Map)['recorded_at'] as String? ?? '');
    if (at == null) return null;
    return RiderFix(p.lat, p.lng, recordedAt: at.toUtc());
  }
}

class Tracking {
  const Tracking({
    required this.orderId,
    required this.status,
    this.promisedTime,
    this.dest,
    this.rider,
    this.reason = TrackingReason.none,
  });

  final String orderId;
  final OrderStatus status;
  final DateTime? promisedTime;

  /// Destinazione (coordinate date dal cliente alla cassa), se c'è.
  final TrackPoint? dest;

  /// Posizione del rider: c'è solo con [reason] null.
  final RiderFix? rider;
  final TrackingReason? reason;

  factory Tracking.fromJson(Map<String, dynamic> json) {
    final rawReason = json['reason'];
    TrackingReason? reason = switch (rawReason) {
      null => null,
      'other_delivery_first' => TrackingReason.otherDeliveryFirst,
      'stale' => TrackingReason.stale,
      _ => TrackingReason.none,
    };
    // Con un motivo la posizione non si usa mai; senza motivo serve una posizione valida.
    final rider = reason == null ? RiderFix.tryParse(json['rider']) : null;
    if (reason == null && rider == null) reason = TrackingReason.none;
    return Tracking(
      orderId: json['order_id'] as String? ?? '',
      status: OrderStatus.parse(json['status']),
      promisedTime: DateTime.tryParse(json['promised_time'] as String? ?? '')?.toUtc(),
      dest: TrackPoint.tryParse(json['dest']),
      rider: rider,
      reason: reason,
    );
  }
}

/// Oltre questo intervallo la posizione ricevuta si segnala come vecchia (piano E1).
const riderStaleAfter = Duration(minutes: 2);

/// Testo del riquadro del tracciamento: titolo e, se serve, una riga in più.
class TrackingNotice {
  const TrackingNotice(this.title, [this.detail]);

  final String title;
  final String? detail;
}

TrackingNotice trackingNotice(Tracking t, DateTime now) {
  switch (t.reason) {
    case TrackingReason.otherDeliveryFirst:
      return const TrackingNotice(
        "Il rider ha un'altra consegna prima della tua",
        'Vedrai dove si trova quando starà venendo da te.',
      );
    case TrackingReason.stale:
      return const TrackingNotice('Posizione non aggiornata', 'Il rider è in viaggio verso di te.');
    case TrackingReason.none:
      return const TrackingNotice('Il rider è partito: la posizione apparirà a breve');
    case null:
      final rider = t.rider!;
      final age = now.toUtc().difference(rider.recordedAt);
      if (age > riderStaleAfter) {
        final minutes = age.inMinutes;
        return TrackingNotice(
          'Il rider è in viaggio verso di te',
          'Posizione non aggiornata da $minutes ${minutes == 1 ? 'minuto' : 'minuti'}',
        );
      }
      return TrackingNotice(
        'Il rider è in viaggio verso di te',
        'Ultimo aggiornamento alle ${formatRomeHm(rider.recordedAt)}',
      );
  }
}
