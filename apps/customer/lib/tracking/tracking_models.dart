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

/// Tracciamento di un ordine in consegna come lo restituisce `my_order_tracking` (0019, campo
/// `reason` di decisions §20.1). **Nessuna coordinata** (decisions §30): del rider si legge
/// soltanto l'istante dell'ultimo aggiornamento; la destinazione, la latitudine e la longitudine
/// non entrano mai nel modello, quindi non si possono mostrare né conservare (un test lo verifica
/// sul sorgente). Nessun identificativo del rider: il server non lo manda e il modello non lo
/// leggerebbe comunque.
class Tracking {
  const Tracking({
    required this.orderId,
    required this.status,
    this.promisedTime,
    this.lastUpdate,
    this.reason = TrackingReason.none,
  });

  final String orderId;
  final OrderStatus status;
  final DateTime? promisedTime;

  /// Istante dell'ultimo aggiornamento del rider: c'è solo con [reason] null.
  final DateTime? lastUpdate;
  final TrackingReason? reason;

  factory Tracking.fromJson(Map<String, dynamic> json) {
    final rawReason = json['reason'];
    TrackingReason? reason = switch (rawReason) {
      null => null,
      'other_delivery_first' => TrackingReason.otherDeliveryFirst,
      'stale' => TrackingReason.stale,
      _ => TrackingReason.none,
    };
    // Con un motivo non si usa nulla della posizione; senza motivo serve l'ora dell'ultimo
    // aggiornamento (le coordinate non si leggono).
    DateTime? lastUpdate;
    if (reason == null) {
      final rider = json['rider'];
      if (rider is Map && rider['recorded_at'] is String) {
        lastUpdate = DateTime.tryParse(rider['recorded_at'] as String)?.toUtc();
      }
      if (lastUpdate == null) reason = TrackingReason.none;
    }
    return Tracking(
      orderId: json['order_id'] as String? ?? '',
      status: OrderStatus.parse(json['status']),
      promisedTime: DateTime.tryParse(json['promised_time'] as String? ?? '')?.toUtc(),
      lastUpdate: lastUpdate,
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
      final updated = t.lastUpdate!;
      final age = now.toUtc().difference(updated);
      if (age > riderStaleAfter) {
        final minutes = age.inMinutes;
        return TrackingNotice(
          'Il rider è in viaggio verso di te',
          'Posizione non aggiornata da $minutes ${minutes == 1 ? 'minuto' : 'minuti'}',
        );
      }
      return TrackingNotice(
        'Il rider è in viaggio verso di te',
        'Ultimo aggiornamento alle ${formatRomeHm(updated)}',
      );
  }
}
