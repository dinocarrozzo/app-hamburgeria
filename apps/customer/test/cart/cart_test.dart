import 'dart:convert';

import 'package:customer/cart/add_to_cart.dart';
import 'package:customer/cart/cart_controller.dart';
import 'package:customer/cart/cart_models.dart';
import 'package:customer/core/key_value_store.dart';
import 'package:customer/menu/menu_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/menu_fixtures.dart';

ProductSelection bacon({int qty = 1, bool doppio = true, bool noCipolla = true, String loc = lequileId}) =>
    ProductSelection(
      locationId: loc,
      locationName: loc == lequileId ? 'Lequile' : 'Lecce',
      productId: bigBaconId,
      name: 'BigBacon Cheese',
      unitPriceCents: 900 + (doppio ? 400 : 0),
      quantity: qty,
      options: [doppio ? (id: 'o-doppio', name: 'Doppio burger', priceCents: 400) : (id: 'o-single', name: 'Single burger', priceCents: 0)],
      removedIngredients: [if (noCipolla) (id: 'i-cipolla', name: 'Cipolla rossa caramellata')],
    );

const cokeSel = ProductSelection(
    locationId: lequileId, locationName: 'Lequile', productId: cocaId, name: 'Coca Cola', unitPriceCents: 250, quantity: 2);

ProviderContainer container(MemoryKeyValueStore store) {
  final c = ProviderContainer(overrides: [keyValueStoreProvider.overrideWithValue(store)]);
  addTearDown(c.dispose);
  return c;
}

