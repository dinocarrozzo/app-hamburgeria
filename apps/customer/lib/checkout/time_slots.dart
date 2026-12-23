/// Orari dell'ordine (piano D1/D14, decisions §21.1): fasce di 15 minuti calcolate
/// SEMPRE nell'ora di Roma, con le stesse regole di `place_order`:
/// - programmato: almeno adesso + `min_lead_minutes`, al massimo adesso + 7 giorni, dentro
///   l'orario di apertura; per la consegna anche dentro `delivery_hours` (orario di ARRIVO);
/// - «prima possibile»: sede aperta adesso; per la consegna anche l'arrivo stimato (adesso +
///   `min_lead_minutes`) dentro `delivery_hours`;
/// - sede chiusa adesso (ordine fuori orario, 0032): solo un orario del prossimo periodo di
///   apertura ([OpeningWindow]), almeno `min_lead_minutes` dopo l'apertura, oppure «appena
///   aprite» ([atOpeningAvailable]).
/// `delivery_hours` null = nessun limite oltre all'orario di apertura (`delivery_arrival_ok`).
library;

import '../core/opening_hours.dart';
import '../core/rome_time.dart';
import '../menu/menu_models.dart';

enum OrderType {
  delivery('delivery'),
  pickup('pickup');

  const OrderType(this.wire);

  /// Valore di `p_type`.
  final String wire;
}

const _quarter = Duration(minutes: 15);

/// Primo quarto d'ora (:00, :15, :30, :45 di Roma, che per Roma coincidono con quelli UTC)
/// non prima di [t]. Si lavora al minuto pieno: un orario con secondi va al minuto dopo,
/// perché il server tronca l'orario richiesto al minuto e lo vuole ≥ adesso + anticipo.
DateTime ceilToQuarter(DateTime t) {
  final u = t.toUtc();
  var minute = DateTime.utc(u.year, u.month, u.day, u.hour, u.minute);
  if (minute.isBefore(u)) minute = minute.add(const Duration(minutes: 1));
  final rest = minute.minute % 15;
  return rest == 0 ? minute : minute.add(Duration(minutes: 15 - rest));
}

bool _arrivalOk(Location loc, DateTime arrival) =>
    loc.deliveryHours == null || isOpenAt(loc.deliveryHours, arrival);

/// Prossimo periodo di apertura di una sede chiusa: dall'apertura alla chiusura, anche oltre la
/// mezzanotte (`next_opening_window`, 0032).
class OpeningWindow {
  const OpeningWindow(this.opensAt, this.closesAt);

  final DateTime opensAt;

  /// Esclusa; null = nessuna chiusura nei prossimi giorni.
  final DateTime? closesAt;
}

/// Null se la sede è aperta adesso o non apre mai.
OpeningWindow? nextOpeningWindow(Location loc, DateTime nowUtc) {
  if (isOpenAt(loc.openingHours, nowUtc)) return null;
  final opens = nextOpening(loc.openingHours, nowUtc);
  return opens == null ? null : OpeningWindow(opens, closingTime(loc.openingHours, opens));
}

/// L'istante [t] è un orario programmabile per [type]? (stessa regola delle fasce)
bool slotAllowed(Location loc, OrderType type, DateTime t, DateTime nowUtc) =>
    _slotAllowed(loc, type, t, nowUtc, nextOpeningWindow(loc, nowUtc));

/// [window] = prossima apertura se la sede è chiusa adesso, altrimenti null.
bool _slotAllowed(Location loc, OrderType type, DateTime t, DateTime nowUtc, OpeningWindow? window) {
  final lead = Duration(minutes: loc.minLeadMinutes);
  if (window != null) {
    final closes = window.closesAt;
    if (t.isBefore(window.opensAt.add(lead)) || (closes != null && !t.isBefore(closes))) return false;
  }
  final earliest = nowUtc.add(lead);
  if (t.isBefore(earliest) || t.isAfter(nowUtc.add(const Duration(days: 7)))) return false;
  if (!isOpenAt(loc.openingHours, t)) return false;
  return type == OrderType.pickup || _arrivalOk(loc, t);
}

/// Margine oltre all'anticipo per la prima fascia offerta (revisione D, mn2): il cliente
/// impiega qualche minuto a confermare e l'orologio del telefono può essere un po' indietro;
/// senza margine la prima fascia sarebbe valida solo nel minuto in cui compare.
const slotSafetyMargin = Duration(minutes: 3);

