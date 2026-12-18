import 'package:customer/menu/menu_models.dart';
import 'package:customer/menu/product_choice.dart';
import 'package:flutter_test/flutter_test.dart';

const formato = OptionGroup(id: 'gf', name: 'Formato', minSelect: 1, maxSelect: 1, options: [
  MenuOption(id: 'single', name: 'Single'),
  MenuOption(id: 'doppio', name: 'Doppio', extraPriceCents: 300),
]);
const extra = OptionGroup(id: 'ge', name: 'Extra', minSelect: 0, maxSelect: 2, options: [
  MenuOption(id: 'bacon', name: 'Extra bacon', extraPriceCents: 150),
  MenuOption(id: 'cheese', name: 'Extra cheese', extraPriceCents: 100),
  MenuOption(id: 'uovo', name: 'Uovo', extraPriceCents: 200),
]);
const pane = OptionGroup(id: 'gp', name: 'Pane', minSelect: 0, maxSelect: 1, options: [
  MenuOption(id: 'gf-bread', name: 'Pane senza glutine', extraPriceCents: 300),
  MenuOption(id: 'integrale', name: 'Integrale', extraPriceCents: 100),
]);
const burger = MenuProduct(
  id: 'p',
  categoryId: 'c',
  name: 'Classic',
  priceCents: 800,
  groups: [formato, extra, pane],
  ingredients: [
    Ingredient(id: 'cipolla', name: 'cipolla'),
    Ingredient(id: 'pane-base', name: 'pane', removable: false),
  ],
);

/// Prodotto canonico di decisions §2: 8,00 + 1,50 + 1,00 + 2,00 = 12,50.
const canonical = MenuProduct(id: 'k', categoryId: 'c', name: 'K', priceCents: 800, groups: [
  OptionGroup(id: 'g', name: 'Aggiunte', minSelect: 0, maxSelect: 3, options: [
    MenuOption(id: 'a', name: 'A', extraPriceCents: 150),
    MenuOption(id: 'b', name: 'B', extraPriceCents: 100),
    MenuOption(id: 'c', name: 'C', extraPriceCents: 200),
  ]),
]);

void main() {
  group('linePrice', () {
    test('esempio canonico 12,50 e quantità 2 = 25,00', () {
      final g = canonical.groups.single;
      var c = const ProductChoice();
      c = c.toggle(g, 'a').toggle(g, 'b').toggle(g, 'c');
      expect(c.unitPriceCents(canonical), 1250);
      expect(c.linePriceCents(canonical), 1250);
      expect(c.withQuantity(2).linePriceCents(canonical), 2500);
    });

    test('senza aggiunte = prezzo della sede; ingredienti tolti non cambiano il prezzo', () {
      final c = const ProductChoice().toggleIngredient('cipolla');
      expect(c.linePriceCents(burger), 800);
    });

    test('opzioni non più nel prodotto non contano', () {
      const c = ProductChoice(selected: {
        'ge': {'bacon', 'sparita'}
      });
      expect(c.unitPriceCents(burger), 950);
    });
  });

  group('validate', () {
    test('gruppo obbligatorio non scelto -> tooFew; scelto -> valido', () {
      const c = ProductChoice();
      expect(c.validate(burger), [const GroupProblem('gf', GroupProblemKind.tooFew, 1)]);
      expect(c.isValid(burger), isFalse);
      final ok = c.toggle(formato, 'single');
      expect(ok.validate(burger), isEmpty);
      expect(ok.isValid(burger), isTrue);
    });

    test('gruppi facoltativi (min 0) non scelti: nessun problema', () {
      final c = const ProductChoice().toggle(formato, 'doppio');
      expect(c.validate(burger), isEmpty);
    });

    test('oltre il massimo -> tooMany (dati arrivati da fuori)', () {
      const c = ProductChoice(selected: {
        'gf': {'single'},
        'ge': {'bacon', 'cheese', 'uovo'},
      });
      expect(c.validate(burger), [const GroupProblem('ge', GroupProblemKind.tooMany, 2)]);
    });

    test('minimo maggiore di 1', () {
      const p = MenuProduct(id: 'x', categoryId: 'c', name: 'X', priceCents: 0, groups: [
        OptionGroup(id: 'g', name: 'Due salse', minSelect: 2, maxSelect: 3, options: [
          MenuOption(id: 'a', name: 'A'),
          MenuOption(id: 'b', name: 'B'),
        ]),
      ]);
      final g = p.groups.single;
      final one = const ProductChoice().toggle(g, 'a');
      expect(one.validate(p), [const GroupProblem('g', GroupProblemKind.tooFew, 2)]);
      expect(one.toggle(g, 'b').validate(p), isEmpty);
    });

    test('quantità fuori limite non valida', () {
      const c = ProductChoice(selected: {
        'gf': {'single'}
      }, quantity: 0);
      expect(c.isValid(burger), isFalse);
    });
  });

  group('toggle', () {
    test('multiplo: si ferma al massimo, secondo tocco toglie', () {
      var c = const ProductChoice().toggle(extra, 'bacon').toggle(extra, 'cheese');
      expect(c.selectedIn('ge'), {'bacon', 'cheese'});
      c = c.toggle(extra, 'uovo');
      expect(c.selectedIn('ge'), {'bacon', 'cheese'});
      c = c.toggle(extra, 'bacon').toggle(extra, 'uovo');
      expect(c.selectedIn('ge'), {'cheese', 'uovo'});
    });

    test('singolo obbligatorio: sostituisce, non si toglie', () {
      var c = const ProductChoice().toggle(formato, 'single').toggle(formato, 'doppio');
      expect(c.selectedIn('gf'), {'doppio'});
      c = c.toggle(formato, 'doppio');
      expect(c.selectedIn('gf'), {'doppio'});
    });

    test('singolo facoltativo: sostituisce e si toglie', () {
      var c = const ProductChoice().toggle(pane, 'gf-bread').toggle(pane, 'integrale');
      expect(c.selectedIn('gp'), {'integrale'});
      c = c.toggle(pane, 'integrale');
      expect(c.selectedIn('gp'), isEmpty);
    });

    test('ingredienti: solo i rimovibili risultano tolti', () {
      final c = const ProductChoice().toggleIngredient('cipolla').toggleIngredient('pane-base');
      expect(c.removedIngredients(burger).map((i) => i.id), ['cipolla']);
      expect(c.toggleIngredient('cipolla').removedIngredients(burger), isEmpty);
    });

    test('quantità 1..20', () {
      expect(const ProductChoice().withQuantity(0).quantity, 1);
      expect(const ProductChoice().withQuantity(25).quantity, 20);
      expect(const ProductChoice().withQuantity(7).quantity, 7);
    });

    test('opzioni scelte nell ordine dei gruppi', () {
      final c = const ProductChoice().toggle(pane, 'integrale').toggle(formato, 'doppio');
      expect(c.selectedOptions(burger).map((o) => o.id), ['doppio', 'integrale']);
    });
  });
}
