import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Ora di Roma (piano D14): l'app calcola e mostra orari SEMPRE in Europe/Rome con il
/// pacchetto `timezone`, mai con il fuso del telefono (il cliente può essere altrove).
/// Il database dei fusi è incluso nel codice (dati degli ultimi 10 anni) e si carica alla
/// prima richiesta, quindi funziona uguale nei test, sul web e sui telefoni.
tz.Location? _rome;

tz.Location get romeLocation {
  final cached = _rome;
  if (cached != null) return cached;
  tzdata.initializeTimeZones();
  return _rome = tz.getLocation('Europe/Rome');
}

/// L'istante [instant] (qualsiasi fuso) espresso nell'ora di Roma.
tz.TZDateTime toRome(DateTime instant) => tz.TZDateTime.from(instant, romeLocation);

/// Istante UTC di un'ora di Roma (giorno di calendario + ore e minuti). Un'ora che non
/// esiste (cambio all'ora legale) viene normalizzata dal pacchetto.
DateTime romeWallClock(int year, int month, int day, [int hour = 0, int minute = 0]) =>
    tz.TZDateTime(romeLocation, year, month, day, hour, minute).toUtc();

String _two(int n) => n.toString().padLeft(2, '0');

/// `20:15` nell'ora di Roma.
String formatRomeHm(DateTime instant) {
  final r = toRome(instant);
  return '${_two(r.hour)}:${_two(r.minute)}';
}

/// `20:15:07` nell'ora di Roma.
String formatRomeHms(DateTime instant) {
  final r = toRome(instant);
  return '${_two(r.hour)}:${_two(r.minute)}:${_two(r.second)}';
}

/// `12/12/2026` nell'ora di Roma.
String formatRomeDate(DateTime instant) {
  final r = toRome(instant);
  return '${_two(r.day)}/${_two(r.month)}/${r.year}';
}

/// `12/12` nell'ora di Roma.
String formatRomeDayMonth(DateTime instant) {
  final r = toRome(instant);
  return '${_two(r.day)}/${_two(r.month)}';
}

/// Orologio dell'app (istante UTC), sostituibile nei test.
final clockProvider = Provider<DateTime Function()>((ref) => () => DateTime.now().toUtc());
