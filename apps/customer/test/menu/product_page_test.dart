import 'package:customer/cart/add_to_cart.dart';
import 'package:customer/cart/cart_controller.dart';
import 'package:customer/cart/cart_count.dart';
import 'package:customer/cart/cart_models.dart';
import 'package:customer/menu/menu_models.dart';
import 'package:customer/menu/product_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import '../support/menu_fixtures.dart';

FilledButton addButton(WidgetTester t) =>
    t.widget<FilledButton>(find.ancestor(of: find.text('Aggiungi al carrello'), matching: find.byWidgetPredicate((w) => w is FilledButton)));

String linePrice(WidgetTester t) =>
    t.widget<Text>(find.descendant(of: find.byKey(const Key('line-price')), matching: find.byType(Text))).data!;

void tall(WidgetTester t) {
  t.view.physicalSize = const Size(800, 2000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

/// Testo con questa etichetta per i lettori di schermo.
Finder spoken(String label) => find.byWidgetPredicate((w) => w is Text && w.semanticsLabel == label);

void main() {
  testWidgets('Formato: «Single burger» già scelto, «Aggiungi» attivo subito; Doppio cambia il prezzo', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t);
    await app.go('/product/$bigBaconId?location=$lequileId');
    expect(find.text('BigBacon Cheese'), findsWidgets);
    expect(find.text(allergyNotice), findsOneWidget);
    expect(find.text('Obbligatorio · scegli 1'), findsNothing);
    expect(find.text('obbligatorio'), findsNothing);
    expect(find.textContaining('Da scegliere'), findsNothing);
    expect(addButton(t).onPressed, isNotNull);
    expect(linePrice(t), 'Totale indicativo 9 €');
    await t.tap(find.text('Doppio burger +4 €'));
    await t.pumpAndSettle();
    expect(addButton(t).onPressed, isNotNull);
    expect(linePrice(t), 'Totale indicativo 13 €');
    // ingrediente rimovibile sì, non rimovibile no
    expect(find.text('Senza cipolla rossa caramellata'), findsOneWidget);
    expect(find.text('Senza pane'), findsNothing);
    await t.tap(find.text('Senza cipolla rossa caramellata'));
    await t.tap(find.byKey(const Key('qty-plus')));
    await t.pumpAndSettle();
    expect(spoken('Quantità 2'), findsOneWidget);
    expect(linePrice(t), 'Totale indicativo 26 €');
    expect(spoken('Totale indicativo 26 euro'), findsOneWidget);
    await t.tap(find.text('Aggiungi al carrello'));
    await t.pumpAndSettle();
    final s = app.added.single;
    expect(s.productId, bigBaconId);
    expect(s.locationId, lequileId);
    expect(s.unitPriceCents, 1300);
    expect(s.quantity, 2);
    expect(s.options.single.id, 'o-doppio');
    expect(s.removedIngredients.single.id, 'i-cipolla');
    // Blocco D: la riga è nel carrello vero
    expect(find.text('Aggiunto al carrello'), findsOneWidget);
    final line = app.container.read(cartProvider).lines.single;
    expect(line.eachCents, 1300);
    expect(line.quantity, 2);
    expect(app.container.read(cartItemCountProvider), 2);
  });

  testWidgets('massimo del gruppo: le altre caselle si disattivano', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t);
    await app.go('/product/$paninoId?location=$lequileId');
    // le domande facoltative partono chiuse: si aprono con un tocco
    expect(find.text('Funghi'), findsNothing);
    await t.tap(find.text('Condimenti a pagamento'));
    await t.tap(find.text('Pane'));
    await t.pumpAndSettle();
    expect(find.text('Facoltativo · fino a 2'), findsOneWidget);
    expect(find.text('Facoltativo · al massimo 1'), findsOneWidget);
    expect(addButton(t).onPressed, isNotNull); // nessun gruppo obbligatorio
    await t.tap(find.text('Funghi'));
    await t.tap(find.text('Bacon'));
    await t.pumpAndSettle();
    final uovo = t.widget<CheckboxListTile>(find.byKey(const Key('option-o-uovo')));
    expect(uovo.onChanged, isNull);
    await t.tap(find.text('Uovo'));
    await t.pumpAndSettle();
    expect(t.widget<CheckboxListTile>(find.byKey(const Key('option-o-uovo'))).value, isFalse);
    expect(linePrice(t), 'Totale indicativo 10 €');
    // pane senza glutine +3 €, singolo facoltativo che si toglie
    await t.tap(find.text('Pane senza glutine'));
    await t.pumpAndSettle();
    expect(linePrice(t), 'Totale indicativo 13 €');
    expect(spoken('più 3 euro'), findsOneWidget);
    await t.tap(find.text('Pane senza glutine'));
    await t.pumpAndSettle();
    expect(linePrice(t), 'Totale indicativo 10 €');
  });

  testWidgets('quantità 1..20', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t);
    await app.go('/product/$cocaId?location=$lequileId');
    expect(t.widget<IconButton>(find.byKey(const Key('qty-minus'))).onPressed, isNull);
    for (var i = 0; i < 25; i++) {
      await t.tap(find.byKey(const Key('qty-plus')), warnIfMissed: false);
      await t.pump();
    }
    await t.pumpAndSettle();
    expect(spoken('Quantità 20'), findsOneWidget);
    expect(t.widget<IconButton>(find.byKey(const Key('qty-plus'))).onPressed, isNull);
    expect(linePrice(t), 'Totale indicativo 50 €');
  });

  testWidgets('aggiunto davvero (Blocco D): messaggio e ritorno al menu', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t, addResult: AddToCartResult.added);
    await app.go('/menu?location=$lequileId');
    await t.tap(find.text('Bevande'));
    await t.pumpAndSettle();
    await t.tap(find.text('Coca Cola'));
    await t.pumpAndSettle();
    await t.tap(find.text('Aggiungi al carrello'));
    await t.pumpAndSettle();
    expect(find.text('Aggiunto al carrello'), findsOneWidget);
    expect(app.location, '/menu');
  });

  testWidgets("prodotto di un'altra sede: conferma prima di svuotare il carrello", (t) async {
    tall(t);
    final app = await pumpCustomerApp(t);
    app.container.read(cartProvider.notifier).replace(const Cart(
          locationId: lecceId,
          locationName: 'Lecce',
          lines: [CartLine(productId: classicId, name: 'Classic', unitPriceCents: 800, quantity: 1)],
        ));
    await app.go('/product/$cocaId?location=$lequileId');
    await t.tap(find.text('Aggiungi al carrello'));
    await t.pumpAndSettle();
    expect(find.text('Svuotare il carrello di Lecce?'), findsOneWidget);
    await t.tap(find.text('No, tienilo'));
    await t.pumpAndSettle();
    expect(app.container.read(cartProvider).locationId, lecceId);
    await t.tap(find.text('Aggiungi al carrello'));
    await t.pumpAndSettle();
    await t.tap(find.text('Svuota e aggiungi'));
    await t.pumpAndSettle();
    final cart = app.container.read(cartProvider);
    expect(cart.locationId, lequileId);
    expect(cart.lines.single.productId, cocaId);
  });

  testWidgets('sede sospesa: pulsante visibile ma disattivato, con avviso', (t) async {
    tall(t);
    final menu = FakeMenuRepository(locations: [lecce, copyLocation(lequile, ordersEnabled: false)]);
    final app = await pumpCustomerApp(t, menu: menu);
    await app.go('/product/$cocaId?location=$lequileId');
    expect(find.text('Gli ordini sono sospesi in questo momento'), findsOneWidget);
    expect(addButton(t).onPressed, isNull);
  });

  testWidgets('collegamento senza sede: trovato nella sede che lo vende', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t, links: null);
    app.links.controller.add('hamburgeria://product/$classicId');
    await t.pumpAndSettle();
    expect(app.location, '/product/$classicId');
    expect(find.text('Classic'), findsWidgets);
    expect(find.text('Lecce'), findsOneWidget);
    expect(find.byKey(const Key('add-to-cart')), findsNothing);
  });

  testWidgets('prodotto non più in vendita', (t) async {
    final app = await pumpCustomerApp(t);
    await app.go('/product/cccccccc-0000-4000-8000-000000000000');
    expect(find.text('Questo prodotto non è più disponibile'), findsOneWidget);
  });

  testWidgets('gruppo obbligatorio senza opzioni disponibili: non si può aggiungere', (t) async {
    tall(t);
    const broken = MenuProduct(id: 'eeeeeeee-0000-4000-8000-000000000000', categoryId: 'x', name: 'Rotto', priceCents: 500, groups: [
      OptionGroup(id: 'g', name: 'Gusto', minSelect: 1, maxSelect: 1, options: []),
    ]);
    final menu = FakeMenuRepository(menus: {
      lequileId: const Menu(locationId: lequileId, categories: [
        MenuCategory(id: 'x', name: 'X', products: [broken]),
      ]),
    });
    final app = await pumpCustomerApp(t, menu: menu);
    await app.go('/product/${broken.id}?location=$lequileId');
    expect(find.text('Al momento non disponibile'), findsOneWidget);
    expect(addButton(t).onPressed, isNull);
  });

  test('groupRuleText', () {
    OptionGroup g(int min, int max, int n) => OptionGroup(
        id: 'g', name: 'G', minSelect: min, maxSelect: max,
        options: [for (var i = 0; i < n; i++) MenuOption(id: '$i', name: '$i')]);
    expect(groupRuleText(g(1, 1, 3)), 'Obbligatorio · scegli 1');
    expect(groupRuleText(g(0, 3, 5)), 'Facoltativo · fino a 3');
    expect(groupRuleText(g(0, 14, 14)), 'Facoltativo · quanti vuoi');
    expect(groupRuleText(g(0, 1, 1)), 'Facoltativo · al massimo 1');
    expect(groupRuleText(g(2, 3, 5)), 'Obbligatorio · da 2 a 3');
    expect(groupRuleText(g(1, 9, 4)), 'Obbligatorio · almeno 1');
  });
}
