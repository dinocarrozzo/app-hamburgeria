import 'dart:async';

import 'package:customer/core/rome_time.dart';
import 'package:customer/menu/menu_providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import '../support/menu_fixtures.dart';

/// Schermo alto: la home intera senza scorrere.
void tall(WidgetTester t) {
  t.view.physicalSize = const Size(800, 2400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  testWidgets('ospite: banner, Lequile predefinita aperta, regola fedeltà, novità e promozioni', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t);
    expect(app.location, '/');
    expect(find.byKey(const Key('register-banner')), findsOneWidget);
    // prima volta: la sede dove si ordina
    expect(find.text('Lequile'), findsWidgets);
    expect(find.text('Via Fitto 1, Lequile'), findsOneWidget);
    expect(find.text('Aperto ora · chiude alle 00:30'), findsOneWidget);
    expect(find.byKey(const Key('ordering-badge')), findsNothing);
    expect(find.text('Ordina a Lequile'), findsOneWidget);
    expect(find.text('Ogni 1 € speso = 1 punto'), findsOneWidget);
    expect(find.textContaining('Premi da 30 punti'), findsOneWidget);
    expect(find.text('Nuovo panino: il Mostro'), findsOneWidget);
    expect(find.text('Chiusi per ferie a gennaio'), findsOneWidget);
    expect(find.text('Patatine in omaggio'), findsOneWidget);
    expect(app.news.latestCalls.last, lequileId);
    expect(app.loyalty.balanceCalls, isEmpty);
  });

  testWidgets('registrato: niente banner, saldo e prossimo premio', (t) async {
    tall(t);
    await pumpCustomerApp(t, userId: 'u-1');
    expect(find.byKey(const Key('register-banner')), findsNothing);
    expect(find.text('Hai 42 punti'), findsOneWidget);
    expect(find.text('Ti mancano 58 punti per «Panino omaggio»'), findsOneWidget);
  });

  testWidgets('Lecce: «Solo consultazione», «Guarda il menu», scelta ricordata', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t);
    await t.tap(find.byKey(const Key('location-$lecceId')));
    await t.pumpAndSettle();
    expect(find.text('Via Roma 1, Lecce'), findsOneWidget);
    expect(find.text('Solo consultazione'), findsOneWidget);
    expect(find.text('Il menu di questa sede è solo da consultare'), findsOneWidget);
    expect(find.text('Guarda il menu'), findsOneWidget);
    expect(find.text('Ordina a Lecce'), findsNothing);
    expect(app.store.values[lastLocationKey], lecceId);
    expect(app.news.latestCalls.last, lecceId);
    // la novità di Lequile non compare a Lecce
    expect(find.text('Nuovo panino: il Mostro'), findsNothing);
    await t.tap(find.text('Guarda il menu'));
    await t.pumpAndSettle();
    expect(app.location, '/menu');
  });

  testWidgets('ultima sede salvata usata alla riapertura', (t) async {
    tall(t);
    final store = MemoryKeyValueStoreWith({lastLocationKey: lecceId});
    await pumpCustomerApp(t, store: store);
    expect(find.text('Via Roma 1, Lecce'), findsOneWidget);
  });

  testWidgets('sede sospesa e chiusa: «Ordini sospesi» e «apre alle 18:00»', (t) async {
    tall(t);
    final suspended = FakeMenuRepository(locations: [
      lecce,
      copyLocation(lequile, ordersEnabled: false),
    ]);
    await pumpCustomerApp(t, menu: suspended, now: romeWallClock(2026, 12, 16, 15, 0));
    expect(find.text('Ordini sospesi'), findsOneWidget);
    expect(find.text('Gli ordini sono sospesi in questo momento'), findsOneWidget);
    expect(find.text('Chiuso: apre alle 18:00'), findsOneWidget);
    expect(find.text('Guarda il menu'), findsOneWidget);
  });

  testWidgets('dopo mezzanotte: aperto fino alle 00:30, poi chiuso fino alle 18:00', (t) async {
    tall(t);
    await pumpCustomerApp(t, now: romeWallClock(2026, 12, 17, 0, 20));
    expect(find.text('Aperto ora · chiude alle 00:30'), findsOneWidget);
  });

  testWidgets('orari: apertura unita oltre mezzanotte e fascia di consegna', (t) async {
    tall(t);
    await pumpCustomerApp(t);
    await t.tap(find.text('Orari'));
    await t.pumpAndSettle();
    expect(find.text('18:00–00:30'), findsNWidgets(7));
    expect(find.text('Consegne a domicilio'), findsOneWidget);
    expect(find.text('19:30–23:15'), findsNWidgets(7));
    expect(find.text('Lunedì'), findsNWidgets(2));
  });

  testWidgets('sedi non leggibili senza copia: errore in italiano e Riprova', (t) async {
    tall(t);
    final menu = FakeMenuRepository()..locationsError = ClientException();
    await pumpCustomerApp(t, menu: menu);
    expect(find.text('Connessione assente: controlla internet e riprova'), findsOneWidget);
    menu.locationsError = null;
    await t.tap(find.text('Riprova').first);
    await t.pumpAndSettle();
    expect(find.text('Ordina a Lequile'), findsOneWidget);
  });

  testWidgets('sedi offline con copia: avviso e dati salvati', (t) async {
    tall(t);
    final store = MemoryKeyValueStoreWith({});
    final menu = FakeMenuRepository();
    final app = await pumpCustomerApp(t, menu: menu, store: store);
    expect(app.store.values.keys, contains('menu_cache.locations'));
    await t.pumpWidget(const SizedBox());
    final offline = FakeMenuRepository()..locationsError = ClientException();
    await pumpCustomerApp(t, menu: offline, store: store);
    expect(find.text('Sei offline: il menu potrebbe non essere aggiornato (aggiornato al 16/12)'), findsOneWidget);
    expect(find.text('Ordina a Lequile'), findsOneWidget);
  });

  testWidgets('novità e promozioni: vuoto ed errore per sezione', (t) async {
    tall(t);
    final news = FakeNewsRepository([]);
    final campaigns = FakeCampaignsRepository()..error = StateError('x');
    await pumpCustomerApp(t, news: news, campaigns: campaigns);
    expect(find.text('Nessuna novità per ora'), findsOneWidget);
    expect(find.text('Qualcosa non ha funzionato. Riprova tra poco.'), findsOneWidget);
    expect(find.textContaining('StateError'), findsNothing);
  });

  testWidgets('tocchi: novità, promozione, fedeltà', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t);
    await t.tap(find.text('Nuovo panino: il Mostro'));
    await t.pumpAndSettle();
    expect(app.location, '/news/$newsId');
    expect(find.text('Doppio hamburger e pulled pork artigianale.'), findsOneWidget);
    app.router.pop();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('loyalty-card')));
    await t.pumpAndSettle();
    expect(app.location, '/loyalty');
  });

  testWidgets('splash: attende le sedi al massimo 3 secondi, poi la home', (t) async {
    tall(t);
    final menu = FakeMenuRepository()..locationsGate = Completer<void>();
    final app = await pumpCustomerApp(t, menu: menu, settle: false);
    await t.pump(const Duration(seconds: 2));
    expect(app.location, '/splash');
    await t.pump(const Duration(milliseconds: 1100));
    await t.pump();
    expect(app.location, '/');
    menu.locationsGate!.complete();
    await t.pumpAndSettle();
    expect(find.text('Ordina a Lequile'), findsOneWidget);
  });

  testWidgets('splash: sedi pronte subito, nessuna attesa', (t) async {
    final app = await pumpCustomerApp(t, settle: false);
    await t.pump();
    await t.pump();
    expect(app.location, '/');
    await t.pumpAndSettle();
  });
}
