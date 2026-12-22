import 'package:customer/core/rome_time.dart';
import 'package:customer/home/table_booking.dart';
import 'package:customer/menu/menu_models.dart';
import 'package:customer/menu/menu_providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import '../support/menu_fixtures.dart';

void tall(WidgetTester t) {
  t.view.physicalSize = const Size(800, 2400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

const dolceId = 'd0d0d0d0-0000-4000-8000-000000000001';

/// Lequile come nei dati reali: con «Dolci».
final lequileWithDolci = Menu(locationId: lequileId, categories: [
  ...lequileMenu.categories,
  const MenuCategory(id: 'dolci', name: 'Dolci', sortOrder: 15, products: [
    MenuProduct(id: dolceId, categoryId: 'dolci', name: 'Tiramisù', priceCents: 450),
  ]),
]);

Finder tabLabel(String text) => find.descendant(of: find.byType(TabBar), matching: find.text(text));

void main() {
  group('tessere -> menu con il filtro della categoria', () {
    testWidgets('SPECIAL: solo la categoria Special Burgers', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t, menu: FakeMenuRepository(menus: {lequileId: lequileWithDolci, lecceId: lecceMenu}));
      await t.tap(find.byKey(const Key('home-tile-special')));
      await t.pumpAndSettle();
      expect(app.location, '/menu?section=special');
      expect(find.text('Special · Lequile'), findsOneWidget);
      expect(tabLabel('Special Burgers'), findsOneWidget);
      expect(tabLabel('Panini fai da te'), findsNothing);
      expect(tabLabel('Bevande'), findsNothing);
      expect(find.text('BigBacon Cheese'), findsOneWidget);
    });

    testWidgets('SPECIAL a Lecce: la categoria Smashburger', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t, store: MemoryKeyValueStoreWith({lastLocationKey: lecceId}));
      await t.tap(find.byKey(const Key('home-tile-special')));
      await t.pumpAndSettle();
      expect(app.location, '/menu?section=special');
      expect(tabLabel('Smashburger'), findsOneWidget);
      expect(find.text('Classic'), findsOneWidget);
    });

    testWidgets('MENÙ: tutto il menu, anche i panini fai da te', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t);
      await t.tap(find.byKey(const Key('home-tile-menu')));
      await t.pumpAndSettle();
      expect(app.location, '/menu');
      expect(find.text('Menu · Lequile'), findsOneWidget);
      for (final c in ['Special Burgers', 'Panini fai da te', 'Bevande']) {
        expect(tabLabel(c), findsOneWidget, reason: c);
      }
    });

    testWidgets('DOLCI: solo la categoria Dolci', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t, menu: FakeMenuRepository(menus: {lequileId: lequileWithDolci, lecceId: lecceMenu}));
      await t.tap(find.byKey(const Key('home-tile-dolci')));
      await t.pumpAndSettle();
      expect(app.location, '/menu?section=dolci');
      expect(tabLabel('Dolci'), findsOneWidget);
      expect(tabLabel('Special Burgers'), findsNothing);
      expect(find.text('Tiramisù'), findsOneWidget);
    });

    testWidgets('DOLCI in una sede senza dolci: lo dice e offre il menu intero', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t);
      await t.tap(find.byKey(const Key('home-tile-dolci')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('menu-section-empty')), findsOneWidget);
      expect(find.text('Nel menu di Lequile non ci sono Dolci'), findsOneWidget);
      await t.tap(find.byKey(const Key('menu-section-all')));
      await t.pumpAndSettle();
      expect(app.location, '/menu');
      expect(tabLabel('Special Burgers'), findsOneWidget);
    });

    testWidgets('FIDELITY CARD: schermata punti', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t);
      await t.tap(find.byKey(const Key('home-tile-fidelity')));
      await t.pumpAndSettle();
      expect(app.location, '/loyalty');
    });

    testWidgets('dal menu, la scheda Home riporta alla home', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t);
      await t.tap(find.byKey(const Key('home-tile-menu')));
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Home')));
      await t.pumpAndSettle();
      expect(app.location, '/');
    });
  });

  group('PRENOTA UN TAVOLO', () {
    testWidgets('senza telefono della sede il pulsante non appare', (t) async {
      tall(t);
      await pumpCustomerApp(t);
      expect(lequile.phone, isNull);
      expect(find.byKey(const Key('home-book-table')), findsNothing);
      expect(find.text('PRENOTA UN TAVOLO'), findsNothing);
    });

    testWidgets('telefono vuoto o spazi = nessun pulsante', (t) async {
      tall(t);
      final blank = Location.fromJson({...lequile.toJson(), 'phone': '   '});
      await pumpCustomerApp(t, menu: FakeMenuRepository(locations: [lecce, blank]));
      expect(find.byKey(const Key('home-book-table')), findsNothing);
    });

    testWidgets('con il telefono: scelta Chiama / WhatsApp, usa il numero della sede scelta', (t) async {
      tall(t);
      final repo = FakeMenuRepository(locations: [
        copyLocation(lecce, phone: '0832 111111'),
        copyLocation(lequile, phone: '+39 0832 123456'),
      ]);
      final app = await pumpCustomerApp(t, menu: repo);
      expect(find.text('PRENOTA UN TAVOLO'), findsOneWidget);
      await t.tap(find.byKey(const Key('home-book-table')));
      await t.pumpAndSettle();
      expect(find.text('Prenota un tavolo da Lequile'), findsOneWidget);
      expect(find.text('+39 0832 123456'), findsOneWidget);
      await t.tap(find.byKey(const Key('book-call')));
      await t.pumpAndSettle();
      expect(app.opener.opened.single.toString(), 'tel:+390832123456');

      app.opener.opened.clear();
      await t.tap(find.byKey(const Key('home-book-table')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('book-whatsapp')));
      await t.pumpAndSettle();
      final wa = app.opener.opened.single;
      expect(wa.host, 'wa.me');
      expect(wa.path, '/390832123456');
      expect(wa.queryParameters['text'], contains('tavolo'));
    });

    testWidgets('anche a Lecce (solo consultazione) si può prenotare un tavolo, col numero di Lecce', (t) async {
      tall(t);
      final repo = FakeMenuRepository(locations: [copyLocation(lecce, phone: '0832 111111'), lequile]);
      final app = await pumpCustomerApp(t, menu: repo, store: MemoryKeyValueStoreWith({lastLocationKey: lecceId}));
      await t.tap(find.byKey(const Key('home-book-table')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('book-call')));
      await t.pumpAndSettle();
      expect(app.opener.opened.single.toString(), 'tel:0832111111');
    });

    test('tel: e WhatsApp dal numero', () {
      expect(telUri('+39 0832 123-456')?.toString(), 'tel:+390832123456');
      expect(telUri('(0832) 12 34 56')?.toString(), 'tel:0832123456');
      expect(telUri(null), isNull);
      expect(telUri(''), isNull);
      expect(telUri('123'), isNull);
      expect(whatsappUri('+39 333 123 4567')?.toString(), 'https://wa.me/393331234567');
      // senza prefisso internazionale: Italia
      expect(whatsappUri('333 123 4567')?.toString(), 'https://wa.me/393331234567');
      expect(whatsappUri('0039 333 1234567')?.toString(), 'https://wa.me/393331234567');
      expect(whatsappUri('+44 20 7946 0958')?.toString(), 'https://wa.me/442079460958');
      expect(whatsappUri('abc'), isNull);
      expect(whatsappUri('0832123456', text: 'Ciao & grazie')?.toString(),
          'https://wa.me/390832123456?text=Ciao+%26+grazie');
    });
  });

  testWidgets('sede sospesa: le tessere restano (si consulta il menu)', (t) async {
    tall(t);
    final suspended = FakeMenuRepository(locations: [lecce, copyLocation(lequile, ordersEnabled: false)]);
    await pumpCustomerApp(t, menu: suspended, now: romeWallClock(2026, 12, 16, 15, 0));
    expect(find.byKey(const Key('home-tile-menu')), findsOneWidget);
  });
}
