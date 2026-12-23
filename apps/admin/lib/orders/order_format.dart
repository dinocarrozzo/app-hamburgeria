import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'order_models.dart';

/// Orologio del dispositivo (ora locale), iniettabile nei test.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

String _two(int n) => n.toString().padLeft(2, '0');

/// `€12,50` (virgola decimale, nessun separatore delle migliaia).
String formatEuro(int cents) {
  final sign = cents < 0 ? '-' : '';
  final abs = cents.abs();
  return '$sign€${abs ~/ 100},${_two(abs % 100)}';
}

/// `HH:mm` nell'ora locale del dispositivo.
String formatHm(DateTime t) {
  final l = t.toLocal();
  return '${_two(l.hour)}:${_two(l.minute)}';
}

/// `dd/MM HH:mm` nell'ora locale del dispositivo.
String formatDayHm(DateTime t) {
  final l = t.toLocal();
  return '${_two(l.day)}/${_two(l.month)} ${formatHm(l)}';
}

bool isSameLocalDay(DateTime a, DateTime b) {
  final x = a.toLocal();
  final y = b.toLocal();
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

/// `HH:mm` se è oggi, altrimenti `dd/MM HH:mm`.
String formatWhen(DateTime t, DateTime now) =>
    isSameLocalDay(t, now) ? formatHm(t) : formatDayHm(t);

/// Riga dell'orario sulla carta dell'ordine.
String timeLine(Order o, DateTime now) {
  final promised = o.promisedTime;
  if (o.timeMode == TimeMode.asap) {
    final opens = o.opensAt;
    final wish = opens == null ? 'Prima possibile' : 'Appena aprite (${formatWhen(opens, now)})';
    return promised == null ? '$wish — da indicare' : '$wish — promesso ${formatWhen(promised, now)}';
  }
  final requested = o.requestedTime;
  if (requested == null) {
    return promised == null ? 'Orario non indicato' : 'Promesso ${formatWhen(promised, now)}';
  }
  final base = 'Richiesto ${formatWhen(requested, now)}';
  if (promised == null || promised.isAtSameMomentAs(requested)) return base;
  return '$base — promesso ${formatWhen(promised, now)}';
}

/// Orario di riferimento per l'ordinamento: promesso, poi richiesto, poi creazione.
DateTime effectiveTime(Order o) => o.promisedTime ?? o.requestedTime ?? o.createdAt;

bool isAwaitingTime(Order o) => o.timeMode == TimeMode.asap && o.status == OrderStatus.nuovo;

/// Ordini `asap` in stato `nuovo` in cima (prima i più vecchi), poi per orario effettivo.
List<Order> sortOrders(Iterable<Order> orders) {
  final list = orders.toList();
  list.sort((a, b) {
    final pa = isAwaitingTime(a);
    final pb = isAwaitingTime(b);
    if (pa != pb) return pa ? -1 : 1;
    final byTime = effectiveTime(a).compareTo(effectiveTime(b));
    if (byTime != 0) return byTime;
    final byCreated = a.createdAt.compareTo(b.createdAt);
    return byCreated != 0 ? byCreated : a.id.compareTo(b.id);
  });
  return list;
}

enum OrderGroup {
  nuovi('Nuovi'),
  inCorso('In corso'),
  chiusi('Chiusi');

  const OrderGroup(this.label);
  final String label;
}

OrderGroup groupOf(OrderStatus s) => switch (s) {
      OrderStatus.nuovo => OrderGroup.nuovi,
      OrderStatus.accettato ||
      OrderStatus.inPreparazione ||
      OrderStatus.pronto ||
      OrderStatus.inConsegna =>
        OrderGroup.inCorso,
      OrderStatus.completato || OrderStatus.annullato => OrderGroup.chiusi,
    };

/// Etichetta dello stato sulla carta (maiuscolo, distinta dai pulsanti).
String statusBadge(OrderStatus s) => switch (s) {
      OrderStatus.nuovo => 'NUOVO',
      OrderStatus.accettato => 'ACCETTATO',
      OrderStatus.inPreparazione => 'IN PREPARAZIONE',
      OrderStatus.pronto => 'PRONTO',
      OrderStatus.inConsegna => 'IN CONSEGNA',
      OrderStatus.completato => 'COMPLETATO',
      OrderStatus.annullato => 'ANNULLATO',
    };

String typeLabel(OrderType t) => t == OrderType.delivery ? 'Consegna' : 'Asporto';

/// `2× Bacon Burger`, oppure `PREMIO: Bacon Burger` per i premi fedeltà.
String itemTitle(OrderItem i) {
  final qty = i.quantity == 1 ? '' : '${i.quantity}× ';
  return i.isReward ? 'PREMIO: $qty${i.productName}' : '${i.quantity}× ${i.productName}';
}

/// `SENZA cipolla, salsa BBQ`, null se non è stato tolto nulla.
String? removedText(OrderItem i) =>
    i.removedIngredients.isEmpty ? null : 'SENZA ${i.removedIngredients.join(', ')}';

/// `CON uovo (+€1,00), bacon extra (+€1,50)`, null senza aggiunte.
String? addonsText(OrderItem i) {
  if (i.addons.isEmpty) return null;
  final parts = [
    for (final a in i.addons) a.priceCents > 0 ? '${a.name} (+${formatEuro(a.priceCents)})' : a.name,
  ];
  return 'CON ${parts.join(', ')}';
}

/// `Da pagare alla consegna: €14,50` / `Da pagare al ritiro: €12,50`.
String paymentLine(Order o) =>
    '${o.type == OrderType.delivery ? 'Da pagare alla consegna' : 'Da pagare al ritiro'}: '
    '${formatEuro(o.totalCents)}';
