import 'package:admin/orders/accept_order_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

TimeOfDay t(int h, int m) => TimeOfDay(hour: h, minute: m);

/// Vero solo se il fuso del processo è quello italiano (es. `TZ=Europe/Rome`).
bool get isRomeTz =>
    DateTime(2026, 1, 15).timeZoneOffset == const Duration(hours: 1) &&
    DateTime(2026, 7, 15).timeZoneOffset == const Duration(hours: 2);

/// Proprietà valide in ogni fuso: risultato futuro, entro 6 ore se domani, ora scelta.
void checkInvariants(DateTime now, TimeOfDay picked) {
  final r = resolvePromisedTime(now, picked);
  if (r == null) return;
  expect(r.isAfter(now), isTrue);
  final sameDay = r.year == now.year && r.month == now.month && r.day == now.day;
  if (!sameDay) {
    expect(r.difference(now) <= const Duration(hours: maxRolloverHours), isTrue);
  }
}

void main() {
  test('maxRolloverHours = 6', () => expect(maxRolloverHours, 6));

  test('orario più tardi oggi -> oggi', () {
    expect(resolvePromisedTime(DateTime(2026, 12, 8, 14, 0), t(14, 30)),
        DateTime(2026, 12, 8, 14, 30));
    expect(resolvePromisedTime(DateTime(2026, 12, 8, 14, 0, 30), t(14, 1)),
        DateTime(2026, 12, 8, 14, 1));
  });

  test('uguale ad adesso o poco prima -> non valido', () {
    expect(resolvePromisedTime(DateTime(2026, 12, 8, 14, 0), t(14, 0)), isNull);
    expect(resolvePromisedTime(DateTime(2026, 12, 8, 14, 0, 30), t(14, 0)), isNull);
    expect(resolvePromisedTime(DateTime(2026, 12, 8, 15, 0), t(14, 0)), isNull);
  });

  test('dopo mezzanotte entro 6 ore -> domani; limite esatto incluso', () {
    final now = DateTime(2026, 12, 8, 23, 50);
    expect(resolvePromisedTime(now, t(0, 20)), DateTime(2026, 12, 9, 0, 20));
    expect(resolvePromisedTime(now, t(5, 50)), DateTime(2026, 12, 9, 5, 50));
    expect(resolvePromisedTime(now, t(5, 51)), isNull);
    // 6 h esatte anche nel pomeriggio (domani alle 14:00 è troppo lontano).
    expect(resolvePromisedTime(DateTime(2026, 12, 8, 20, 0), t(2, 0)), DateTime(2026, 12, 9, 2, 0));
    expect(resolvePromisedTime(DateTime(2026, 12, 8, 20, 0), t(2, 1)), isNull);
  });

  test('fine mese e fine anno', () {
    expect(resolvePromisedTime(DateTime(2026, 11, 30, 23, 30), t(0, 15)),
        DateTime(2026, 12, 1, 0, 15));
    expect(resolvePromisedTime(DateTime(2026, 12, 31, 23, 45), t(0, 5)),
        DateTime(2027, 1, 1, 0, 5));
    expect(resolvePromisedTime(DateTime(2027, 2, 28, 22, 0), t(1, 0)), DateTime(2027, 3, 1, 1, 0));
  });

  group('giorni del cambio d\'ora (confronto per durata reale)', () {
    test('invarianti in qualunque fuso', () {
      for (final now in [
        DateTime(2026, 3, 28, 22, 0),
        DateTime(2026, 3, 28, 23, 30),
        DateTime(2026, 10, 24, 22, 0),
        DateTime(2026, 10, 24, 23, 30),
        DateTime(2026, 3, 29, 1, 30),
        DateTime(2026, 10, 25, 1, 30),
      ]) {
        for (var h = 0; h < 24; h++) {
          for (final m in [0, 29, 30, 59]) {
            checkInvariants(now, t(h, m));
          }
        }
      }
    });

    // Fuso italiano simulato (istanti reali): ora legale dall'ultima domenica di
    // marzo alle 01:00 UTC all'ultima domenica di ottobre alle 01:00 UTC.
    Duration romeOffset(DateTime utc) {
      DateTime lastSunday(int y, int m) {
        var d = DateTime.utc(y, m + 1, 0);
        while (d.weekday != DateTime.sunday) {
          d = d.subtract(const Duration(days: 1));
        }
        return DateTime.utc(d.year, d.month, d.day, 1);
      }

      final summer = !utc.isBefore(lastSunday(utc.year, 3)) &&
          utc.isBefore(lastSunday(utc.year, 10));
      return Duration(hours: summer ? 2 : 1);
    }

    ({int year, int month, int day}) romeDate(DateTime instant) {
      final wall = instant.toUtc().add(romeOffset(instant.toUtc()));
      return (year: wall.year, month: wall.month, day: wall.day);
    }

    DateTime romeAt(int y, int mo, int d, int h, int mi) {
      // Come il costruttore locale di Dart: normalizza la data, poi sceglie l'offset.
      final wall = DateTime.utc(y, mo, d, h, mi);
      final guess = wall.subtract(const Duration(hours: 1));
      final off = romeOffset(guess);
      final candidate = wall.subtract(off);
      return romeOffset(candidate) == off ? candidate : wall.subtract(romeOffset(candidate));
    }

    DateTime rome(int y, int mo, int d, int h, int mi) => romeAt(y, mo, d, h, mi);
    DateTime? resolveRome(DateTime now, TimeOfDay p) =>
        resolvePromisedTimeIn(now, p, dateOf: romeDate, at: romeAt);

    test('Europe/Rome simulato: 29/03 (si perde un\'ora)', () {
      final now = rome(2026, 3, 28, 22, 0);
      // 04:00 di orologio = 5 ore reali: valido.
      expect(resolveRome(now, t(4, 0)), rome(2026, 3, 29, 4, 0));
      // 05:00 di orologio = 6 ore reali: valido (limite).
      expect(resolveRome(now, t(5, 0)), rome(2026, 3, 29, 5, 0));
      expect(rome(2026, 3, 29, 5, 0).difference(now), const Duration(hours: 6));
      // 05:01 = 6 h 01 reali: non valido.
      expect(resolveRome(now, t(5, 1)), isNull);
    });

    test('Europe/Rome simulato: 25/10 (si guadagna un\'ora)', () {
      final now = rome(2026, 10, 24, 22, 0);
      // 03:00 di orologio = 6 ore reali: valido.
      expect(resolveRome(now, t(3, 0)), rome(2026, 10, 25, 3, 0));
      expect(rome(2026, 10, 25, 3, 0).difference(now), const Duration(hours: 6));
      // 04:00 di orologio = 7 ore reali: non valido anche se sono 6 ore "di orologio".
      expect(resolveRome(now, t(4, 0)), isNull);
      // Oggi stesso dopo il cambio: 23:30 -> 00:30 è "domani" ma 1 ora reale.
      expect(resolveRome(rome(2026, 10, 24, 23, 30), t(0, 30)), rome(2026, 10, 25, 0, 30));
    });

    DateTime? resolveRomeDay(DateTime now, TimeOfDay p, int y, int m, int d) =>
        resolvePromisedTimeIn(now, p,
            dateOf: romeDate, at: romeAt, day: (year: y, month: m, day: d));

    test('giorno esplicito attraverso il cambio d\'ora: stessa ora di orologio, durata reale',
        () {
      // 28/03 10:00 -> 29/03 10:00 di orologio = 23 ore reali.
      final march = rome(2026, 3, 28, 10, 0);
      final r1 = resolveRomeDay(march, t(10, 0), 2026, 3, 29);
      expect(r1, rome(2026, 3, 29, 10, 0));
      expect(r1!.difference(march), const Duration(hours: 23));
      // 24/10 10:00 -> 25/10 10:00 di orologio = 25 ore reali.
      final october = rome(2026, 10, 24, 10, 0);
      final r2 = resolveRomeDay(october, t(10, 0), 2026, 10, 25);
      expect(r2, rome(2026, 10, 25, 10, 0));
      expect(r2!.difference(october), const Duration(hours: 25));
      // Limite di 8 giorni misurato in durata reale: 20/03 10:00 -> 28/03 10:00 = 8 giorni.
      expect(resolveRomeDay(rome(2026, 3, 20, 10, 0), t(10, 0), 2026, 3, 28), isNotNull);
      // 21/03 10:00 -> 29/03 10:30 di orologio = 7 g 23 h 30 min reali: valido.
      expect(resolveRomeDay(rome(2026, 3, 21, 10, 0), t(10, 30), 2026, 3, 29), isNotNull);
      // 17/10 10:00 -> 25/10 09:30 di orologio = 8 g 0 h 30 min reali: oltre il limite.
      expect(resolveRomeDay(rome(2026, 10, 17, 10, 0), t(9, 30), 2026, 10, 25), isNull);
    });

    test('con TZ=Europe/Rome reale gli stessi casi valgono per resolvePromisedTime', () {
      if (!isRomeTz) return; // eseguito anche con `TZ=Europe/Rome flutter test`
      expect(resolvePromisedTime(DateTime(2026, 3, 28, 22, 0), t(5, 0)),
          DateTime(2026, 3, 29, 5, 0));
      expect(resolvePromisedTime(DateTime(2026, 3, 28, 22, 0), t(5, 1)), isNull);
      expect(resolvePromisedTime(DateTime(2026, 10, 24, 22, 0), t(3, 0)),
          DateTime(2026, 10, 25, 3, 0));
      expect(resolvePromisedTime(DateTime(2026, 10, 24, 22, 0), t(4, 0)), isNull);
      expect(
          resolvePromisedTime(DateTime(2026, 10, 24, 10, 0), t(10, 0), day: DateTime(2026, 10, 25))!
              .difference(DateTime(2026, 10, 24, 10, 0)),
          const Duration(hours: 25));
      expect(
          resolvePromisedTime(DateTime(2026, 3, 28, 10, 0), t(10, 0), day: DateTime(2026, 3, 29))!
              .difference(DateTime(2026, 3, 28, 10, 0)),
          const Duration(hours: 23));
    });
  });

  group('giorno esplicito (ordini programmati): nessun passaggio di giorno', () {
    final now = DateTime(2026, 12, 8, 10, 0);

    test('giorno futuro: data e ora di quel giorno', () {
      expect(resolvePromisedTime(now, t(20, 0), day: DateTime(2026, 12, 9)),
          DateTime(2026, 12, 9, 20, 0));
      // Anche un orario "prima di adesso" vale per quel giorno (nessun confronto con oggi).
      expect(resolvePromisedTime(now, t(8, 0), day: DateTime(2026, 12, 11)),
          DateTime(2026, 12, 11, 8, 0));
      // Solo i campi della data contano (ora del parametro ignorata).
      expect(resolvePromisedTime(now, t(20, 0), day: DateTime(2026, 12, 9, 23, 59)),
          DateTime(2026, 12, 9, 20, 0));
    });

    test('oggi: semplice controllo di futuro, senza passaggio a domani', () {
      expect(resolvePromisedTime(now, t(10, 30), day: DateTime(2026, 12, 8)),
          DateTime(2026, 12, 8, 10, 30));
      expect(resolvePromisedTime(now, t(10, 0), day: DateTime(2026, 12, 8)), isNull);
      expect(resolvePromisedTime(now, t(9, 59), day: DateTime(2026, 12, 8)), isNull);
      final lateNow = DateTime(2026, 12, 8, 23, 50);
      expect(resolvePromisedTime(lateNow, t(0, 20)), DateTime(2026, 12, 9, 0, 20)); // asap
      expect(resolvePromisedTime(lateNow, t(0, 20), day: DateTime(2026, 12, 8)), isNull);
    });

    test('giorno passato rifiutato', () {
      expect(resolvePromisedTime(now, t(20, 0), day: DateTime(2026, 12, 7)), isNull);
    });

    test('al massimo adesso + 8 giorni', () {
      expect(maxScheduleDays, 8);
      expect(resolvePromisedTime(now, t(10, 0), day: DateTime(2026, 12, 16)),
          DateTime(2026, 12, 16, 10, 0));
      expect(resolvePromisedTime(now, t(10, 1), day: DateTime(2026, 12, 16)), isNull);
      expect(resolvePromisedTime(now, t(0, 0), day: DateTime(2026, 12, 17)), isNull);
    });

    test('fine mese e fine anno', () {
      expect(resolvePromisedTime(DateTime(2026, 12, 30, 12, 0), t(19, 0), day: DateTime(2027, 1, 2)),
          DateTime(2027, 1, 2, 19, 0));
    });

    test('invarianti in qualunque fuso (anche cambio d\'ora)', () {
      for (final n in [DateTime(2026, 3, 27, 9, 0), DateTime(2026, 10, 23, 9, 0), now]) {
        for (var d = -1; d <= 9; d++) {
          final day = DateTime(n.year, n.month, n.day + d, 12);
          for (final h in [0, 9, 10, 12, 20, 23]) {
            final r = resolvePromisedTime(n, t(h, 0), day: day);
            if (r == null) continue;
            expect(r.isAfter(n), isTrue);
            expect(r.difference(n) <= const Duration(days: maxScheduleDays), isTrue);
            expect((r.year, r.month, r.day), (day.year, day.month, day.day));
          }
        }
      }
    });
  });
}
