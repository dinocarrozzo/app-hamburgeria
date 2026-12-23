import 'package:customer/checkout/time_slots.dart';
import 'package:customer/core/opening_hours.dart';
import 'package:customer/core/rome_time.dart';
import 'package:customer/menu/menu_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/menu_fixtures.dart';

DateTime rome(int y, int m, int d, int h, int min, [int s = 0]) =>
    romeWallClock(y, m, d, h, min).add(Duration(seconds: s));

String hm(DateTime t) => formatRomeHm(t);

void main() {
  group('ceilToQuarter', () {
    test('al quarto successivo, al minuto pieno', () {
      expect(ceilToQuarter(DateTime.utc(2026, 12, 16, 20, 0, 30)), DateTime.utc(2026, 12, 16, 20, 15));
      expect(ceilToQuarter(DateTime.utc(2026, 12, 16, 20, 15)), DateTime.utc(2026, 12, 16, 20, 15));
      expect(ceilToQuarter(DateTime.utc(2026, 12, 16, 20, 14)), DateTime.utc(2026, 12, 16, 20, 15));
      expect(ceilToQuarter(DateTime.utc(2026, 12, 16, 23, 50)), DateTime.utc(2026, 12, 17, 0, 0));
    });
  });

  group('fasce di Lequile (apertura 18:00–00:30, consegne 19:30–23:15, anticipo 30)', () {
    final now = rome(2026, 12, 16, 21, 0); // mercoledì

    test('asporto: da adesso + 30 (+ margine) fino a 00:15 (fine 00:30 esclusa)', () {
      final s = slots(lequile, OrderType.pickup, now);
      expect(hm(s.first), '21:45');
      final today = groupByDay(s, now).first;
      expect(today.$1, 'Oggi');
      expect(hm(today.$2.last), '23:45');
      // 00:00 e 00:15 di giovedì sono «Domani» ma prima delle 18
      final tomorrow = groupByDay(s, now)[1];
      expect(tomorrow.$1, 'Domani');
      expect([for (final x in tomorrow.$2.take(3)) hm(x)], ['00:00', '00:15', '18:00']);
      expect(s.any((x) => hm(x) == '00:30'), isFalse);
    });

    test("consegna: fasce come ORARIO DI ARRIVO, ultima alle 23:00", () {
      final s = slots(lequile, OrderType.delivery, now);
      final today = groupByDay(s, now).first.$2;
      expect(hm(today.first), '21:45');
      expect(hm(today.last), '23:00');
      final tomorrow = groupByDay(s, now)[1].$2;
      expect(hm(tomorrow.first), '19:30');
    });

    test('mai prima di adesso + anticipo, mai oltre 7 giorni', () {
      final s = slots(lequile, OrderType.pickup, now);
      expect(s.every((x) => !x.isBefore(now.add(const Duration(minutes: 30)))), isTrue);
      expect(s.every((x) => !x.isAfter(now.add(const Duration(days: 7)))), isTrue);
      expect(s.every((x) => toRome(x).minute % 15 == 0), isTrue);
    });

    test('con i secondi il primo quarto rispetta comunque il minimo (troncamento del server)', () {
      expect(hm(slots(lequile, OrderType.pickup, rome(2026, 12, 16, 20, 57)).first), '21:30');
      expect(hm(slots(lequile, OrderType.pickup, rome(2026, 12, 16, 20, 57, 30)).first), '21:45');
      expect(hm(slots(lequile, OrderType.pickup, rome(2026, 12, 16, 21, 0, 30), margin: Duration.zero).first), '21:45');
    });

    test('margine di 3 minuti sulla prima fascia; la regola del server resta adesso + anticipo (mn2)', () {
      expect(slotSafetyMargin, const Duration(minutes: 3));
      expect(hm(slots(lequile, OrderType.pickup, now, margin: Duration.zero).first), '21:30');
      expect(slotAllowed(lequile, OrderType.pickup, rome(2026, 12, 16, 21, 30), now), isTrue);
      // alle 20:58 la fascia delle 21:30 è a 32 minuti: valida per il server, non offerta
      expect(hm(slots(lequile, OrderType.pickup, rome(2026, 12, 16, 20, 58)).first), '21:45');
    });

    test('fasce dopo mezzanotte: il testo dice di quale notte si tratta (mn3)', () {
      expect(slotText(rome(2026, 12, 17, 0, 15)), '00:15 · notte tra mer 16 e gio 17');
      expect(slotText(rome(2027, 1, 1, 0, 0)), '00:00 · notte tra gio 31 e ven 1');
      expect(slotText(rome(2026, 12, 16, 23, 45)), '23:45');
      expect(slotText(rome(2026, 12, 17, 6, 0)), '06:00');
    });

    test('etichette dei giorni oltre domani', () {
      final s = slots(lequile, OrderType.pickup, now);
      final labels = [for (final g in groupByDay(s, now)) g.$1];
      expect(labels.take(3), ['Oggi', 'Domani', 'ven 18/12']);
    });
  });

  group('«prima possibile»', () {
    test('asporto solo a locale aperto (fine fascia esclusa)', () {
      expect(asapAvailable(lequile, OrderType.pickup, rome(2026, 12, 17, 0, 29)), isTrue);
      expect(asapAvailable(lequile, OrderType.pickup, rome(2026, 12, 17, 0, 30)), isFalse);
      expect(asapAvailable(lequile, OrderType.pickup, rome(2026, 12, 16, 17, 59)), isFalse);
    });

    test('consegna: adesso + anticipo dentro la fascia (decisions §21.1)', () {
      expect(asapAvailable(lequile, OrderType.delivery, rome(2026, 12, 16, 22, 44)), isTrue);
      expect(asapAvailable(lequile, OrderType.delivery, rome(2026, 12, 16, 22, 45)), isFalse);
      expect(asapAvailable(lequile, OrderType.delivery, rome(2026, 12, 16, 19, 0)), isTrue);
      expect(asapAvailable(lequile, OrderType.delivery, rome(2026, 12, 16, 18, 59)), isFalse);
    });

    test('senza delivery_hours vale solo l\'apertura', () {
      final loc = Location(id: 'x', name: 'X', openingHours: lequileHours);
      expect(asapAvailable(loc, OrderType.delivery, rome(2026, 12, 16, 23, 50)), isTrue);
      expect(hm(slots(loc, OrderType.delivery, rome(2026, 12, 16, 23, 0)).first), '23:45');
    });
  });

  group('sede chiusa: solo la prossima apertura (0032)', () {
    final now = rome(2026, 12, 16, 15, 0); // mercoledì, apre alle 18:00 fino alle 00:30

    test('periodo di apertura oltre la mezzanotte; aperta o mai aperta = null', () {
      final w = nextOpeningWindow(lequile, now)!;
      expect(w.opensAt, rome(2026, 12, 16, 18, 0));
      expect(w.closesAt, rome(2026, 12, 17, 0, 30));
      expect(nextOpeningWindow(lequile, rome(2026, 12, 17, 0, 29)), isNull);
      expect(nextOpeningWindow(lequile, rome(2026, 12, 17, 0, 30))!.opensAt, rome(2026, 12, 17, 18, 0));
      expect(nextOpeningWindow(Location(id: 'x', name: 'X', openingHours: const {}), now), isNull);
    });

    test('asporto: da apertura + anticipo alla chiusura, non i giorni dopo', () {
      final s = slots(lequile, OrderType.pickup, now);
      expect(s.first.isAtSameMomentAs(rome(2026, 12, 16, 18, 30)), isTrue);
      expect(s.last.isAtSameMomentAs(rome(2026, 12, 17, 0, 15)), isTrue);
    });

    test('poco prima dell\'apertura resta il margine sull\'invio', () {
      expect(hm(slots(lequile, OrderType.pickup, rome(2026, 12, 16, 17, 56)).first), '18:30');
      expect(hm(slots(lequile, OrderType.pickup, rome(2026, 12, 16, 17, 59)).first), '18:45');
    });

    test('consegna: solo la fascia di consegna di quella apertura', () {
      final s = slots(lequile, OrderType.delivery, now);
      expect(s.first.isAtSameMomentAs(rome(2026, 12, 16, 19, 30)), isTrue);
      expect(s.last.isAtSameMomentAs(rome(2026, 12, 16, 23, 0)), isTrue);
    });

    test('stessa regola del server ai confini', () {
      bool ok(int d, int h, int m) => slotAllowed(lequile, OrderType.pickup, rome(2026, 12, d, h, m), now);
      expect([ok(16, 18, 0), ok(16, 18, 29), ok(16, 18, 30), ok(17, 0, 29), ok(17, 0, 30), ok(17, 19, 0)],
          [false, false, true, true, false, false]);
    });

    test('«appena aprite»: asporto sì; consegna solo se l\'arrivo cade nella fascia', () {
      final w = nextOpeningWindow(lequile, now);
      expect(atOpeningAvailable(lequile, OrderType.pickup, w), isTrue);
      expect(atOpeningAvailable(lequile, OrderType.delivery, w), isFalse); // 18:30, consegne dalle 19:30
      final noLimit = Location(id: 'x', name: 'X', openingHours: lequileHours);
      expect(atOpeningAvailable(noLimit, OrderType.delivery, nextOpeningWindow(noLimit, now)), isTrue);
      expect(atOpeningAvailable(lequile, OrderType.pickup, null), isFalse);
    });
  });

  group('casi limite', () {
    final always = <String, dynamic>{
      for (final d in weekDayKeys)
        d: [
          ['00:00', '24:00'],
        ],
    };

    test('ora legale (28/03/2027): nessuna fascia fra le 02:00 e le 03:00', () {
      final loc = Location(id: 'x', name: 'X', openingHours: always, minLeadMinutes: 0);
      final s = slots(loc, OrderType.pickup, rome(2027, 3, 28, 1, 0), margin: Duration.zero);
      final first = s.take(8).map(hm).toList();
      expect(first, ['01:00', '01:15', '01:30', '01:45', '03:00', '03:15', '03:30', '03:45']);
    });

    test('ora solare (25/10/2026): le 02:xx compaiono due volte, a 15 minuti reali', () {
      final loc = Location(id: 'x', name: 'X', openingHours: always, minLeadMinutes: 0);
      final s = slots(loc, OrderType.pickup, rome(2026, 10, 25, 1, 30), margin: Duration.zero);
      final first = s.take(8).map(hm).toList();
      expect(first, ['01:30', '01:45', '02:00', '02:15', '02:30', '02:45', '02:00', '02:15']);
      for (var i = 1; i < 8; i++) {
        expect(s[i].difference(s[i - 1]), const Duration(minutes: 15));
      }
    });

    test('giorno chiuso (lunedì assente) e "24:00" come fine', () {
      final hours = <String, dynamic>{
        'tue': [
          ['20:00', '24:00'],
        ],
      };
      final loc = Location(id: 'x', name: 'X', openingHours: hours, minLeadMinutes: 0);
      // lunedì 14/12/2026 alle 10: nessuna fascia di lunedì, la prima martedì alle 20
      final s = slots(loc, OrderType.pickup, rome(2026, 12, 14, 10, 0));
      expect(hm(s.first), '20:00');
      expect(dayLabel(s.first, rome(2026, 12, 14, 10, 0)), 'Domani');
      expect(hm(s.where((x) => toRome(x).day == 15).last), '23:45');
      expect(s.any((x) => toRome(x).weekday == DateTime.monday), isFalse);
    });

    test('dati non validi = nessuna fascia', () {
      final loc = Location(id: 'x', name: 'X', openingHours: {'wed': 'sempre'});
      expect(slots(loc, OrderType.pickup, rome(2026, 12, 16, 10, 0)), isEmpty);
    });
  });

  group('testo delle consegne', () {
    test('fasce di oggi e ultimo ordine (fine − anticipo)', () {
      expect(deliveryWindowText(lequile, rome(2026, 12, 16, 12, 0)),
          'Consegne dalle 19:30 alle 23:15 · per oggi ordina prima delle 22:45 (o prenota un orario)');
    });

    test('il giorno è quello di Roma (00:30 di giovedì a Roma è ancora mercoledì in UTC)', () {
      final loc = Location(id: 'x', name: 'X', openingHours: lequileHours, deliveryHours: const {
        'thu': [
          ['19:30', '23:15'],
        ],
      });
      expect(deliveryWindowText(loc, rome(2026, 12, 17, 0, 30)),
          'Consegne dalle 19:30 alle 23:15 · per oggi ordina prima delle 22:45 (o prenota un orario)');
      expect(deliveryWindowText(loc, rome(2026, 12, 16, 23, 30)), 'Oggi niente consegne a domicilio');
    });

    test('senza delivery_hours nessun testo; giorno vuoto detto', () {
      expect(deliveryWindowText(Location(id: 'x', name: 'X', openingHours: lequileHours), DateTime.utc(2026)), isNull);
      final loc = Location(id: 'x', name: 'X', openingHours: lequileHours, deliveryHours: const {'wed': []});
      expect(deliveryWindowText(loc, rome(2026, 12, 16, 12, 0)), 'Oggi niente consegne a domicilio');
    });
  });
}
