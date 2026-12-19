import '../core/money.dart';
import '../core/rome_time.dart';
import '../shift/shift_controller.dart' show formatDuration;
import 'available_models.dart';
import 'my_delivery_models.dart';

/// `Entro le 20:15` oppure `Prima possibile` (ora di Roma).
String dueLabel(DateTime? due) => due == null ? 'Prima possibile' : 'Entro le ${formatRomeHm(due)}';

/// `1 voce` / `3 voci`.
String itemsLabel(int n) => n == 1 ? '1 voce' : '$n voci';

/// `3 voci · 23,50 €`.
String itemsAndTotal(int items, int totalCents) => '${itemsLabel(items)} · ${formatEuro(totalCents)}';

/// `Pronta adesso`, `Pronta da 1 minuto`, `Pronta da 12 minuti`, `Pronta da 1 h 05 min`.
/// Senza `ready_at` (ordini precedenti alla 0024) nulla.
String? readyLabel(DateTime? readyAt, DateTime now) {
  if (readyAt == null) return null;
  final d = now.difference(readyAt);
  if (d.inMinutes < 1) return 'Pronta adesso';
  if (d.inMinutes == 1) return 'Pronta da 1 minuto';
  if (d.inMinutes < 60) return 'Pronta da ${d.inMinutes} minuti';
  return 'Pronta da ${formatDuration(d)}';
}

/// Testo letto dai lettori di schermo per una consegna libera.
String availableSpeech(AvailableDelivery d, DateTime now) => [
  d.customerName,
  d.address,
  dueLabel(d.dueAt),
  '${itemsLabel(d.itemsCount)}, ${euroSpeech(d.totalCents)}',
  ?readyLabel(d.readyAt, now),
].where((e) => e.isNotEmpty).join('. ');

String statusLabel(MyDelivery d) => switch (d.status) {
  DeliveryStatus.inConsegna => 'In corso',
  DeliveryStatus.completato => 'Consegnata',
  DeliveryStatus.annullato => 'Annullata',
  DeliveryStatus.other => 'Conclusa',
};

/// `Contanti`, `POS` o `Pagamento non indicato` (mai «contanti» per un valore mancante).
String paidWithLabel(String? paidWith) => switch (paidWith) {
  'cash' => 'Contanti',
  'pos' => 'POS',
  _ => 'Pagamento non indicato',
};
