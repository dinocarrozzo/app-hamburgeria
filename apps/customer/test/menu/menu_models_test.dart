import 'package:customer/menu/menu_models.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> row({
  required String id,
  required String name,
  Object basePrice = 8,
  Object? priceOverride,
  bool lpAvailable = true,
  bool available = true,
  Map<String, dynamic>? category,
  List<Map<String, dynamic>> groups = const [],
  List<Map<String, dynamic>> ingredients = const [],
}) =>
    {
      'price_override': priceOverride,
      'available': lpAvailable,
      'products': {
        'id': id,
        'name': name,
        'description': 'desc $name',
        'image_url': null,
        'base_price': basePrice,
        'available': available,
        'categories': category ?? {'id': 'c1', 'name': 'Smashburger', 'sort_order': 1},
        'option_groups': groups,
        'product_ingredients': ingredients,
      },
    };

void main() {
  test('prezzo effettivo per sede: price_override ?? base_price', () {
    final m = Menu.fromLocationProductRows('L', [
      row(id: 'p1', name: 'Classic', basePrice: 8, priceOverride: '9.50'),
      row(id: 'p2', name: 'Mostro', basePrice: '15.00'),
      row(id: 'p3', name: 'Zero', basePrice: 8, priceOverride: 0),
    ]);
    expect(m.product('p1')!.priceCents, 950);
    expect(m.product('p2')!.priceCents, 1500);
    expect(m.product('p3')!.priceCents, 0); // override a 0 vale (non è "assente")
  });

  test('disponibilità: sede, prodotto e opzione', () {
    final m = Menu.fromLocationProductRows('L', [
      row(id: 'p1', name: 'A', lpAvailable: false),
      row(id: 'p2', name: 'B', available: false),
      row(id: 'p3', name: 'C', groups: [
        {
          'id': 'g1',
          'name': 'Extra',
          'min_select': 0,
          'max_select': 2,
          'options': [
            {'id': 'o1', 'name': 'Bacon', 'extra_price': 2, 'available': true},
            {'id': 'o2', 'name': 'Uovo', 'extra_price': 1, 'available': false},
          ],
        },
        {
          'id': 'g2',
          'name': 'Vuoto facoltativo',
          'min_select': 0,
          'max_select': 1,
          'options': [
            {'id': 'o3', 'name': 'X', 'extra_price': 0, 'available': false},
          ],
        },
        {
          'id': 'g3',
          'name': 'Vuoto obbligatorio',
          'min_select': 1,
          'max_select': 1,
          'options': <Map<String, dynamic>>[],
        },
      ]),
      {'price_override': null, 'available': true, 'products': null},
    ]);
    expect(m.product('p1'), isNull);
    expect(m.product('p2'), isNull);
    final p = m.product('p3')!;
    expect(p.groups.map((g) => g.id), ['g3', 'g1']);
    expect(p.groups[1].options.map((o) => o.id), ['o1']);
  });

  test('ordinamento: categorie per sort_order e nome, prodotti per nome, gruppi e opzioni', () {
    final drinks = {'id': 'c2', 'name': 'Bevande', 'sort_order': 5};
    final burgers = {'id': 'c1', 'name': 'Burger', 'sort_order': 1};
    final extra = {'id': 'c3', 'name': 'Altro', 'sort_order': 5};
    final m = Menu.fromLocationProductRows('L', [
      row(id: 'p1', name: 'Coca Cola', category: drinks),
      row(id: 'p2', name: 'zucca', category: burgers),
      row(id: 'p3', name: 'Bomba', category: burgers, groups: [
        {
          'id': 'gb',
          'name': 'Salse',
          'min_select': 0,
          'max_select': 3,
          'options': [
            {'id': 'ob', 'name': 'Maionese', 'extra_price': 0.5, 'available': true},
            {'id': 'oa', 'name': 'Ketchup', 'extra_price': 0.5, 'available': true},
            {'id': 'oc', 'name': 'Barbecue', 'extra_price': 0, 'available': true},
          ],
        },
        {
          'id': 'ga',
          'name': 'Formato',
          'min_select': 1,
          'max_select': 1,
          'options': [
            {'id': 'o1', 'name': 'Single', 'extra_price': 0, 'available': true},
          ],
        },
        {
          'id': 'gc',
          'name': 'Aggiunte',
          'min_select': 0,
          'max_select': 1,
          'options': [
            {'id': 'o2', 'name': 'Bacon', 'extra_price': 1.5, 'available': true},
          ],
        },
      ], ingredients: [
        {'id': 'i2', 'name': 'pomodoro', 'removable': true},
        {'id': 'i1', 'name': 'Cipolla', 'removable': true},
        {'id': 'i3', 'name': 'pane', 'removable': false},
      ]),
      row(id: 'p4', name: 'Patatine', category: extra),
    ]);
    expect(m.categories.map((c) => c.name), ['Burger', 'Altro', 'Bevande']);
    expect(m.categories.first.products.map((p) => p.name), ['Bomba', 'zucca']);
    final p = m.product('p3')!;
    expect(p.groups.map((g) => g.name), ['Formato', 'Aggiunte', 'Salse']);
    expect(p.groups[2].options.map((o) => o.name), ['Barbecue', 'Ketchup', 'Maionese']);
    expect(p.ingredients.map((i) => i.name), ['Cipolla', 'pane', 'pomodoro']);
    expect(p.removableIngredients.map((i) => i.name), ['Cipolla', 'pomodoro']);
  });

  test('menu vuoto', () {
    expect(Menu.fromLocationProductRows('L', []).isEmpty, isTrue);
  });

  test('toJson/fromJson: andata e ritorno senza perdite', () {
    final m = Menu.fromLocationProductRows('L', [
      row(id: 'p3', name: 'C', priceOverride: 9.9, groups: [
        {
          'id': 'g1',
          'name': 'Extra',
          'min_select': 1,
          'max_select': 2,
          'options': [
            {'id': 'o1', 'name': 'Bacon', 'extra_price': 1.5, 'available': true},
          ],
        },
      ], ingredients: [
        {'id': 'i1', 'name': 'Cipolla', 'removable': false},
      ]),
    ]);
    final back = Menu.fromJson(m.toJson());
    expect(back.toJson(), m.toJson());
    final p = back.product('p3')!;
    expect(p.priceCents, 990);
    expect(p.groups.single.options.single.extraPriceCents, 150);
    expect(p.groups.single.minSelect, 1);
    expect(p.ingredients.single.removable, isFalse);
  });

  test('Location.fromJson con valori predefiniti e toJson', () {
    final l = Location.fromJson({
      'id': 'x',
      'name': 'Lecce',
      'address': null,
      'opening_hours': {'mon': [['18:00', '24:00']]},
      'delivery_hours': null,
      'orders_enabled': true,
      'orders_supported': false,
      'delivery_fee': '2.50',
      'min_lead_minutes': 20,
    });
    expect(l.ordersSupported, isFalse);
    expect(l.deliveryFeeCents, 250);
    expect(l.deliveryHours, isNull);
    expect(Location.fromJson(l.toJson()).toJson(), l.toJson());
  });

  test('Location.phone: letto, ripulito dagli spazi, vuoto = nessun telefono, round-trip', () {
    Map<String, dynamic> json(Object? phone) => {'id': 'x', 'name': 'Lequile', 'phone': phone};
    expect(Location.fromJson(json('+39 0832 123456')).phone, '+39 0832 123456');
    expect(Location.fromJson(json('  0832 123456 ')).phone, '0832 123456');
    expect(Location.fromJson(json('')).phone, isNull);
    expect(Location.fromJson(json('   ')).phone, isNull);
    expect(Location.fromJson(json(null)).phone, isNull);
    expect(Location.fromJson({'id': 'x', 'name': 'Lequile'}).phone, isNull);
    final l = Location.fromJson(json('0832 123456'));
    expect(Location.fromJson(l.toJson()).phone, '0832 123456');
  });
}
