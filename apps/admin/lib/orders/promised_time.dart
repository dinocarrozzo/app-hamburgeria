import 'package:material_ui/material_ui.dart';

import 'order_format.dart';

/// Un orario scelto prima di "adesso" vale per domani solo se cade entro
/// queste ore da adesso (es. alle 23:50 si può promettere 00:20). Regola per gli
/// ordini "prima possibile"; i programmati usano un giorno esplicito.
const maxRolloverHours = 6;

/// Limite di un orario con giorno esplicito (gli ordini si programmano fino a 7 giorni).
const maxScheduleDays = 8;

const futureTimeMessage = 'L\'orario deve essere futuro';

/// Interpreta l'orario scelto (ora locale) rispetto ad [now].
///
/// Senza [day] (ordini `asap`): oggi se è più tardi di adesso; altrimenti domani
/// se dista al massimo [maxRolloverHours] ore; altrimenti null.
/// Con [day] (data del calendario locale; contano solo anno/mese/giorno; ordini
/// programmati): quel giorno a quell'ora, valido solo se dopo adesso e non oltre
/// adesso + [maxScheduleDays] giorni; nessun passaggio di giorno.
/// Le distanze sono durate reali (corrette nei giorni del cambio d'ora).
DateTime? resolvePromisedTime(DateTime now, TimeOfDay picked, {DateTime? day}) =>
    resolvePromisedTimeIn(
      now,
      picked,
      dateOf: (t) {
        final l = t.toLocal();
        return (year: l.year, month: l.month, day: l.day);
      },
      at: (y, mo, d, h, mi) => DateTime(y, mo, d, h, mi),
      day: day == null ? null : (year: day.year, month: day.month, day: day.day),
    );

/// Come [resolvePromisedTime] con il calendario locale iniettato ([dateOf]: data
/// del calendario di un istante; [at]: istante di una data e ora del calendario).
@visibleForTesting
DateTime? resolvePromisedTimeIn(
  DateTime now,
  TimeOfDay picked, {
  required ({int year, int month, int day}) Function(DateTime instant) dateOf,
  required DateTime Function(int year, int month, int day, int hour, int minute) at,
  ({int year, int month, int day})? day,
}) {
  if (day != null) {
    final candidate = at(day.year, day.month, day.day, picked.hour, picked.minute);
    if (!candidate.isAfter(now)) return null;
    if (candidate.difference(now) > const Duration(days: maxScheduleDays)) return null;
    return candidate;
  }
  final d = dateOf(now);
  final today = at(d.year, d.month, d.day, picked.hour, picked.minute);
  if (today.isAfter(now)) return today;
  final tomorrow = at(d.year, d.month, d.day + 1, picked.hour, picked.minute);
  final ahead = tomorrow.difference(now);
  if (ahead > Duration.zero && ahead <= const Duration(hours: maxRolloverHours)) {
    return tomorrow;
  }
  return null;
}

TimeOfDay timeOfLocal(DateTime t) {
  final l = t.toLocal();
  return TimeOfDay(hour: l.hour, minute: l.minute);
}

/// Data del calendario locale di un istante (a mezzogiorno: mai ambigua).
DateTime localDateOf(DateTime t) {
  final l = t.toLocal();
  return DateTime(l.year, l.month, l.day, 12);
}

DateTime tomorrowOf(DateTime now) {
  final l = now.toLocal();
  return DateTime(l.year, l.month, l.day + 1, 12);
}

String twoDigits(int n) => n.toString().padLeft(2, '0');

/// `Pronto alle 14:30`, `Pronto domani alle 00:20 (22/10 00:20)` oppure
/// `Pronto il 24/10 alle 20:00`: la data compare sempre quando non è oggi.
String readyLabel(DateTime chosen, DateTime now) {
  if (isSameLocalDay(chosen, now)) return 'Pronto alle ${formatHm(chosen)}';
  if (isSameLocalDay(chosen, tomorrowOf(now))) {
    return 'Pronto domani alle ${formatHm(chosen)} (${formatDayHm(chosen)})';
  }
  final l = chosen.toLocal();
  return 'Pronto il ${twoDigits(l.day)}/${twoDigits(l.month)} alle ${formatHm(chosen)}';
}

const _weekdays = ['lun', 'mar', 'mer', 'gio', 'ven', 'sab', 'dom'];

/// `Oggi`, `Domani`, poi `gio 10/12`.
String dayChipLabel(DateTime day, DateTime now) {
  if (isSameLocalDay(day, now)) return 'Oggi';
  if (isSameLocalDay(day, tomorrowOf(now))) return 'Domani';
  return '${_weekdays[day.weekday - 1]} ${twoDigits(day.day)}/${twoDigits(day.month)}';
}

