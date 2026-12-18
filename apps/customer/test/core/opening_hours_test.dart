import 'package:customer/core/opening_hours.dart';
import 'package:customer/core/rome_time.dart';
import 'package:flutter_test/flutter_test.dart';

/// Orari reali di Lequile (supabase/menu/lequile_sede.sql): 18:00–00:30 ogni giorno, la
/// coda dopo mezzanotte nel giorno di calendario in cui cade.
const tail = ['00:00', '00:30'];
const evening = ['18:00', '24:00'];
final lequile = <String, dynamic>{
  for (final d in weekDayKeys) d: [tail, evening],
};

/// Istante UTC di un'ora di Roma.
DateTime rome(int y, int m, int d, int h, int min, [int s = 0]) =>
    romeWallClock(y, m, d, h, min).add(Duration(seconds: s));

void main() {
  group('isOpenAt (stessa semantica di opening_hours_contains)', () {
    test('Lequile, mercoledì 16/12/2026', () {
      expect(isOpenAt(lequile, rome(2026, 12, 16, 17, 59, 59)), isFalse);
      expect(isOpenAt(lequile, rome(2026, 12, 16, 18, 0)), isTrue);
      expect(isOpenAt(lequile, rome(2026, 12, 16, 23, 59, 59)), isTrue);
      // a cavallo di mezzanotte: giovedì 00:00–00:30
      expect(isOpenAt(lequile, rome(2026, 12, 17, 0, 0)), isTrue);
      expect(isOpenAt(lequile, rome(2026, 12, 17, 0, 29, 59)), isTrue);
      // la fascia che finisce esattamente adesso è chiusa
      expect(isOpenAt(lequile, rome(2026, 12, 17, 0, 30)), isFalse);
      expect(isOpenAt(lequile, rome(2026, 12, 17, 12, 0)), isFalse);
    });

    test("fuso: conta l'ora di Roma, non quella UTC (17:30Z = 18:30 a Roma)", () {
      expect(isOpenAt(lequile, DateTime.utc(2026, 12, 16, 17, 30)), isTrue);
      expect(isOpenAt(lequile, DateTime.utc(2026, 12, 16, 16, 59)), isFalse);
      // estate: UTC+2
      expect(isOpenAt(lequile, DateTime.utc(2026, 7, 15, 16, 0)), isTrue);
      expect(isOpenAt(lequile, DateTime.utc(2026, 7, 15, 15, 59)), isFalse);
    });

    test('giorno assente = chiuso; lunedì chiuso', () {
      final h = {'tue': [evening]};
      expect(isOpenAt(h, rome(2026, 12, 14, 19, 0)), isFalse); // lunedì
      expect(isOpenAt(h, rome(2026, 12, 15, 19, 0)), isTrue);
    });

    test('dati non validi = chiuso', () {
      expect(isOpenAt(null, rome(2026, 12, 16, 19, 0)), isFalse);
      expect(isOpenAt({'wed': 'x'}, rome(2026, 12, 16, 19, 0)), isFalse);
      expect(isOpenAt({'wed': [['18:00']]}, rome(2026, 12, 16, 19, 0)), isFalse);
      // come SQL: la fascia senza fine si salta, le altre valgono
      expect(isOpenAt({'wed': [['18:00'], 'x', [null, '20:00'], evening]}, rome(2026, 12, 16, 19, 0)), isTrue);
      // orario scritto male: tutto chiuso (il cast fallisce)
      expect(isOpenAt({'wed': [['1800', '24:00'], evening]}, rome(2026, 12, 16, 19, 0)), isFalse);
      expect(isOpenAt({'wed': [['18:00', '25:00']]}, rome(2026, 12, 16, 19, 0)), isFalse);
      expect(isOpenAt({'wed': [['ab', '24:00']]}, rome(2026, 12, 16, 19, 0)), isFalse);
    });

    test('cambio di ora (28/03/2027 e 25/10/2026)', () {
      final h = {
        'sun': [['01:00', '04:00']]
      };
      // 28/03/2027: alle 02:00 si passa alle 03:00 (00:30Z = 01:30, 01:30Z = 03:30)
      expect(isOpenAt(h, DateTime.utc(2027, 3, 28, 0, 30)), isTrue);
      expect(isOpenAt(h, DateTime.utc(2027, 3, 28, 1, 30)), isTrue);
      expect(isOpenAt(h, DateTime.utc(2027, 3, 28, 2, 0)), isFalse); // 04:00 CEST
      // 25/10/2026: le 02:30 capitano due volte
      expect(isOpenAt(h, DateTime.utc(2026, 10, 25, 0, 30)), isTrue); // 02:30 CEST
      expect(isOpenAt(h, DateTime.utc(2026, 10, 25, 1, 30)), isTrue); // 02:30 CET
      expect(isOpenAt(h, DateTime.utc(2026, 10, 25, 3, 0)), isFalse); // 04:00 CET
    });
  });

  group('nextOpening', () {
    test('chiuso al pomeriggio: apre alle 18:00 dello stesso giorno', () {
      expect(nextOpening(lequile, rome(2026, 12, 16, 15, 0)), rome(2026, 12, 16, 18, 0));
    });

    test('dopo la chiusura delle 00:30: apre alle 18:00 (non alle 00:00 del giorno dopo)', () {
      expect(nextOpening(lequile, rome(2026, 12, 17, 0, 45)), rome(2026, 12, 17, 18, 0));
    });

    test('lunedì chiuso: da domenica sera alle 23 apre martedì', () {
      final h = {'sun': [['12:00', '22:00']], 'tue': [evening]};
      expect(nextOpening(h, rome(2026, 12, 20, 23, 0)), rome(2026, 12, 22, 18, 0));
    });

    test('mai aperta o dati non validi -> null', () {
      expect(nextOpening(<String, dynamic>{}, rome(2026, 12, 16, 15, 0)), isNull);
      expect(nextOpening({'wed': 'x'}, rome(2026, 12, 16, 15, 0)), isNull);
      expect(nextOpening(null, rome(2026, 12, 16, 15, 0)), isNull);
    });
  });

  group('closingTime', () {
    test('Lequile alle 20:00 chiude alle 00:30 del giorno dopo', () {
      expect(closingTime(lequile, rome(2026, 12, 16, 20, 0)), rome(2026, 12, 17, 0, 30));
    });

    test('dopo mezzanotte chiude alle 00:30 dello stesso giorno', () {
      expect(closingTime(lequile, rome(2026, 12, 17, 0, 10)), rome(2026, 12, 17, 0, 30));
    });

    test('fascia fino alle 24:00 senza coda: chiude a mezzanotte', () {
      final h = {'wed': [evening]};
      expect(closingTime(h, rome(2026, 12, 16, 20, 0)), rome(2026, 12, 17, 0, 0));
    });

    test('due fasce nello stesso giorno: chiude alla fine di quella in corso', () {
      final h = {'wed': [['12:00', '15:00'], evening]};
      expect(closingTime(h, rome(2026, 12, 16, 13, 0)), rome(2026, 12, 16, 15, 0));
    });

    test('chiuso adesso -> null; sempre aperto -> null', () {
      expect(closingTime(lequile, rome(2026, 12, 16, 15, 0)), isNull);
      final always = {for (final d in weekDayKeys) d: [['00:00', '24:00']]};
      expect(closingTime(always, rome(2026, 12, 16, 15, 0)), isNull);
    });
  });

  group('weeklySchedule', () {
    test('Lequile: 18:00–00:30 ogni giorno (coda unita alla sera prima)', () {
      final s = weeklySchedule(lequile)!;
      expect(s.map((d) => d.$1), weekDayNames);
      for (final d in s) {
        expect(d.$2, ['18:00–00:30'], reason: d.$1);
      }
    });

    test('lunedì chiuso: la coda di lunedì resta su domenica, lunedì chiuso', () {
      final h = {
        'mon': [tail],
        'tue': [evening],
        'wed': [tail],
        'sun': [evening],
      };
      final s = weeklySchedule(h)!;
      expect(s[0].$2, isEmpty); // lunedì: solo la coda di domenica
      expect(s[1].$2, ['18:00–00:30']);
      expect(s[2].$2, isEmpty);
      expect(s[6].$2, ['18:00–00:30']);
    });

    test('fascia fino alle 24:00 senza coda e due fasce', () {
      final h = {
        'wed': [['12:00', '15:00'], evening],
      };
      expect(weeklySchedule(h)![2].$2, ['12:00–15:00', '18:00–24:00']);
    });

    test('aperto tutto il giorno', () {
      final h = {'mon': [['00:00', '24:00']], 'tue': [['00:00', '24:00']]};
      expect(weeklySchedule(h)![1].$2, ['00:00–24:00']);
    });

    test('dati non validi -> null', () {
      expect(weeklySchedule({'mon': 'x'}), isNull);
      expect(weeklySchedule(null), isNull);
    });
  });
}
