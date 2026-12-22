// Correzioni dopo la revisione del Blocco C (decisions §23.1): sede della scheda Menu,
// via d'uscita dalle pagine aperte da collegamento, ricerca del prodotto senza sede,
// avvisi offline sulla scheda prodotto, testi.
import 'package:customer/menu/menu_models.dart';
import 'package:customer/menu/menu_providers.dart';
import 'package:customer/menu/product_lookup.dart';
import 'package:customer/menu/product_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import '../support/harness.dart';
import '../support/menu_fixtures.dart';

void tall(WidgetTester t) {
  t.view.physicalSize = const Size(800, 2400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Future<void> tapTab(WidgetTester t, String label) async {
  await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
  await t.pumpAndSettle();
}

void main() {
  group('M1 scheda Menu segue la sede scelta', () {
    testWidgets('«Ordina a Lequile» -> Home -> scelgo Lecce -> la scheda Menu mostra Lecce', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t);
      await tapTab(t, 'Sedi');
      await t.tap(find.text('Ordina a Lequile'));
      await t.pumpAndSettle();
      expect(find.text('Menu · Lequile'), findsOneWidget);
      expect(app.location, '/menu');
      await tapTab(t, 'Sedi');
      await t.tap(find.byKey(const Key('sede-$lecceId')));
      await t.pumpAndSettle();
      expect(app.location, '/');
      await t.tap(find.byKey(const Key('home-tile-menu')));
      await t.pumpAndSettle();
      expect(find.text('Menu · Lecce'), findsOneWidget);
      expect(find.text('Classic'), findsOneWidget);
    });

    testWidgets('collegamento al menu di una sede: diventa la sede scelta, indirizzo pulito', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t);
      await app.go('/menu?location=$lecceId');
      expect(app.location, '/menu');
      expect(app.container.read(selectedLocationIdProvider), lecceId);
      expect(app.store.values[lastLocationKey], lecceId);
      await tapTab(t, 'Home');
      expect(find.text('LECCE'), findsOneWidget);
    });
    testWidgets('sede sconosciuta nell\'indirizzo: resta la sede scelta (Lecce), indirizzo invariato', (t) async {
      tall(t);
      const unknown = '99999999-0000-4000-8000-000000000000';
      final store = MemoryKeyValueStoreWith({lastLocationKey: lecceId});
      final app = await pumpCustomerApp(t, store: store);
      await app.go('/menu?location=$unknown');
      expect(find.text('Menu · Lecce'), findsOneWidget);
      expect(app.location, '/menu?location=$unknown');
      expect(app.container.read(selectedLocationIdProvider), lecceId);
    });
  });

  group('A1 via d\'uscita', () {
    testWidgets('prodotto aperto da collegamento: pulsante Home', (t) async {
      final app = await pumpCustomerApp(t, links: FakeLinkSource(initial: 'hamburgeria://product/$cocaId'));
      expect(app.location, '/product/$cocaId');
      expect(find.text('Coca Cola'), findsWidgets);
      expect(app.router.canPop(), isFalse);
      await t.tap(find.byKey(const Key('go-home')));
      await t.pumpAndSettle();
      expect(app.location, '/');
    });

    testWidgets('prodotto aperto dal menu: freccia indietro, niente pulsante Home', (t) async {
      final app = await pumpCustomerApp(t);
      await app.go('/menu');
      await t.tap(find.text('BigBacon Cheese'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('go-home')), findsNothing);
      app.router.pop();
      await t.pumpAndSettle();
      expect(app.location, '/menu');
    });

    testWidgets('promozione da collegamento: pulsante Home; il suo prodotto si apre sopra (si torna)', (t) async {
      final app = await pumpCustomerApp(t, links: FakeLinkSource(initial: 'hamburgeria://promo/$promoId'));
      expect(find.byKey(const Key('go-home')), findsOneWidget);
      await t.tap(find.byKey(const Key('promo-action')));
      await t.pumpAndSettle();
      expect(app.location, '/product/$bigBaconId');
      expect(find.byKey(const Key('go-home')), findsNothing);
      app.router.pop();
      await t.pumpAndSettle();
      expect(app.location, '/promo/$promoId');
      await t.tap(find.byKey(const Key('go-home')));
      await t.pumpAndSettle();
      expect(app.location, '/');
    });

    testWidgets('novità da collegamento: indietro all\'elenco, poi pulsante Home', (t) async {
      final app = await pumpCustomerApp(t, links: FakeLinkSource(initial: 'hamburgeria://news/$newsId'));
      expect(find.byKey(const Key('go-home')), findsNothing);
      app.router.pop();
      await t.pumpAndSettle();
      expect(app.location, '/news');
      await t.tap(find.byKey(const Key('go-home')));
      await t.pumpAndSettle();
      expect(app.location, '/');
    });

    testWidgets('punti aperti direttamente: pulsante Home', (t) async {
      final app = await pumpCustomerApp(t);
      await app.go('/loyalty');
      await t.tap(find.byKey(const Key('go-home')));
      await t.pumpAndSettle();
      expect(app.location, '/');
    });
  });

  group('B5 collegamento al prodotto senza sede', () {
    Location loc(String id, {bool orders = true}) =>
        Location(id: id, name: id, address: '', openingHours: const {}, ordersSupported: orders);

    test('productSearchOrder: sede indicata, poi dove si ordina (scelta prima), poi le altre', () {
      final a = loc('a', orders: false), b = loc('b'), c = loc('c'), d = loc('d', orders: false);
      List<String> ids(List<Location> l) => [for (final x in l) x.id];
      expect(ids(productSearchOrder([a, b, c, d], null, null)), ['b', 'c', 'a', 'd']);
      expect(ids(productSearchOrder([a, b, c, d], null, 'c')), ['c', 'b', 'a', 'd']);
      expect(ids(productSearchOrder([a, b, c, d], null, 'd')), ['b', 'c', 'd', 'a']);
      expect(ids(productSearchOrder([a, b, c, d], 'a', 'c')), ['a', 'c', 'b', 'd']);
      expect(ids(productSearchOrder([a, b], 'sconosciuta', null)), ['b', 'a']);
    });

    testWidgets('venduto a Lecce e a Lequile, sede scelta Lecce: si apre Lequile (si ordina)', (t) async {
      tall(t);
      final menu = FakeMenuRepository(
        menus: {
          lecceId: const Menu(
            locationId: lecceId,
            categories: [
              MenuCategory(id: 'b', name: 'Bevande', products: [coca]),
            ],
          ),
          lequileId: lequileMenu,
        },
      );
      final store = MemoryKeyValueStoreWith({lastLocationKey: lecceId});
      final app = await pumpCustomerApp(
        t,
        menu: menu,
        store: store,
        links: FakeLinkSource(initial: 'hamburgeria://product/$cocaId'),
      );
      expect(app.location, '/product/$cocaId');
      expect(find.text('Lequile'), findsOneWidget);
      expect(find.byKey(const Key('add-to-cart')), findsOneWidget);
    });
  });

  group('B3 prodotto senza rete', () {
    testWidgets('menu non leggibile e nessuna copia: «Connessione assente», non «non più disponibile»', (t) async {
      final menu = FakeMenuRepository()..menuError = ClientException();
      final app = await pumpCustomerApp(t, menu: menu);
      await app.go('/product/$cocaId');
      expect(find.text('Connessione assente: controlla internet e riprova'), findsOneWidget);
      expect(find.text('Questo prodotto non è più disponibile'), findsNothing);
    });

    testWidgets('copia salvata: prodotto con avviso «aggiornato al»', (t) async {
      tall(t);
      final store = MemoryKeyValueStoreWith({});
      final app = await pumpCustomerApp(t, store: store);
      await app.go('/product/$cocaId?location=$lequileId');
      expect(find.byKey(const Key('product-stale')), findsNothing);
      await t.pumpWidget(const SizedBox());
      final offline = FakeMenuRepository()..menuError = ClientException();
      final again = await pumpCustomerApp(t, menu: offline, store: store);
      await again.go('/product/$cocaId?location=$lequileId');
      expect(find.byKey(const Key('product-stale')), findsOneWidget);
      expect(find.text('Sei offline: il menu potrebbe non essere aggiornato (aggiornato al 16/12)'), findsOneWidget);
    });
  });

  group('B4 testi', () {
    test('ingredientPhrase: abbassa solo l\'iniziale delle parole normali', () {
      expect(ingredientPhrase('Cipolla rossa'), 'cipolla rossa');
      expect(ingredientPhrase('Salsa BBQ'), 'salsa BBQ');
      expect(ingredientPhrase('BBQ'), 'BBQ');
      expect(ingredientPhrase('cheddar'), 'cheddar');
      expect(ingredientPhrase(' Uovo '), 'uovo');
      expect(ingredientPhrase('X'), 'X');
    });

    testWidgets('«Senza salsa BBQ» nella scheda', (t) async {
      tall(t);
      const p = MenuProduct(
        id: 'ffffffff-0000-4000-8000-000000000000',
        categoryId: 'x',
        name: 'Test',
        priceCents: 500,
        ingredients: [Ingredient(id: 'i', name: 'Salsa BBQ')],
      );
      final menu = FakeMenuRepository(
        menus: {
          lequileId: const Menu(
            locationId: lequileId,
            categories: [
              MenuCategory(id: 'x', name: 'X', products: [p]),
            ],
          ),
        },
      );
      final app = await pumpCustomerApp(t, menu: menu);
      await app.go('/product/${p.id}?location=$lequileId');
      expect(find.text('Senza salsa BBQ'), findsOneWidget);
    });

    testWidgets('gruppo obbligatorio senza opzioni: «non disponibile», non «Scegli»', (t) async {
      tall(t);
      const broken = MenuProduct(
        id: 'eeeeeeee-0000-4000-8000-000000000000',
        categoryId: 'x',
        name: 'Rotto',
        priceCents: 500,
        groups: [OptionGroup(id: 'g', name: 'Gusto', minSelect: 1, maxSelect: 1, options: [])],
      );
      final menu = FakeMenuRepository(
        menus: {
          lequileId: const Menu(
            locationId: lequileId,
            categories: [
              MenuCategory(id: 'x', name: 'X', products: [broken]),
            ],
          ),
        },
      );
      final app = await pumpCustomerApp(t, menu: menu);
      await app.go('/product/${broken.id}?location=$lequileId');
      expect(find.byKey(const Key('product-blocked')), findsOneWidget);
      expect(find.text('Prodotto non disponibile al momento'), findsOneWidget);
      expect(find.textContaining('Scegli'), findsNothing);
    });
  });
}
