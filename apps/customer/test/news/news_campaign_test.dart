import 'package:customer/news/campaigns_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import '../support/harness.dart';
import '../support/menu_fixtures.dart';

void main() {
  testWidgets('elenco delle novità per sede e dettaglio con data', (t) async {
    final app = await pumpCustomerApp(t);
    await app.go('/news?location=$lequileId');
    expect(find.text('Nuovo panino: il Mostro'), findsOneWidget);
    expect(find.text('12/12/2026'), findsOneWidget);
    await t.tap(find.text('Nuovo panino: il Mostro'));
    await t.pumpAndSettle();
    expect(find.text('Doppio hamburger e pulled pork artigianale.'), findsOneWidget);
  });

  testWidgets('novità: vuoto, errore, non trovata', (t) async {
    final news = FakeNewsRepository([]);
    final app = await pumpCustomerApp(t, news: news);
    await app.go('/news');
    expect(find.text('Nessuna novità per ora'), findsOneWidget);
    await app.go('/news/$newsId');
    expect(find.text('Questa novità non è più disponibile'), findsOneWidget);
    news.error = ClientException();
    await app.go('/news?location=$lecceId');
    expect(find.text('Connessione assente: controlla internet e riprova'), findsOneWidget);
  });

  testWidgets('collegamento hamburgeria://news/<id> apre il dettaglio', (t) async {
    final app = await pumpCustomerApp(t, links: FakeLinkSource(initial: 'hamburgeria://news/$newsId'));
    expect(app.location, '/news/$newsId');
    expect(find.text('Nuovo panino: il Mostro'), findsOneWidget);
  });

  testWidgets('promozione da collegamento: testo e pulsante che segue il suo link', (t) async {
    final app = await pumpCustomerApp(t, links: FakeLinkSource(initial: 'hamburgeria://promo/$promoId'));
    expect(app.location, '/promo/$promoId');
    expect(find.text('Patatine in omaggio'), findsOneWidget);
    expect(find.text('Promozione'), findsWidgets);
    expect(find.text('15/12/2026'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Ordina ora'), findsOneWidget);
    await t.tap(find.byKey(const Key('promo-action')));
    await t.pumpAndSettle();
    expect(app.location, '/product/$bigBaconId');
    expect(find.text('BigBacon Cheese'), findsWidgets);
  });

  Future<void> promoWithProduct(WidgetTester t, String productId) async {
    final campaigns = FakeCampaignsRepository([
      Campaign(id: promoId, kind: 'promotion', title: 'Promo', body: 'Testo', deepLink: 'hamburgeria://product/$productId'),
    ]);
    final app = await pumpCustomerApp(t, campaigns: campaigns);
    await app.go('/promo/$promoId');
  }

  testWidgets('promozione con prodotto di una sede senza ordini in app: «Vedi il prodotto»', (t) async {
    await promoWithProduct(t, classicId);
    expect(find.widgetWithText(FilledButton, 'Vedi il prodotto'), findsOneWidget);
    expect(find.text('Ordina ora'), findsNothing);
  });

  testWidgets('promozione con prodotto non più in vendita: messaggio, nessun pulsante', (t) async {
    await promoWithProduct(t, 'cccccccc-0000-4000-8000-000000000009');
    expect(find.text('Questo prodotto non è più disponibile'), findsOneWidget);
    expect(find.byKey(const Key('promo-action')), findsNothing);
  });

  testWidgets('promozione con collegamento non ammesso o assente: nessun pulsante', (t) async {
    final campaigns = FakeCampaignsRepository([
      Campaign(id: promoId, kind: 'info', title: 'Avviso', body: 'Testo', deepLink: 'https://esempio.it'),
    ]);
    final app = await pumpCustomerApp(t, campaigns: campaigns);
    await app.go('/promo/$promoId');
    expect(find.text('Avviso'), findsWidgets);
    expect(find.byKey(const Key('promo-action')), findsNothing);
  });

  testWidgets('promozione non trovata', (t) async {
    final app = await pumpCustomerApp(t, links: FakeLinkSource(initial: 'hamburgeria://promo/$orderIdForTest'));
    expect(app.location, '/promo/$orderIdForTest');
    expect(find.text('Questa promozione non è più disponibile'), findsOneWidget);
  });

  testWidgets('collegamento hamburgeria://menu?location=<Lecce> apre il menu di Lecce', (t) async {
    final app = await pumpCustomerApp(t, links: FakeLinkSource(initial: 'hamburgeria://menu?location=$lecceId'));
    expect(app.location, '/menu');
    expect(find.text('Menu · Lecce'), findsOneWidget);
  });
}

const orderIdForTest = 'dddddddd-0000-4000-8000-000000000000';
