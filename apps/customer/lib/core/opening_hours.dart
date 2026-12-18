/// Orari di una sede (`locations.opening_hours` e `delivery_hours`): chiavi `mon..sun`,
/// ogni giorno un elenco di fasce `["HH:MM","HH:MM"]` semiaperte (inizio incluso, fine
/// esclusa), `"24:00"` come fine del giorno. La fascia dopo mezzanotte sta nel giorno di
/// calendario in cui cade (Lequile: `"mon":[["00:00","00:30"],["18:00","24:00"]]`).
/// Tutto si calcola nell'ora di Roma, come `opening_hours_contains` (0003).
library;

import 'rome_time.dart';

const weekDayKeys = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

const weekDayNames = ['lunedì', 'martedì', 'mercoledì', 'giovedì', 'venerdì', 'sabato', 'domenica'];

const _endOfDay = 24 * 60;

final _hm = RegExp(r'^([01][0-9]|2[0-3]):([0-5][0-9])$');

/// Minuti dalla mezzanotte; `"24:00"` = 1440 (ammesso ovunque, come il cast `::time` di
/// Postgres). Formato non valido -> [FormatException].
int _minutes(Object? value) {
  if (value == '24:00') return _endOfDay;
  final m = value is String ? _hm.firstMatch(value) : null;
  if (m == null) throw FormatException('Orario non valido: $value');
  return int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!);
}

/// Fasce del giorno [key] come coppie di minuti. Dati non validi -> [FormatException].
List<(int, int)> _slots(Map<String, dynamic> hours, String key) {
  final day = hours[key];
  if (day == null) return const [];
  if (day is! List) throw const FormatException('Giorno non valido');
  return [
    for (final slot in day)
      if (slot is List && slot.length == 2)
        (_minutes(slot[0]), _minutes(slot[1]))
      else
        throw const FormatException('Fascia non valida'),
  ];
}

/// Fasce (minuti dalla mezzanotte, fine esclusa) del giorno [key] ordinate per inizio;
/// null con dati non validi o senza orario (Blocco D: testo delle fasce di consegna).
List<(int, int)>? daySlotMinutes(Map<String, dynamic>? hours, String key) {
  if (hours == null) return null;
  try {
    return [..._slots(hours, key)]..sort((a, b) => a.$1.compareTo(b.$1));
  } on FormatException {
    return null;
  }
}

/// `HH:MM` da minuti dalla mezzanotte (1440 -> `24:00`).
String minutesText(int minutes) => minutes == _endOfDay ? '24:00' : _hmText(minutes);

/// La sede è aperta all'istante [instant]? Stessa semantica di `opening_hours_contains`:
/// giorno assente o non elenco = chiuso, fascia che finisce adesso = chiusa. Come in SQL
/// una fascia senza inizio o fine (non elenco, troppo corta, valori null) si salta, mentre
/// un orario scritto male rende tutto chiuso (il cast `::time` fallisce). Con il vincolo
/// `opening_hours_valid` i dati malformati non arrivano comunque al client.
bool isOpenAt(Map<String, dynamic>? hours, DateTime instant) {
  if (hours == null) return false;
  final r = toRome(instant);
  final day = hours[weekDayKeys[r.weekday - 1]];
  if (day is! List) return false;
  final tod = r.hour * 60 + r.minute;
  try {
    for (final slot in day) {
      if (slot is! List) continue;
      final start = slot.isNotEmpty ? slot[0] : null;
      final end = slot.length > 1 ? slot[1] : null;
      if (start == null || end == null) continue;
      if (tod >= _minutes(start) && tod < _minutes(end)) return true;
    }
  } on FormatException {
    return false;
  }
  return false;
}

/// Data di calendario (anno, mese, giorno) di Roma spostata di [days] giorni.
(int, int, int) _romeDate(DateTime instant, int days) {
  final r = toRome(instant);
  final d = DateTime.utc(r.year, r.month, r.day + days);
  return (d.year, d.month, d.day);
}