void main() {
  group('CartLine e Cart', () {
    test('prezzo: (prodotto + aggiunte) × quantità; subtotale e numero di pezzi', () {
      final store = MemoryKeyValueStore();
      final c = container(store);
      c.read(cartProvider.notifier).add(bacon(qty: 2));
      c.read(cartProvider.notifier).add(cokeSel);
      final cart = c.read(cartProvider);
      expect(cart.lines.first.unitPriceCents, 900);
      expect(cart.lines.first.eachCents, 1300);
      expect(cart.subtotalCents, 2 * 1300 + 2 * 250);
      expect(cart.itemCount, 4);
    });

    test('stessa riga (stesse scelte in qualunque ordine) si somma; scelte diverse no', () {
      final c = container(MemoryKeyValueStore());
      final n = c.read(cartProvider.notifier);
      n.add(bacon());
      n.add(bacon(qty: 2));
      n.add(bacon(noCipolla: false));
      expect(c.read(cartProvider).lines.map((l) => l.quantity), [3, 1]);
    });

    test('righe per place_order', () {
      final line = CartLine.fromJson(jsonDecode(jsonEncode(const CartLine(
        productId: 'p',
        name: 'P',
        unitPriceCents: 100,
        quantity: 2,
        options: [CartOption(id: 'o1', name: 'O')],
        removedIngredients: [CartIngredient(id: 'i1', name: 'I')],
      ).toJson())) as Map<String, dynamic>);
      expect(line.toOrderItem(), {
        'product_id': 'p',
        'quantity': 2,
        'option_ids': ['o1'],
        'removed_ingredient_ids': ['i1'],
      });
    });
  });

  group('CartController', () {
    test('salvato sul telefono a ogni modifica e riletto', () {
      final store = MemoryKeyValueStore();
      container(store).read(cartProvider.notifier).add(bacon());
      expect(store.values[cartStoreKey], isNotNull);
      final again = container(store).read(cartProvider);
      expect(again.locationId, lequileId);
      expect(again.locationName, 'Lequile');
      expect(again.lines.single.options.single.id, 'o-doppio');
      expect(again.lines.single.removedIngredients.single.id, 'i-cipolla');
    });

    test('copia rovinata o di un altro formato -> carrello vuoto', () {
      expect(container(MemoryKeyValueStore({cartStoreKey: '{rotto'})).read(cartProvider).isEmpty, isTrue);
      expect(
          container(MemoryKeyValueStore({cartStoreKey: jsonEncode({'version': 99, 'lines': []})}))
              .read(cartProvider)
              .isEmpty,
          isTrue);
    });

    test("un carrello è di una sede: un'altra sede chiede conferma, con replaceCart svuota", () {
      final c = container(MemoryKeyValueStore());
      final n = c.read(cartProvider.notifier);
      expect(n.add(bacon()), AddToCartResult.added);
      expect(n.add(bacon(loc: lecceId)), AddToCartResult.otherLocation);
      expect(c.read(cartProvider).locationId, lequileId);
      expect(n.add(bacon(loc: lecceId), replaceCart: true), AddToCartResult.added);
      expect(c.read(cartProvider).locationId, lecceId);
      expect(c.read(cartProvider).lines.single.quantity, 1);
    });

    test('quantità, rimozione e svuotamento (che toglie anche la chiave in sospeso)', () {
      final store = MemoryKeyValueStore({pendingOrderStoreKey: '{"key":"k","fingerprint":"f"}'});
      final c = container(store);
      final n = c.read(cartProvider.notifier);
      n.add(bacon());
      n.add(cokeSel);
      n.setQuantity(0, 5);
      expect(c.read(cartProvider).lines.first.quantity, 5);
      n.setQuantity(0, 99);
      expect(c.read(cartProvider).lines.first.quantity, 20);
      n.remove(0);
      expect(c.read(cartProvider).lines.single.productId, cocaId);
      expect(store.values[pendingOrderStoreKey], isNotNull);
      n.setQuantity(0, 0);
      expect(c.read(cartProvider).isEmpty, isTrue);
      expect(store.values.containsKey(cartStoreKey), isFalse);
      expect(store.values.containsKey(pendingOrderStoreKey), isFalse);
    });

    test('pieno: oltre 20 pezzi per riga o 50 righe', () {
      final c = container(MemoryKeyValueStore());
      final n = c.read(cartProvider.notifier);
      expect(n.add(bacon(qty: 20)), AddToCartResult.added);
      expect(n.add(bacon()), AddToCartResult.full);
      for (var i = 1; i < 50; i++) {
        n.add(ProductSelection(
            locationId: lequileId, productId: 'p$i', name: 'P$i', unitPriceCents: 100, quantity: 1));
      }
      expect(c.read(cartProvider).lines.length, 50);
      expect(n.add(cokeSel), AddToCartResult.full);
    });
  });

  group('riconciliazione con il menu attuale', () {
    Cart cartOf(List<CartLine> lines) => Cart(locationId: lequileId, locationName: 'Lequile', lines: lines);
    const baconLine = CartLine(
      productId: bigBaconId,
      name: 'BigBacon Cheese',
      unitPriceCents: 800, // prezzo vecchio
      quantity: 1,
      options: [CartOption(id: 'o-doppio', name: 'Doppio', priceCents: 400)],
      removedIngredients: [CartIngredient(id: 'i-cipolla', name: 'Cipolla')],
    );

    test('prezzi ricalcolati dal menu, righe valide tenute', () {
      final r = reconcileCart(cartOf([baconLine]), lequileMenu);
      expect(r.removedNames, isEmpty);
      expect(r.pricesChanged, isTrue);
      expect(r.cart.lines.single.unitPriceCents, 900);
      expect(r.cart.lines.single.options.single.name, 'Doppio burger');
    });

    test('anche il prezzo delle aggiunte si ricalcola dal menu (M23)', () {
      const line = CartLine(
        productId: bigBaconId,
        name: 'BigBacon Cheese',
        unitPriceCents: 900, // prodotto già al prezzo giusto
        quantity: 2,
        options: [CartOption(id: 'o-doppio', name: 'Doppio burger', priceCents: 300)], // aggiunta vecchia
      );
      final r = reconcileCart(cartOf([line]), lequileMenu);
      expect(r.pricesChanged, isTrue);
      expect(r.cart.lines.single.options.single.priceCents, 400);
      expect(r.cart.lines.single.totalCents, 2600);
    });

    test('tolte: prodotto sparito, opzione sparita, ingrediente non più rimovibile, gruppo obbligatorio non scelto',
        () {
      final lines = [
        const CartLine(productId: 'sparito', name: 'Mostro', unitPriceCents: 100, quantity: 1),
        const CartLine(
            productId: bigBaconId,
            name: 'BigBacon A',
            unitPriceCents: 900,
            quantity: 1,
            options: [CartOption(id: 'o-tolta', name: 'X')]),
        const CartLine(
            productId: bigBaconId,
            name: 'BigBacon B',
            unitPriceCents: 900,
            quantity: 1,
            options: [CartOption(id: 'o-single', name: 'Single')],
            removedIngredients: [CartIngredient(id: 'i-pane', name: 'Pane')]),
        const CartLine(productId: bigBaconId, name: 'BigBacon C', unitPriceCents: 900, quantity: 1),
        const CartLine(productId: cocaId, name: 'Coca Cola', unitPriceCents: 250, quantity: 1),
      ];
      final r = reconcileCart(cartOf(lines), lequileMenu);
      expect(r.removedNames, ['Mostro', 'BigBacon A', 'BigBacon B', 'BigBacon C']);
      expect(r.cart.lines.single.productId, cocaId);
      expect(r.pricesChanged, isFalse);
    });

    test('menu di un\'altra sede: nessun cambio; tutto tolto -> carrello vuoto', () {
      final cart = cartOf([baconLine]);
      expect(reconcileCart(cart, lecceMenu).changed, isFalse);
      final r = reconcileCart(cart, const Menu(locationId: lequileId, categories: []));
      expect(r.cart.isEmpty, isTrue);
      expect(r.cart.locationId, isNull);
    });
  });
}
