/// Stato e orario dell'ordine in parole (piano D4). Mai solo un colore: il testo dice tutto.
library;

import '../core/rome_time.dart';
import 'orders_models.dart';

/// [waitingForOpening]: inviato a sede chiusa che non ha ancora aperto (0032).
String orderStatusText(OrderStatus status, {required bool isDelivery, bool waitingForOpening = false}) => switch (status) {
      OrderStatus.nuovo when waitingForOpening => "Ricevuto: in attesa dell'apertura",
      OrderStatus.nuovo => 'Ricevuto: in attesa di conferma',
      OrderStatus.accettato || OrderStatus.inPreparazione => 'Accettato, in lavorazione',
      OrderStatus.pronto => isDelivery ? 'Pronto, in attesa del rider' : 'Pronto da ritirare',
      OrderStatus.inConsegna => 'Consegnato al rider per la consegna',
      OrderStatus.completato => 'Completato',
      OrderStatus.annullato => 'Annullato',
      OrderStatus.sconosciuto => 'Stato in aggiornamento',
    };

/// Riga dell'orario: promesso se c'è, altrimenti richiesto o «prima possibile» in attesa.
String orderTimeText(CustomerOrder o, DateTime nowUtc) {
  String when(DateTime t) {
    final day = _dayPrefix(t, nowUtc);
    return '$day${formatRomeHm(t)}';
  }

  final promised = o.promisedTime;
  if (promised != null) {
    return o.isDelivery ? 'Consegna prevista: ${when(promised)}' : 'Ritiro previsto: ${when(promised)}';
  }
  if (o.status == OrderStatus.annullato || o.status == OrderStatus.completato) {
    final r = o.requestedTime;
    return r == null ? 'Prima possibile' : 'Orario richiesto: ${when(r)}';
  }
  final r = o.requestedTime;
  // «in attesa di conferma» solo finché il locale non l'ha accettato (revisione D, mn8).
  final tail = o.status == OrderStatus.nuovo ? ' — in attesa di conferma' : '';
  if (o.waitingForOpening(nowUtc) && (r == null || o.asap)) return 'Appena apriamo (${when(o.opensAt!)})$tail';
  if (r == null || o.asap) return 'Prima possibile$tail';
  return 'Orario richiesto: ${when(r)}$tail';
}

String _dayPrefix(DateTime t, DateTime nowUtc) {
  final a = toRome(t);
  final n = toRome(nowUtc);
  final days = DateTime.utc(a.year, a.month, a.day).difference(DateTime.utc(n.year, n.month, n.day)).inDays;
  if (days == 0) return '';
  if (days == 1) return 'domani ';
  return '${formatRomeDayMonth(t)} ';
}
