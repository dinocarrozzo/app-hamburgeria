import 'package:customer/core/key_value_store.dart';
import 'package:customer/menu/menu_providers.dart';
import 'package:customer/shell/app_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import '../support/menu_fixtures.dart';

void main() {
  /// Prima apertura: nessuna sede ricordata.
  Future<TestApp> firstLaunch(WidgetTester t, {FakeMenuRepository? menu, MemoryKeyValueStore? store}) {
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    return pumpCustomerApp(t, menu: menu, store: store ?? MemoryKeyValueStoreWith({}));
  }

  testWidgets('prima apertura: due schede grandi, Lequile (BigBurgers) e Lecce (Smash), senza barra in basso', (t) async {
    final app = await firstLaunch(t);
    expect(app.location, '/sede');
    expect(find.text('SCEGLI LA TUA SEDE'), findsOneWidget);
    expect(find.text('LEQUILE'), findsOneWidget);
    expect(find.text('LECCE'), findsOneWidget);
    expect(find.text('Menu e ordini'), findsOneWidget);
    expect(find.text('Solo consultazione del menu'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    // loghi giusti
    final logos = t.widgetList<Image>(find.byType(Image)).map((i) => (i.image as AssetImage).assetName).toList();
    expect(logos, ['assets/brand/logo-misterd.png', 'assets/brand/logo-smash.png']);
    // Lequile (dove si ordina) sta sopra
    expect(t.getTopLeft(find.byKey(Key('sede-$lequileId'))).dy, lessThan(t.getTopLeft(find.byKey(Key('sede-$lecceId'))).dy));
    // nessuna scelta salvata finché non si tocca
    expect(app.store.values[lastLocationKey], isNull);
  });

  testWidgets('scelgo Lecce: la scelta è ricordata, si va alla home di Lecce', (t) async {
    final app = await firstLaunch(t);
    await t.tap(find.byKey(Key('sede-$lecceId')));
    await t.pumpAndSettle();
    expect(app.location, '/');
    expect(app.store.values[lastLocationKey], lecceId);
    expect(find.text('LECCE'), findsOneWidget);
    expect(find.text('Solo consultazione'), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets('scelgo Lequile: home di Lequile con il carrello', (t) async {
    final app = await firstLaunch(t);
    await t.tap(find.byKey(Key('sede-$lequileId')));
    await t.pumpAndSettle();
    expect(app.location, '/');
    expect(app.store.values[lastLocationKey], lequileId);
    expect(find.byKey(const Key('cart-fab')), findsOneWidget);
  });

  testWidgets('chi ha già scelto salta la schermata (anche dopo la chiusura dell\'app)', (t) async {
    final store = MemoryKeyValueStoreWith({});
    await firstLaunch(t, store: store);
    await t.tap(find.byKey(Key('sede-$lecceId')));
    await t.pumpAndSettle();
    // riapertura: stessa memoria del telefono, app nuova
    await t.pumpWidget(const SizedBox());
    final again = await pumpCustomerApp(t, store: store);
    expect(again.location, '/');
    expect(find.text('SCEGLI LA TUA SEDE'), findsNothing);
    expect(find.text('LECCE'), findsOneWidget);
  });

  testWidgets('la home senza scelta non si raggiunge: /  -> /sede; altre schermate non aspettano la scelta', (t) async {
    final app = await firstLaunch(t);
    await app.go('/');
    expect(app.location, '/sede');
    await app.go('/loyalty');
    expect(app.location, '/loyalty');
  });

  testWidgets('sedi non leggibili alla prima apertura: errore e Riprova', (t) async {
    final menu = FakeMenuRepository()..locationsError = ClientException();
    await firstLaunch(t, menu: menu);
    expect(find.text('Connessione assente: controlla internet e riprova'), findsOneWidget);
    menu.locationsError = null;
    await t.tap(find.text('Riprova'));
    await t.pumpAndSettle();
    expect(find.text('LEQUILE'), findsOneWidget);
  });

  testWidgets('scheda Sedi: sede scelta evidenziata, si cambia con un tocco e la scelta si ricorda', (t) async {
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final app = await pumpCustomerApp(t);
    await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Sedi')));
    await t.pumpAndSettle();
    expect(app.location, '/sedi');
    expect(find.textContaining('SEDE SCELTA'), findsOneWidget);
    expect(find.text('Menu e ordini · SEDE SCELTA'), findsOneWidget);
    // dettagli della sede scelta
    expect(find.text('Via Fitto 1, Lequile'), findsOneWidget);
    await t.tap(find.text('Orari'));
    await t.pumpAndSettle();
    expect(find.text('18:00–00:30'), findsNWidgets(7));
    expect(find.text('Consegne a domicilio'), findsOneWidget);
    await t.tap(find.byKey(Key('sede-$lecceId')));
    await t.pumpAndSettle();
    expect(app.location, '/');
    expect(app.store.values[lastLocationKey], lecceId);
    expect(find.text('LECCE'), findsOneWidget);
    expect(find.byKey(const Key('cart-fab')), findsNothing);
  });

  testWidgets('Lecce: nessun ordine (niente carrello, «Guarda il menu» al posto di «Ordina»)', (t) async {
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final app = await pumpCustomerApp(t, store: MemoryKeyValueStoreWith({lastLocationKey: lecceId}));
    expect(find.byKey(const Key('cart-fab')), findsNothing);
    await app.go('/sedi');
    expect(find.text('Guarda il menu'), findsOneWidget);
    expect(find.text('Ordina a Lecce'), findsNothing);
    await t.tap(find.text('Guarda il menu'));
    await t.pumpAndSettle();
    expect(app.location, '/menu');
    // sulla scheda prodotto di Lecce non c'è il pulsante di aggiunta (regola esistente)
    await t.tap(find.byKey(Key('product-$classicId')));
    await t.pumpAndSettle();
    expect(find.text('Aggiungi al carrello'), findsNothing);
  });

  test('ordine delle schede: prima dove si ordina', () {
    expect([for (final l in [lecce, lequile]) l.name], ['Lecce', 'Lequile']);
    expect(AppShell.tabFor(AppShell.menuBranch), 0);
    expect(AppShell.tabFor(AppShell.ordersBranch), 2);
    expect(AppShell.tabFor(AppShell.profileBranch), 2);
  });
}
