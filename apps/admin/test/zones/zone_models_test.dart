import 'package:admin/zones/zone_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('fromJson: importi numerici o testo diventano centesimi', () {
    final z = ZoneItem.fromJson({
      'id': 'z1', 'location_id': 'l1', 'name': 'Lequile', 'fee': 2.5, 'min_order': '15.00',
      'sort_order': 3, 'active': true, 'is_fallback': false,
    });
    expect((z.id, z.locationId, z.name, z.feeCents, z.minOrderCents), ('z1', 'l1', 'Lequile', 250, 1500));
    expect((z.sortOrder, z.active, z.isFallback), (3, true, false));
  });

  test('toRow: importi con due decimali, nome senza spazi, senza id', () {
    const z = ZoneItem(
        locationId: 'l1', name: ' Cavallino ', feeCents: 300, minOrderCents: 1050, sortOrder: 2);
    expect(z.toRow(), {
      'location_id': 'l1', 'name': 'Cavallino', 'fee': 3, 'min_order': 10.5, 'sort_order': 2,
      'active': true, 'is_fallback': false,
    });
  });

  test('toUpdate: non tocca sede né «fuori zona»', () {
    const z = ZoneItem(id: 'z', locationId: 'l1', name: 'A', feeCents: 0, minOrderCents: 0, isFallback: true);
    expect(z.toUpdate().keys.toSet(), {'name', 'fee', 'min_order', 'sort_order', 'active'});
  });

  group('validazione', () {
    test('nome', () {
      expect(zoneNameError('  '), 'Obbligatorio');
      expect(zoneNameError('a' * 61), 'Massimo 60 caratteri');
      expect(zoneNameError('a' * 60), isNull);
    });
    test('importi: virgola o punto, non negativi', () {
      expect(zoneMoneyError('2,50'), isNull);
      expect(zoneMoneyError('0'), isNull);
      expect(zoneMoneyError(''), 'Importo non valido');
      expect(zoneMoneyError('-1'), 'Importo non valido');
      expect(zoneMoneyError('1,234'), 'Importo non valido');
    });
    test('ordine: intero', () {
      expect(zoneOrderError('0'), isNull);
      expect(zoneOrderError('12'), isNull);
      expect(zoneOrderError(''), 'Numero intero');
      expect(zoneOrderError('1,5'), 'Numero intero');
    });
  });

  test('formatZoneMoney', () {
    expect(formatZoneMoney(250), '2,50 €');
    expect(formatZoneMoney(0), '0,00 €');
  });
}