/// Fasce da 15 minuti offerte per [type] (piano D1), in ordine: la prima almeno adesso +
/// anticipo + [margin]; ognuna rispetta [slotAllowed] (la regola del server).
List<DateTime> slots(Location loc, OrderType type, DateTime nowUtc, {Duration margin = slotSafetyMargin}) {
  final now = nowUtc.toUtc();
  final end = now.add(const Duration(days: 7));
  final out = <DateTime>[];
  final window = nextOpeningWindow(loc, now);
  final first = ceilToQuarter(now.add(Duration(minutes: loc.minLeadMinutes)).add(margin));
  for (var t = first; !t.isAfter(end); t = t.add(_quarter)) {
    if (_slotAllowed(loc, type, t, now, window)) out.add(t);
  }
  return out;
}

/// «Prima possibile» si può scegliere adesso?
bool asapAvailable(Location loc, OrderType type, DateTime nowUtc) {
  if (!isOpenAt(loc.openingHours, nowUtc)) return false;
  if (type == OrderType.pickup) return true;
  return _arrivalOk(loc, nowUtc.add(Duration(minutes: loc.minLeadMinutes)));
}

/// «Appena aprite» si può scegliere con la prossima apertura [window]? Per la consegna l'arrivo
/// stimato è apertura + anticipo (stessa regola di `place_order`).
bool atOpeningAvailable(Location loc, OrderType type, OpeningWindow? window) =>
    window != null &&
    (type == OrderType.pickup || _arrivalOk(loc, window.opensAt.add(Duration(minutes: loc.minLeadMinutes))));

/// Giorno di una fascia rispetto ad adesso: «Oggi», «Domani», «sab 19/12».
String dayLabel(DateTime slot, DateTime nowUtc) {
  final a = toRome(slot);
  final n = toRome(nowUtc);
  final days = DateTime.utc(a.year, a.month, a.day).difference(DateTime.utc(n.year, n.month, n.day)).inDays;
  if (days == 0) return 'Oggi';
  if (days == 1) return 'Domani';
  return '${_shortDays[a.weekday - 1]} ${formatRomeDayMonth(slot)}';
}

const _shortDays = ['lun', 'mar', 'mer', 'gio', 'ven', 'sab', 'dom'];

/// Testo di una fascia: «20:30»; dopo mezzanotte (prima delle 6 di Roma) dice anche di quale
/// notte si tratta, «00:15 · notte tra mer 16 e gio 17» (revisione D, mn3).
String slotText(DateTime slot) {
  final r = toRome(slot);
  final hm = formatRomeHm(slot);
  if (r.hour >= 6) return hm;
  final prev = DateTime.utc(r.year, r.month, r.day).subtract(const Duration(days: 1));
  return '$hm · notte tra ${_shortDays[prev.weekday - 1]} ${prev.day} e ${_shortDays[r.weekday - 1]} ${r.day}';
}

/// Fasce raggruppate per giorno (etichetta, fasce), nell'ordine.
List<(String, List<DateTime>)> groupByDay(List<DateTime> all, DateTime nowUtc) {
  final out = <(String, List<DateTime>)>[];
  for (final s in all) {
    final label = dayLabel(s, nowUtc);
    if (out.isNotEmpty && out.last.$1 == label) {
      out.last.$2.add(s);
    } else {
      out.add((label, [s]));
    }
  }
  return out;
}

/// Testo delle fasce di consegna di oggi (ora di Roma) con l'ultimo ordine a domicilio:
/// «Consegne dalle 19:30 alle 23:15 · per oggi ordina prima delle 22:45 (o prenota un
/// orario)». Alle 22:45 l'arrivo cadrebbe alle 23:15, fuori fascia: «prima delle», non
/// «entro le» (revisione D, mn4). Null senza `delivery_hours`; «Oggi niente consegne a
/// domicilio» con il giorno vuoto.
String? deliveryWindowText(Location loc, DateTime nowUtc) {
  final hours = loc.deliveryHours;
  if (hours == null) return null;
  final r = toRome(nowUtc);
  final day = daySlotMinutes(hours, weekDayKeys[r.weekday - 1]);
  if (day == null) return null;
  if (day.isEmpty) return 'Oggi niente consegne a domicilio';
  final parts = [for (final (s, e) in day) 'dalle ${minutesText(s)} alle ${minutesText(e)}'];
  final lastEnd = day.last.$2;
  final lastOrder = lastEnd - loc.minLeadMinutes;
  final tail = lastOrder >= 0 ? ' · per oggi ordina prima delle ${minutesText(lastOrder)} (o prenota un orario)' : '';
  return 'Consegne ${parts.join(' e ')}$tail';
}
