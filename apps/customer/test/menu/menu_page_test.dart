import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import '../support/menu_fixtures.dart';

/// Testo con questa etichetta per i lettori di schermo.
Finder spoken(String label) => find.byWidgetPredicate((w) => w is Text && w.semanticsLabel == label);

void main() {
  testWidgets('Lequile: categorie a schede, prodotti con prezzo, nessun avviso', (t) async {
    final app = await pumpCustomerApp(t);
    await app.go('/menu?location=$lequileId');
    expect(find.text('Menu · Lequile'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Special Burgers'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Panini fai da te'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Bevande'), findsOneWidget);
    expect(find.text('BigBacon Cheese'), findsOneWidget);
    expect(find.text('9 €'), findsOneWidget);
    expect(spoken('9 euro'), findsOneWidget);
    expect(find.byKey(const Key('menu-notice-readOnly')), findsNothing);
    expect(find.byKey(const Key('image-placeholder')), findsWidgets);
    await t.tap(find.widgetWithText(Tab, 'Bevande'));
    await t.pumpAndSettle();
    expect(find.text('Coca Cola'), findsOneWidget);
    expect(find.text('2,50 €'), findsOneWidget);
  });

  testWidgets('Lecce: avviso fisso di sola consultazione, nessun pulsante di aggiunta', (t) async {
    final app = await pumpCustomerApp(t);
    await app.go('/menu?location=$lecceId');
    expect(find.text('Menu · Lecce'), findsOneWidget);
    expect(find.text('Il menu di questa sede è solo da consultare'), findsOneWidget);
    expect(find.text('Classic'), findsOneWidget);
    expect(find.textContaining('Aggiungi'), findsNothing);
    expect(find.byIcon(Icons.add_shopping_cart), findsNothing);
    await t.tap(find.text('Classic'));
    await t.pumpAndSettle();
    expect(app.location, '/product/$classicId?location=$lecceId');
    expect(find.text('Il menu di questa sede è solo da consultare'), findsOneWidget);
    expect(find.byKey(const Key('add-to-cart')), findsNothing);
    expect(find.textContaining('Aggiungi'), findsNothing);
    expect(find.byKey(const Key('qty-plus')), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byType(Radio<String>), findsNothing);
    // prezzi delle aggiunte comunque visibili
    expect(find.text('+3 €'), findsOneWidget);
  });

  testWidgets('cambio sede dal menu: indirizzo e scelta aggiornati', (t) async {
    final app = await pumpCustomerApp(t);
    await app.go('/menu');
    expect(find.text('Menu · Lequile'), findsOneWidget);
    await t.tap(find.byKey(const Key('location-$lecceId')));
    await t.pumpAndSettle();
    expect(app.location, '/menu');
    expect(find.text('Menu · Lecce'), findsOneWidget);
    expect(find.text('Smashburger'), findsOneWidget);
  });

  testWidgets('sede sconosciuta nell indirizzo: si usa la sede scelta', (t) async {
    final app = await pumpCustomerApp(t);
    await app.go('/menu?location=99999999-0000-4000-8000-000000000000');
    expect(find.text('Menu · Lequile'), findsOneWidget);
  });

  testWidgets('sospesa: avviso «ordini sospesi»', (t) async {
    final menu = FakeMenuRepository(locations: [lecce, copyLocation(lequile, ordersEnabled: false)]);
    final app = await pumpCustomerApp(t, menu: menu);
    await app.go('/menu?location=$lequileId');
    expect(find.byKey(const Key('menu-notice-suspended')), findsOneWidget);
  });

  testWidgets('offline con copia: avviso e menu salvato', (t) async {
    final menu = FakeMenuRepository();
    final app = await pumpCustomerApp(t, menu: menu);
    await app.go('/menu?location=$lequileId');
    expect(find.byKey(const Key('menu-stale')), findsNothing);
    menu.menuError = ClientException();
    // ricarica con il trascinamento
    await t.fling(find.text('BigBacon Cheese'), const Offset(0, 400), 1000);
    await t.pumpAndSettle();
    expect(find.text('Sei offline: il menu potrebbe non essere aggiornato (aggiornato al 16/12)'), findsOneWidget);
    expect(find.text('BigBacon Cheese'), findsOneWidget);
  });

  testWidgets('menu non leggibile senza copia: errore e Riprova', (t) async {
    final menu = FakeMenuRepository()..menuError = StateError('PGRST interno');
    final app = await pumpCustomerApp(t, menu: menu);
    await app.go('/menu?location=$lequileId');
    expect(find.text('Qualcosa non ha funzionato. Riprova tra poco.'), findsOneWidget);
    expect(find.textContaining('PGRST'), findsNothing);
    menu.menuError = null;
    await t.tap(find.text('Riprova'));
    await t.pumpAndSettle();
    expect(find.text('BigBacon Cheese'), findsOneWidget);
  });

  testWidgets('menu vuoto', (t) async {
    final menu = FakeMenuRepository(menus: {});
    final app = await pumpCustomerApp(t, menu: menu);
    await app.go('/menu?location=$lequileId');
    expect(find.text('Il menu di questa sede è vuoto per ora'), findsOneWidget);
  });
}
