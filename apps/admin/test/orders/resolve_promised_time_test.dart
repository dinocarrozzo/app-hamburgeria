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

    test('con TZ=Europe/Rome reale gli stessi casi valgono per resolvePromisedTime', () {
      if (!isRomeTz) return; // eseguito anche con `TZ=Europe/Rome flutter test`
      expect(resolvePromisedTime(DateTime(2026, 3, 28, 22, 0), t(5, 0)),
          DateTime(2026, 3, 29, 5, 0));
      expect(resolvePromisedTime(DateTime(2026, 3, 28, 22, 0), t(5, 1)), isNull);
      expect(resolvePromisedTime(DateTime(2026, 10, 24, 22, 0), t(3, 0)),
          DateTime(2026, 10, 25, 3, 0));
      expect(resolvePromisedTime(DateTime(2026, 10, 24, 22, 0), t(4, 0)), isNull);
    });
  });
}
