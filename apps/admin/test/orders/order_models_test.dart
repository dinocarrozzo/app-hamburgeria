import 'package:admin/orders/order_format.dart';
import 'package:admin/orders/order_models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'orders_fakes.dart';

Map<String, dynamic> row({
  Object status = 'nuovo',
  Object type = 'delivery',
  Object timeMode = 'asap',
  Object? total = '14.50',
  List<Map<String, dynamic>>? items,
  Object? phone = '333',
  Object? email,
  Object? address = 'Via Roma 1',
  Object? note,
}) =>
    {
      'id': 'o-1',
      'location_id': 'loc-1',
      'user_id': null,
      'type': type,
      'time_mode': timeMode,
      'requested_time': null,
      'promised_time': '2026-12-08T13:20:00+00:00',
      'status': status,
      'subtotal': '12.50',
      'delivery_fee': 2,
      'total': total,
      'phone': phone,
      'email': email,
      'address': address,
      'note': note,
      'created_at': '2026-12-08T12:00:00.123456+00:00',
      'order_items': items ?? [],
    };

void main() {
  group('Order.fromJson', () {
    test('importi come stringhe o numeri, in centesimi', () {
      final o = Order.fromJson(row(total: 14.5));
      expect(o.subtotalCents, 1250);
      expect(o.deliveryFeeCents, 200);
      expect(o.totalCents, 1450);
      expect(Order.fromJson(row(total: '14.50')).totalCents, 1450);
      expect(Order.fromJson(row(total: 14)).totalCents, 1400);
    });

    test('enum dal db e orari in UTC', () {
      final o = Order.fromJson(row(status: 'in_preparazione'));
      expect(o.status, OrderStatus.inPreparazione);
      expect(o.type, OrderType.delivery);
      expect(o.timeMode, TimeMode.asap);
      expect(o.requestedTime, isNull);
      expect(o.promisedTime, DateTime.utc(2026, 12, 8, 13, 20));
      expect(o.createdAt.isUtc, isTrue);
      for (final s in OrderStatus.values) {
        expect(OrderStatus.fromDb(s.db), s);
      }
      expect(OrderStatus.inConsegna.db, 'in_consegna');
    });

    test('valori sconosciuti -> FormatException', () {
      expect(() => Order.fromJson(row(status: 'perso')), throwsFormatException);
      expect(() => Order.fromJson(row(type: 'drone')), throwsFormatException);
      expect(() => Order.fromJson(row(timeMode: 'subito')), throwsFormatException);
      expect(() => Order.fromJson(row(total: 'abc')), throwsFormatException);
    });

    test('campi nulli o vuoti restano null', () {
      final o = Order.fromJson(row(phone: '', email: null, address: '  ', note: null));
      expect(o.phone, isNull);
      expect(o.email, isNull);
      expect(o.address, isNull);
      expect(o.note, isNull);
    });

    test('voci ordinate per posizione, con aggiunte e ingredienti tolti', () {
      final o = Order.fromJson(row(items: [
        {
          'product_name': 'B',
          'quantity': 1,
          'unit_price': '5.00',
          'addons': [],
          'removed_ingredients': [],
          'is_reward': true,
          'position': 2,
        },
        {
          'product_name': 'A',
          'quantity': '2',
          'unit_price': 8,
          'addons': [
            {'option_id': 'x', 'name': 'uovo', 'price': '1.00'},
            {'option_id': 'y', 'name': 'bacon extra', 'price': 1.5},
          ],
          'removed_ingredients': ['cipolla'],
          'is_reward': false,
          'position': 1,
        },
      ]));
      expect(o.items.map((i) => i.productName), ['A', 'B']);
      final a = o.items.first;
      expect(a.quantity, 2);
      expect(a.unitPriceCents, 800);
      expect(a.addons.map((x) => (x.name, x.priceCents)), [('uovo', 100), ('bacon extra', 150)]);
      expect(a.removedIngredients, ['cipolla']);
      expect(o.items.last.isReward, isTrue);
    });
  });

  test('LocationInfo.fromJson', () {
    final l = LocationInfo.fromJson(
        {'id': 'l', 'name': 'Lequile', 'orders_enabled': true, 'orders_supported': false});
    expect((l.id, l.name, l.ordersEnabled, l.ordersSupported), ('l', 'Lequile', true, false));
    expect(l.copyWith(ordersEnabled: false).ordersEnabled, isFalse);
  });

  group('formati', () {
    final now = DateTime(2026, 12, 8, 12, 0);

    test('euro con virgola', () {
      expect(formatEuro(1250), '€12,50');
      expect(formatEuro(5), '€0,05');
      expect(formatEuro(100000), '€1000,00');
    });

    test('riga oraria', () {
      expect(timeLine(buildOrder(timeMode: 'asap'), now), 'Prima possibile — da indicare');
      expect(
          timeLine(
              buildOrder(
                  timeMode: 'asap', status: 'accettato', promised: DateTime(2026, 12, 8, 12, 40)),
              now),
          'Prima possibile — promesso 12:40');
      expect(timeLine(buildOrder(requested: DateTime(2026, 12, 8, 13, 5)), now), 'Richiesto 13:05');
      expect(timeLine(buildOrder(requested: DateTime(2026, 12, 9, 9, 5)), now),
          'Richiesto 09/12 09:05');
      expect(
          timeLine(
              buildOrder(
                  status: 'accettato',
                  requested: DateTime(2026, 12, 8, 13, 5),
                  promised: DateTime(2026, 12, 8, 13, 30)),
              now),
          'Richiesto 13:05 — promesso 13:30');
    });

    test('ordine fuori orario: apertura e orario richiesto', () {
      final opens = DateTime(2026, 12, 8, 18, 0);
      final asap = buildOrder(timeMode: 'asap', opensAt: opens);
      expect(timeLine(asap, now), 'Appena aprite (18:00) — da indicare');
      expect(asap.placedOutsideHours, isTrue);
      expect(asap.waitingForOpening(now), isTrue);
      expect(asap.waitingForOpening(opens), isFalse);
      expect(asap.copyWith(status: OrderStatus.accettato).placedOutsideHours, isTrue);
      expect(asap.copyWith(status: OrderStatus.accettato).waitingForOpening(now), isFalse);
      expect(timeLine(buildOrder(requested: DateTime(2026, 12, 8, 19, 30), opensAt: opens), now), 'Richiesto 19:30');
      expect(buildOrder().placedOutsideHours, isFalse);
    });

    test('ordinamento: asap nuovi in cima, poi per orario effettivo', () {
      final a = buildOrder(id: 'sched', requested: DateTime(2026, 12, 8, 12, 30));
      final b = buildOrder(
          id: 'acc', status: 'accettato', timeMode: 'asap', promised: DateTime(2026, 12, 8, 12, 10));
      final c = buildOrder(id: 'asap', timeMode: 'asap', createdAt: DateTime(2026, 12, 8, 11, 50));
      final d = buildOrder(id: 'asap-old', timeMode: 'asap', createdAt: DateTime(2026, 12, 8, 11, 40));
      expect(sortOrders([a, b, c, d]).map((o) => o.id), ['asap-old', 'asap', 'acc', 'sched']);
    });

    test('gruppi', () {
      expect(groupOf(OrderStatus.nuovo), OrderGroup.nuovi);
      for (final s in [
        OrderStatus.accettato,
        OrderStatus.inPreparazione,
        OrderStatus.pronto,
        OrderStatus.inConsegna
      ]) {
        expect(groupOf(s), OrderGroup.inCorso);
      }
      expect(groupOf(OrderStatus.completato), OrderGroup.chiusi);
      expect(groupOf(OrderStatus.annullato), OrderGroup.chiusi);
    });
  });
}
