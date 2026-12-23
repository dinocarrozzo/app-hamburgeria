import 'package:customer/menu/location_status.dart';
import 'package:customer/menu/menu_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../core/opening_hours_test.dart' show lequile, rome;

Location loc({bool supported = true, bool enabled = true, Map<String, dynamic>? hours}) => Location(
      id: 'l',
      name: 'Lequile',
      openingHours: hours ?? lequile,
      ordersSupported: supported,
      ordersEnabled: enabled,
    );

void main() {
  test('aperto: chiude alle 00:30 anche a cavallo di mezzanotte', () {
    final s = locationStatus(loc(), rome(2026, 12, 16, 21, 0));
    expect(s.open, isTrue);
    expect(s.openLine, 'Aperto ora · chiude alle 00:30');
    expect(locationStatus(loc(), rome(2026, 12, 17, 0, 15)).openLine, 'Aperto ora · chiude alle 00:30');
  });

  test('testo della prossima apertura', () {
    final now = rome(2026, 12, 16, 15, 0);
    expect(openingText(rome(2026, 12, 16, 18, 0), now), 'Apriamo alle 18:00');
    expect(openingText(rome(2026, 12, 17, 18, 0), now), 'Apriamo domani alle 18:00');
    expect(openingText(rome(2026, 12, 19, 18, 0), now), 'Apriamo sabato alle 18:00');
  });

  test('chiuso: oggi, domani, giorno della settimana, mai', () {
    expect(locationStatus(loc(), rome(2026, 12, 16, 15, 0)).openLine, 'Chiuso: apre alle 18:00');
    expect(locationStatus(loc(), rome(2026, 12, 17, 0, 30)).openLine, 'Chiuso: apre alle 18:00');
    final tueOnly = {
      'tue': [['18:00', '24:00']]
    };
    // mercoledì 16 -> martedì 22
    expect(locationStatus(loc(hours: tueOnly), rome(2026, 12, 16, 15, 0)).openLine,
        'Chiuso: apre martedì alle 18:00');
    // lunedì 21 -> domani
    expect(locationStatus(loc(hours: tueOnly), rome(2026, 12, 21, 15, 0)).openLine,
        'Chiuso: apre domani alle 18:00');
    expect(locationStatus(loc(hours: const {}), rome(2026, 12, 16, 15, 0)).openLine, 'Chiuso');
  });

  test('stato degli ordini: solo consultazione, sospesi, disponibili', () {
    final now = rome(2026, 12, 16, 21, 0);
    final lecce = locationStatus(loc(supported: false), now);
    expect(lecce.ordering, OrderingState.readOnly);
    expect(lecce.canOrder, isFalse);
    expect(lecce.orderingBadge, 'Solo consultazione');
    expect(lecce.orderingNotice, 'Il menu di questa sede è solo da consultare');
    // non supportata vince anche se orders_enabled è false
    expect(locationStatus(loc(supported: false, enabled: false), now).ordering, OrderingState.readOnly);
    final suspended = locationStatus(loc(enabled: false), now);
    expect(suspended.ordering, OrderingState.suspended);
    expect(suspended.canOrder, isFalse);
    expect(suspended.orderingBadge, 'Ordini sospesi');
    final ok = locationStatus(loc(), now);
    expect(ok.canOrder, isTrue);
    expect(ok.orderingBadge, isNull);
  });
}
