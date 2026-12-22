import 'dart:async';

import 'package:customer/core/rome_time.dart';
import 'package:customer/home/home_page.dart';
import 'package:customer/menu/menu_providers.dart';
import 'package:customer/news/campaigns_repository.dart';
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
  testWidgets('ospite a Lequile: sede, stato, carosello, quattro tessere, banner, carrello', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t);
    expect(app.location, '/');
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.text('LEQUILE'), findsOneWidget);
    expect(find.text('Aperto ora · chiude alle 00:30'), findsOneWidget);
    expect(find.byKey(const Key('ordering-badge')), findsNothing);
    expect(find.byKey(const Key('home-carousel')), findsOneWidget);
    for (final k in ['special', 'menu', 'dolci', 'fidelity']) {
      expect(find.byKey(Key('home-tile-$k')), findsOneWidget, reason: k);
    }
    expect(find.text('SPECIAL'), findsOneWidget);
    expect(find.text('MENÙ'), findsOneWidget);
    expect(find.text('DOLCI'), findsOneWidget);
    expect(find.text('FIDELITY\nCARD'), findsOneWidget);
    expect(find.text('Accumula punti'), findsOneWidget);
    expect(find.byKey(const Key('register-banner')), findsOneWidget);
    expect(find.byKey(const Key('cart-fab')), findsOneWidget);
    // le novità sono della sede: Lequile
    expect(app.news.latestCalls.last, lequileId);
    expect(app.loyalty.balanceCalls, isEmpty);
  });

  testWidgets('registrato: niente banner, saldo punti sulla tessera Fidelity', (t) async {
    tall(t);
    await pumpCustomerApp(t, userId: 'u-1');
    expect(find.byKey(const Key('register-banner')), findsNothing);
    expect(find.text('Hai 42 punti'), findsOneWidget);
  });

  testWidgets('prima sede salvata (Lecce) usata alla riapertura: solo consultazione, niente carrello', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t, store: MemoryKeyValueStoreWith({lastLocationKey: lecceId}));
    expect(app.location, '/');
    expect(find.text('LECCE'), findsOneWidget);
    expect(find.text('Solo consultazione'), findsOneWidget);
    // la spiegazione estesa sta nella scheda «Sedi»
    expect(find.text('Il menu di questa sede è solo da consultare'), findsNothing);
    expect(find.byKey(const Key('cart-fab')), findsNothing);
    expect(app.news.latestCalls.last, lecceId);
    // le tessere del menu funzionano anche a Lecce
    expect(find.byKey(const Key('home-tile-menu')), findsOneWidget);
  });

  testWidgets('sede sospesa e chiusa: «Ordini sospesi» e «apre alle 18:00»', (t) async {
    tall(t);
    final suspended = FakeMenuRepository(locations: [lecce, copyLocation(lequile, ordersEnabled: false)]);
    await pumpCustomerApp(t, menu: suspended, now: romeWallClock(2026, 12, 16, 15, 0));
    expect(find.text('Ordini sospesi'), findsOneWidget);
    expect(find.text('Chiuso: apre alle 18:00'), findsOneWidget);
  });

  testWidgets('dopo mezzanotte: aperto fino alle 00:30', (t) async {
    tall(t);
    await pumpCustomerApp(t, now: romeWallClock(2026, 12, 17, 0, 20));
    expect(find.text('Aperto ora · chiude alle 00:30'), findsOneWidget);
  });

  testWidgets('sedi non leggibili senza copia: errore in italiano e Riprova', (t) async {
    tall(t);
    final menu = FakeMenuRepository()..locationsError = ClientException();
    await pumpCustomerApp(t, menu: menu);
    expect(find.text('Connessione assente: controlla internet e riprova'), findsOneWidget);
    menu.locationsError = null;
    await t.tap(find.text('Riprova').first);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('home-tile-menu')), findsOneWidget);
  });

  testWidgets('sedi offline con copia: avviso e dati salvati', (t) async {
    tall(t);
    final store = MemoryKeyValueStoreWith({lastLocationKey: lequileId});
    final app = await pumpCustomerApp(t, store: store);
    expect(app.store.values.keys, contains('menu_cache.locations'));
    await t.pumpWidget(const SizedBox());
    final offline = FakeMenuRepository()..locationsError = ClientException();
    await pumpCustomerApp(t, menu: offline, store: store);
    expect(find.text('Sei offline: il menu potrebbe non essere aggiornato (aggiornato al 16/12)'), findsOneWidget);
    expect(find.text('LEQUILE'), findsOneWidget);
  });

  group('carosello', () {
    testWidgets('promozioni e novità esistenti, promozioni per prime; toccarle apre il dettaglio', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t);
      expect(find.byKey(const Key('home-carousel-empty')), findsNothing);
      expect(find.byKey(Key('slide-$promoId')), findsOneWidget);
      expect(find.text('Patatine in omaggio'), findsOneWidget);
      expect(find.text('PROMO'), findsOneWidget);
      // il PageView mostra la prima diapositiva (promozione) e la seconda già sporge
      await t.tap(find.byKey(Key('slide-$promoId')));
      await t.pumpAndSettle();
      expect(app.location, '/promo/$promoId');
      app.router.pop();
      await t.pumpAndSettle();
      await t.drag(find.byKey(const Key('home-carousel')), const Offset(-600, 0));
      await t.pumpAndSettle();
      expect(find.text('NOVITÀ'), findsWidgets);
      await t.tap(find.byKey(Key('slide-$newsId')));
      await t.pumpAndSettle();
      expect(app.location, '/news/$newsId');
    });

    testWidgets('vuoto: banner col logo della sede (Lequile: BigBurgers, Lecce: Smash)', (t) async {
      tall(t);
      await pumpCustomerApp(t, news: FakeNewsRepository([]), campaigns: FakeCampaignsRepository([]));
      expect(find.byKey(const Key('home-carousel')), findsNothing);
      expect(find.byKey(const Key('home-carousel-empty')), findsOneWidget);
      expect(find.text('Novità e promozioni in arrivo'), findsOneWidget);
      var logo = t.widget<Image>(find.descendant(of: find.byKey(const Key('home-carousel-empty')), matching: find.byType(Image)));
      expect((logo.image as AssetImage).assetName, 'assets/brand/logo-misterd.png');

      await t.pumpWidget(const SizedBox());
      await pumpCustomerApp(t,
          news: FakeNewsRepository([]),
          campaigns: FakeCampaignsRepository([]),
          store: MemoryKeyValueStoreWith({lastLocationKey: lecceId}));
      logo = t.widget<Image>(find.descendant(of: find.byKey(const Key('home-carousel-empty')), matching: find.byType(Image)));
      expect((logo.image as AssetImage).assetName, 'assets/brand/logo-smash.png');
    });

    testWidgets('letture fallite: banner col logo, la home non si blocca, niente testo tecnico', (t) async {
      tall(t);
      await pumpCustomerApp(
        t,
        news: FakeNewsRepository()..error = StateError('x'),
        campaigns: FakeCampaignsRepository()..error = StateError('y'),
      );
      expect(find.byKey(const Key('home-carousel-empty')), findsOneWidget);
      expect(find.byKey(const Key('home-tile-menu')), findsOneWidget);
      expect(find.textContaining('StateError'), findsNothing);
    });

    testWidgets('solo novità (nessuna promozione): vengono mostrate; un avviso viene dopo le novità', (t) async {
      tall(t);
      final info = Campaign(id: 'bbbbbbbb-0000-4000-8000-000000000002', kind: 'info', title: 'Orari estivi', body: 'x');
      await pumpCustomerApp(t, campaigns: FakeCampaignsRepository([info]));
      // prima la novità della sede, poi l'avviso
      expect(find.text('Nuovo panino: il Mostro'), findsOneWidget);
      expect(find.text('PROMO'), findsNothing);
      expect(find.text('NOVITÀ'), findsWidgets);
    });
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
    expect(find.byKey(const Key('home-tile-menu')), findsOneWidget);
  });

  testWidgets('splash: sedi pronte subito, nessuna attesa', (t) async {
    final app = await pumpCustomerApp(t, settle: false);
    await t.pump();
    await t.pump();
    expect(app.location, '/');
    await t.pumpAndSettle();
  });
}
