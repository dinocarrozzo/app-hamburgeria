/// Stato di una sede da mostrare (piano C2), calcolato nell'ora di Roma. Funzione pura.
library;

import '../core/opening_hours.dart';
import '../core/rome_time.dart';
import 'menu_models.dart';

enum OrderingState {
  /// Si può ordinare, anche a locale chiuso: per la prossima apertura (decisions §54).
  available,

  /// `orders_supported` ma non `orders_enabled`: «Ordini sospesi».
  suspended,

  /// `orders_supported = false`: «Solo consultazione» (Lecce, D13).
  readOnly,
}

class LocationStatus {
  const LocationStatus({required this.open, required this.openLine, required this.ordering});

  final bool open;

  /// «Aperto ora · chiude alle 00:30», «Chiuso: apre alle 18:00», «Chiuso: apre domani
  /// alle 18:00», «Chiuso: apre lunedì alle 18:00», «Chiuso».
  final String openLine;
  final OrderingState ordering;

  bool get canOrder => ordering == OrderingState.available;

  /// Etichetta testuale dello stato degli ordini (mai solo un colore).
  String? get orderingBadge => switch (ordering) {
        OrderingState.available => null,
        OrderingState.suspended => 'Ordini sospesi',
        OrderingState.readOnly => 'Solo consultazione',
      };

  /// Spiegazione per il menu e la scheda prodotto.
  String? get orderingNotice => switch (ordering) {
        OrderingState.available => null,
        OrderingState.suspended => 'Gli ordini sono sospesi in questo momento',
        OrderingState.readOnly => 'Il menu di questa sede è solo da consultare',
      };
}

OrderingState orderingStateOf(Location location) {
  if (!location.ordersSupported) return OrderingState.readOnly;
  if (!location.ordersEnabled) return OrderingState.suspended;
  return OrderingState.available;
}

/// «oggi», «domani», «lunedì» per un istante futuro rispetto a [now] (calendario di Roma).
String _dayWord(DateTime at, DateTime now) {
  final a = toRome(at);
  final n = toRome(now);
  final days = DateTime.utc(a.year, a.month, a.day).difference(DateTime.utc(n.year, n.month, n.day)).inDays;
  if (days == 0) return '';
  if (days == 1) return 'domani ';
  return '${weekDayNames[a.weekday - 1]} ';
}

/// Nota degli ordini inviati a sede chiusa (testo del titolare, decisions §54): cassa e ordine.
const outsideHoursNote = "L'ordine verrà ricevuto e confermato in orario di apertura della sede";

/// «Apriamo alle 18:00», «Apriamo domani alle 18:00», «Apriamo lunedì alle 18:00».
String openingText(DateTime opensAt, DateTime now) =>
    'Apriamo ${_dayWord(opensAt, now)}alle ${formatRomeHm(opensAt)}';

LocationStatus locationStatus(Location location, DateTime now) {
  final open = isOpenAt(location.openingHours, now);
  String line;
  if (open) {
    final close = closingTime(location.openingHours, now);
    line = close == null ? 'Aperto ora' : 'Aperto ora · chiude alle ${formatRomeHm(close)}';
  } else {
    final next = nextOpening(location.openingHours, now);
    line = next == null ? 'Chiuso' : 'Chiuso: apre ${_dayWord(next, now)}alle ${formatRomeHm(next)}';
  }
  return LocationStatus(open: open, openLine: line, ordering: orderingStateOf(location));
}