DateTime _at((int, int, int) date, int minutes) =>
    romeWallClock(date.$1, date.$2, date.$3, minutes ~/ 60, minutes % 60);

/// Prossima apertura dopo [now] (sede chiusa adesso), entro 8 giorni; null se non apre mai.
DateTime? nextOpening(Map<String, dynamic>? hours, DateTime now) {
  if (hours == null) return null;
  DateTime? best;
  try {
    for (var d = 0; d <= 8; d++) {
      final date = _romeDate(now, d);
      final key = weekDayKeys[DateTime.utc(date.$1, date.$2, date.$3).weekday - 1];
      for (final (start, _) in _slots(hours, key)) {
        if (start >= _endOfDay) continue;
        final at = _at(date, start);
        if (!at.isAfter(now) || !isOpenAt(hours, at)) continue;
        if (best == null || at.isBefore(best)) best = at;
      }
      if (best != null) return best;
    }
  } on FormatException {
    return null;
  }
  return best;
}

/// Istante di chiusura del periodo di apertura in corso a [now], seguendo le fasce
/// contigue anche oltre la mezzanotte (18:00–24:00 + 00:00–00:30 -> 00:30). Null se
/// adesso è chiuso o se non chiude mai nei prossimi 8 giorni.
DateTime? closingTime(Map<String, dynamic>? hours, DateTime now) {
  if (hours == null || !isOpenAt(hours, now)) return null;
  var at = now;
  try {
    for (var i = 0; i < 16; i++) {
      final r = toRome(at);
      final tod = r.hour * 60 + r.minute;
      final slots = _slots(hours, weekDayKeys[r.weekday - 1]);
      final current = slots.where((s) => tod >= s.$1 && tod < s.$2).toList();
      if (current.isEmpty) return at;
      final end = current.map((s) => s.$2).reduce((a, b) => a > b ? a : b);
      final next = end >= _endOfDay ? _at(_romeDate(at, 1), 0) : _at(_romeDate(at, 0), end);
      if (!next.isAfter(at)) return next;
      if (!isOpenAt(hours, next)) return next;
      at = next;
    }
  } on FormatException {
    return null;
  }
  return null;
}

String _hmText(int minutes) {
  final m = minutes % _endOfDay;
  return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
}

/// Orario settimanale da mostrare, dal lunedì: per ogni giorno le fasce come testo, con
/// la coda dopo mezzanotte unita alla sera prima («18:00–00:30») e tolta dal giorno dopo.
/// Elenco vuoto = chiuso. Dati non validi -> null.
List<(String, List<String>)>? weeklySchedule(Map<String, dynamic>? hours) {
  if (hours == null) return null;
  try {
    final all = [
      for (final k in weekDayKeys) [..._slots(hours, k)]..sort((a, b) => a.$1.compareTo(b.$1)),
    ];
    // Coda breve dopo mezzanotte (inizia alle 00:00 e non dura tutto il giorno).
    (int, int)? tail(int day) {
      for (final s in all[day % 7]) {
        if (s.$1 == 0 && s.$2 < _endOfDay) return s;
      }
      return null;
    }

    bool endsAtMidnight(int day) => all[(day + 7) % 7].any((s) => s.$2 == _endOfDay && s.$1 > 0);

    return [
      for (var i = 0; i < 7; i++)
        (
          weekDayNames[i],
          [
            for (final s in all[i])
              if (!(s.$1 == 0 && s.$2 < _endOfDay && endsAtMidnight(i - 1)))
                s.$2 == _endOfDay && s.$1 > 0 && tail(i + 1) != null
                    ? '${_hmText(s.$1)}–${_hmText(tail(i + 1)!.$2)}'
                    : '${_hmText(s.$1)}–${s.$2 == _endOfDay ? '24:00' : _hmText(s.$2)}',
          ],
        ),
    ];
  } on FormatException {
    return null;
  }
}
