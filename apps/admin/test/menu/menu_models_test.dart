import 'dart:convert';

import 'package:admin/menu/menu_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parsePrice', () {
    const ok = {
      '8': 800,
      '8,5': 850,
      '8.50': 850,
      ' 8,05 ': 805,
      '0': 0,
      '0,01': 1,
      '999999,99': 99999999,
    };
    const rejected = [
      '',
      '   ',
      'abc',
      '-1',
      '-0,50',
      '1.234,50',
      '1,234.50',
      '1.234',
      '8,555',
      '8.555',
      '8,',
      ',5',
      '8 50',
      '1000000',
      '+5',
      '1e3',
    ];
    ok.forEach((input, cents) {
      test('"$input" -> $cents centesimi', () => expect(parsePrice(input), cents));
    });
    for (final input in rejected) {
      test('"$input" rifiutato', () => expect(parsePrice(input), isNull));
    }
  });

  test('formatPriceInput e centsToJson', () {
    expect(formatPriceInput(850), '8,50');
    expect(formatPriceInput(5), '0,05');
    expect(centsToJson(800), 8);
    expect(centsToJson(800), isA<int>());
    expect(centsToJson(850), 8.5);
    expect(jsonEncode(centsToJson(29)), '0.29');
    expect(jsonEncode(centsToJson(99999999)), '999999.99');
  });

  group('fromJson', () {
    test('Category con sort_order numerico o stringa', () {
      final a = Category.fromJson({'id': 'c', 'name': 'Panini', 'sort_order': 2});
      final b = Category.fromJson({'id': 'c', 'name': 'Panini', 'sort_order': '3'});
      final c = Category.fromJson({'id': 'c', 'name': 'Panini'});
      expect([a.sortOrder, b.sortOrder, c.sortOrder], [2, 3, 0]);
      expect(a.name, 'Panini');
    });

    test('Product con prezzi come stringhe, gruppi e ingredienti ordinati per nome', () {
      final p = Product.fromJson({
        'id': 'p-1',
        'category_id': 'c-1',
        'name': 'Classic',
        'description': '  ',
        'image_url': null,
        'base_price': '8.50',
        'available': false,
        'option_groups': [
          {
            'id': 'g-2',
            'name': 'Salse',
            'min_select': '1',
            'max_select': 2,
            'options': [
              {'id': 'o-2', 'name': 'maionese', 'extra_price': 0.5, 'available': true},
              {'id': 'o-1', 'name': 'bbq', 'extra_price': '0.00', 'available': false},
            ],
          },
          {'id': 'g-1', 'name': 'Extra', 'min_select': 0, 'max_select': 3, 'options': []},
        ],
        'product_ingredients': [
          {'id': 'i-2', 'name': 'pane', 'removable': false},
          {'id': 'i-1', 'name': 'cipolla', 'removable': true},
        ],
      });
      expect(p.basePriceCents, 850);
      expect(p.available, isFalse);
      expect(p.description, isNull);
      expect(p.imageUrl, isNull);
      expect([for (final g in p.groups) g.name], ['Extra', 'Salse']);
      final salse = p.groups[1];
      expect([salse.minSelect, salse.maxSelect], [1, 2]);
      expect([for (final o in salse.options) '${o.name}:${o.extraPriceCents}:${o.available}'],
          ['bbq:0:false', 'maionese:50:true']);
      expect([for (final i in p.ingredients) '${i.name}:${i.removable}'],
          ['cipolla:true', 'pane:false']);
    });

    test('Product con prezzo numerico intero e senza relazioni', () {
      final p = Product.fromJson(
          {'id': 'p', 'category_id': 'c', 'name': 'X', 'base_price': 8, 'available': true});
      expect(p.basePriceCents, 800);
      expect(p.groups, isEmpty);
      expect(p.ingredients, isEmpty);
    });

    test('prezzo non valido -> FormatException', () {
      expect(
          () => Product.fromJson({'id': 'p', 'category_id': 'c', 'name': 'X', 'base_price': 'abc'}),
          throwsFormatException);
    });

    test('LocationProduct: override stringa, null; prezzo effettivo', () {
      const base = Product(id: 'p', categoryId: 'c', name: 'X', basePriceCents: 800);
      final a = LocationProduct.fromJson(
          {'location_id': 'l', 'product_id': 'p', 'price_override': '9.00', 'available': false});
      final b = LocationProduct.fromJson(
          {'location_id': 'l', 'product_id': 'p', 'price_override': null, 'available': true});
      expect(a.priceOverrideCents, 900);
      expect(a.available, isFalse);
      expect(a.effectivePriceCents(base), 900);
      expect(b.priceOverrideCents, isNull);
      expect(b.effectivePriceCents(base), 800);
    });
  });

  group('ProductDraft.toJson', () {
    test('creazione: nessun id, prezzi numerici, testi ripuliti, facoltativi omessi', () {
      const draft = ProductDraft(
        categoryId: 'c-1',
        name: '  Bacon Burger ',
        description: '   ',
        imageUrl: '',
        basePriceCents: 850,
        available: true,
        groups: [
          GroupDraft(name: ' Extra ', minSelect: 0, maxSelect: 2, options: [
            OptionDraft(name: 'bacon', extraPriceCents: 150),
            OptionDraft(name: 'uovo', extraPriceCents: 100, available: false),
          ]),
        ],
        ingredients: [
          IngredientDraft(name: 'cipolla'),
          IngredientDraft(name: 'pane', removable: false),
        ],
      );
      expect(jsonDecode(jsonEncode(draft.toJson())), {
        'category_id': 'c-1',
        'name': 'Bacon Burger',
        'base_price': 8.5,
        'available': true,
        'groups': [
          {
            'name': 'Extra',
            'question': null,
            'min_select': 0,
            'max_select': 2,
            'options': [
              {'name': 'bacon', 'extra_price': 1.5, 'available': true},
              {'name': 'uovo', 'extra_price': 1, 'available': false},
            ],
          },
        ],
        'ingredients': [
          {'name': 'cipolla', 'removable': true},
          {'name': 'pane', 'removable': false},
        ],
      });
      expect(jsonEncode(draft.toJson()), isNot(contains('"id"')));
    });

    test('modifica: id di prodotto, gruppi, opzioni e ingredienti esistenti; nuovi senza id', () {
      const draft = ProductDraft(
        id: 'p-1',
        categoryId: 'c-2',
        name: 'Classic',
        description: 'Buono',
        imageUrl: 'https://x.it/a.png',
        basePriceCents: 900,
        available: false,
        groups: [
          GroupDraft(id: 'g-1', name: 'Extra', question: '  Vuoi aggiungere extra?  ', minSelect: 1, maxSelect: 1, options: [
            OptionDraft(id: 'o-1', name: 'bacon', extraPriceCents: 199),
            OptionDraft(name: 'cheddar', extraPriceCents: 50),
          ]),
          GroupDraft(name: 'Nuovo', minSelect: 0, maxSelect: 1),
        ],
        ingredients: [IngredientDraft(id: 'i-1', name: 'cipolla'), IngredientDraft(name: 'sale')],
      );
      expect(jsonDecode(jsonEncode(draft.toJson())), {
        'id': 'p-1',
        'category_id': 'c-2',
        'name': 'Classic',
        'description': 'Buono',
        'image_url': 'https://x.it/a.png',
        'base_price': 9,
        'available': false,
        'groups': [
          {
            'id': 'g-1',
            'name': 'Extra',
            'question': 'Vuoi aggiungere extra?',
            'min_select': 1,
            'max_select': 1,
            'options': [
              {'id': 'o-1', 'name': 'bacon', 'extra_price': 1.99, 'available': true},
              {'name': 'cheddar', 'extra_price': 0.5, 'available': true},
            ],
          },
          {'name': 'Nuovo', 'question': null, 'min_select': 0, 'max_select': 1, 'options': []},
        ],
        'ingredients': [
          {'id': 'i-1', 'name': 'cipolla', 'removable': true},
          {'name': 'sale', 'removable': true},
        ],
      });
    });

    test('i prezzi nel JSON hanno al massimo 2 decimali', () {
      for (var cents = 0; cents < 2000; cents += 7) {
        final s = jsonEncode(centsToJson(cents));
        expect(RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(s), isTrue, reason: s);
      }
    });
  });

  group('domanda del gruppo (0027, decisions §42)', () {
    test('OptionGroup.fromJson legge la domanda; assente o vuota = null', () {
      Map<String, dynamic> g(Object? q) => {'id': 'g', 'name': 'Salse', 'question': q, 'min_select': 0, 'max_select': 1};
      expect(OptionGroup.fromJson(g('Vuoi aggiungere salse?')).question, 'Vuoi aggiungere salse?');
      expect(OptionGroup.fromJson(g(null)).question, isNull);
      expect(OptionGroup.fromJson(g('   ')).question, isNull);
      expect(OptionGroup.fromJson({'id': 'g', 'name': 'Salse', 'min_select': 0, 'max_select': 1}).question, isNull);
    });

    test('GroupDraft.toJson: domanda ripulita; vuota = null esplicito (così il pannello può cancellarla)', () {
      expect(const GroupDraft(name: 'a', question: ' ciao? ', minSelect: 0, maxSelect: 1).toJson()['question'], 'ciao?');
      expect(const GroupDraft(name: 'a', question: '   ', minSelect: 0, maxSelect: 1).toJson().containsKey('question'), isTrue);
      expect(const GroupDraft(name: 'a', question: '   ', minSelect: 0, maxSelect: 1).toJson()['question'], isNull);
    });
  });
}
