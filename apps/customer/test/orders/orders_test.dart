import 'package:customer/cart/cart_controller.dart';
import 'package:customer/cart/cart_models.dart';
import 'package:customer/menu/menu_models.dart';
import 'package:customer/orders/order_status_text.dart';
import 'package:customer/orders/orders_list.dart';
import 'package:customer/orders/orders_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import '../support/menu_fixtures.dart';
import '../support/orders_fakes.dart';

void tall(WidgetTester t) {
  t.view.physicalSize = const Size(800, 2400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

String rowId(int i) => 'eeeeeeee-0000-4000-8000-${i.toString().padLeft(12, '0')}';

void main() {
  group('stati in parole', () {
    test('ogni stato ha il suo testo', () {
      String s(String st, {bool d = true}) => orderStatusText(OrderStatus.parse(st), isDelivery: d);
      expect(s('nuovo'), 'Ricevuto: in attesa di conferma');
      expect(s('accettato'), 'Accettato, in lavorazione');
      expect(s('in_preparazione'), 'Accettato, in lavorazione');
      expect(s('pronto'), 'Pronto, in attesa del rider');
      expect(s('pronto', d: false), 'Pronto da ritirare');
      expect(s('in_consegna'), 'Consegnato al rider per la consegna');
      expect(s('completato'), 'Completato');
      expect(s('annullato'), 'Annullato');
      expect(s('boh'), 'Stato in aggiornamento');
    });

    test('orario: promesso in evidenza, altrimenti richiesto o prima possibile in attesa', () {
      final now = defaultNow;
      CustomerOrder o(Map<String, dynamic> r) => CustomerOrder.fromJson(r);
      expect(orderTimeText(o(orderRow(promised: '2026-12-16T20:15:00+00:00')), now), 'Consegna prevista: 21:15');
      expect(orderTimeText(o(orderRow(type: 'pickup', promised: '2026-12-16T20:15:00+00:00')), now),
          'Ritiro previsto: 21:15');
      expect(orderTimeText(o(orderRow()), now), 'Prima possibile — in attesa di conferma');
      expect(
          orderTimeText(o(orderRow(timeMode: 'scheduled', requested: '2026-12-17T19:00:00+00:00')), now),
          'Orario richiesto: domani 20:00 — in attesa di conferma');
    });

    test('accettato ma senza orario promesso: niente «in attesa di conferma» (mn8)', () {
      final now = defaultNow;
      CustomerOrder o(Map<String, dynamic> r) => CustomerOrder.fromJson(r);
      expect(orderTimeText(o(orderRow(status: 'accettato')), now), 'Prima possibile');
      expect(
          orderTimeText(
              o(orderRow(status: 'in_preparazione', timeMode: 'scheduled', requested: '2026-12-17T19:00:00+00:00')),
              now),
          'Orario richiesto: domani 20:00');
    });
  });

  group('ordine inviato a sede chiusa (opens_at)', () {
    const opens = '2026-12-17T17:00:00+00:00'; // domani alle 18:00 (adesso 16/12, 21:00)

    test('stato e orario in parole, prima e dopo l\'apertura', () {
      final o = CustomerOrder.fromJson(orderRow(opensAt: opens));
      expect(o.waitingForOpening(defaultNow), isTrue);
      expect(orderStatusText(o.status, isDelivery: true, waitingForOpening: true), "Ricevuto: in attesa dell'apertura");
      expect(orderTimeText(o, defaultNow), 'Appena apriamo (domani 18:00) — in attesa di conferma');
      final after = DateTime.parse(opens);
      expect(o.waitingForOpening(after), isFalse);
      expect(orderTimeText(o, after), 'Prima possibile — in attesa di conferma');
      expect(CustomerOrder.fromJson(orderRow(status: 'accettato', opensAt: opens)).waitingForOpening(defaultNow), isFalse);
      expect(CustomerOrder.fromJson(orderRow()).waitingForOpening(defaultNow), isFalse);
    });

    testWidgets('conferma e scheda: nota esatta con l\'apertura; si può annullare', (t) async {
      tall(t);
      final orders = FakeOrdersRepository()..rows = [orderRow(opensAt: opens)];
      final app = await pumpCustomerApp(t, userId: 'u-1', orders: orders);
      await app.go('/orders/$order1Id?placed=1');
      expect(find.byKey(const Key('order-placed')), findsOneWidget);
      expect(find.text("Ti avviseremo quando il locale lo conferma, dopo l'apertura."), findsOneWidget);
      expect(find.text("Ricevuto: in attesa dell'apertura"), findsOneWidget);
      expect(
          find.text("L'ordine verrà ricevuto e confermato in orario di apertura della sede. Apriamo domani alle 18:00."),
          findsOneWidget);
      expect(find.byKey(const Key('cancel-order')), findsOneWidget);
    });

    testWidgets('sede aperta: nessuna nota', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t, userId: 'u-1', orders: FakeOrdersRepository());
      await app.go('/orders/$order1Id?placed=1');
      expect(find.byKey(const Key('order-placed')), findsOneWidget);
      expect(find.byKey(const Key('outside-hours-note')), findsNothing);
    });
  });

  group('elenco degli ordini', () {
    testWidgets('«In corso» e «Passati», tocco -> dettaglio', (t) async {
      tall(t);
      final orders = FakeOrdersRepository()
        ..rows = [
          orderRow(id: rowId(1), status: 'accettato', createdAt: '2026-12-16T19:00:00.5+00:00'),
          orderRow(id: rowId(2), status: 'completato', createdAt: '2026-12-15T19:00:00+00:00'),
        ];
      final app = await pumpCustomerApp(t, userId: 'u-1', orders: orders);
      await app.go('/orders');
      expect(find.text('In corso'), findsOneWidget);
      expect(find.text('Passati'), findsOneWidget);
      expect(find.text('Accettato, in lavorazione'), findsOneWidget);
      expect(find.text('Completato'), findsOneWidget);
      await t.tap(find.byKey(Key('order-${rowId(1)}')));
      await t.pumpAndSettle();
      expect(app.location, '/orders/${rowId(1)}');
      expect(find.byKey(const Key('order-status')), findsOneWidget);
    });

    testWidgets('«Carica altri» passa il cursore così come è arrivato (created_at + id)', (t) async {
      tall(t);
      final orders = FakeOrdersRepository()
        ..rows = [
          for (var i = 0; i < 25; i++)
            orderRow(
              id: rowId(i),
              status: 'completato',
              createdAt: '2026-12-${(20 - i ~/ 2).toString().padLeft(2, '0')}T10:00:00.12345${i % 10}+00:00',
            ),
        ];
      final app = await pumpCustomerApp(t, userId: 'u-1', orders: orders);
      await app.go('/orders');
      expect(orders.listCalls.single.before, isNull);
      await t.scrollUntilVisible(find.byKey(const Key('orders-load-more')), 300);
      await t.tap(find.byKey(const Key('orders-load-more')));
      await t.pumpAndSettle();
      final second = orders.listCalls.last;
      expect(second.before, orders.rows[19]['created_at']);
      expect(second.beforeId, rowId(19));
      expect(find.byKey(const Key('orders-load-more')), findsNothing);
      expect(app.container.read(ordersListProvider).value!.orders, hasLength(25));
    });

    testWidgets('nessun ordine e ospite rimandato all\'accesso', (t) async {
      final app = await pumpCustomerApp(t, userId: 'u-1', orders: FakeOrdersRepository()..rows = []);
      await app.go('/orders');
      expect(find.text('Non hai ancora fatto ordini.'), findsOneWidget);
      final guest = await pumpCustomerApp(t);
      await guest.go('/orders/$order1Id');
      expect(guest.router.state.uri.path, '/login');
      expect(guest.router.state.uri.queryParameters['next'], '/orders/$order1Id');
    });
  });

  group('dettaglio dell\'ordine', () {
    testWidgets('righe con CON/SENZA, premio, totale del server, pagamento; annulla solo in «nuovo»', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t, userId: 'u-1');
      await app.go('/orders/$order1Id');
      expect(find.text('Ricevuto: in attesa di conferma'), findsOneWidget);
      expect(find.text('1 × BigBacon Cheese'), findsOneWidget);
      expect(find.text('CON: Doppio burger'), findsOneWidget);
      expect(find.text('SENZA: Cipolla rossa caramellata'), findsOneWidget);
      expect(find.text('Premio: Bibita omaggio'), findsOneWidget);
      expect(find.text('15,50 €'), findsOneWidget);
      expect(find.text('Da pagare alla consegna, in contanti o con carta (POS).'), findsOneWidget);
      expect(find.byKey(const Key('cancel-order')), findsOneWidget);
      await t.tap(find.byKey(const Key('cancel-order')));
      await t.pumpAndSettle();
      await t.tap(find.text('Sì, annulla'));
      await t.pumpAndSettle();
      expect(app.orders.cancelCalls, [order1Id]);
      expect(find.text('Annullato'), findsOneWidget);
      expect(find.byKey(const Key('cancel-order')), findsNothing);
    });

    for (final status in ['accettato', 'in_preparazione', 'pronto', 'in_consegna', 'completato', 'annullato']) {
      testWidgets('«Annulla ordine» nascosto in $status', (t) async {
        tall(t);
        final orders = FakeOrdersRepository()..rows = [orderRow(status: status)];
        final app = await pumpCustomerApp(t, userId: 'u-1', orders: orders);
        await app.go('/orders/$order1Id');
        expect(find.byKey(const Key('cancel-order')), findsNothing);
      });
    }

    testWidgets('«Annulla ordine» toccato due volte nello stesso frame: una sola finestra (mn7)', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t, userId: 'u-1');
      await app.go('/orders/$order1Id');
      final button = t.widget<OutlinedButton>(find.byKey(const Key('cancel-order')));
      button.onPressed!();
      button.onPressed!();
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await t.tap(find.text('No, tienilo'));
      await t.pumpAndSettle();
      expect(app.orders.cancelCalls, isEmpty);
      // dopo «No» si può aprire di nuovo
      expect(t.widget<OutlinedButton>(find.byKey(const Key('cancel-order'))).onPressed, isNotNull);
    });

    testWidgets('conferma: ordine già lavorato restituito dalla stessa chiave -> «era già arrivato» (MJ2)', (t) async {
      tall(t);
      final orders = FakeOrdersRepository()..rows = [orderRow(status: 'accettato')];
      final app = await pumpCustomerApp(t, userId: 'u-1', orders: orders);
      await app.go('/orders/$order1Id?placed=1');
      expect(find.text('Questo ordine era già arrivato'), findsOneWidget);
      expect(find.text('Ordine inviato!'), findsNothing);
    });

    testWidgets('conferma: ordine nuovo creato da più di 30 minuti -> «era già arrivato» (MJ2)', (t) async {
      tall(t);
      final orders = FakeOrdersRepository()..rows = [orderRow(createdAt: '2026-12-16T10:00:00+00:00')];
      final app = await pumpCustomerApp(t, userId: 'u-1', orders: orders);
      await app.go('/orders/$order1Id?placed=1');
      expect(find.text('Questo ordine era già arrivato'), findsOneWidget);
    });

    testWidgets('annullamento rifiutato (già preso in carico): messaggio semplice', (t) async {
      tall(t);
      final orders = FakeOrdersRepository()..cancelError = rpcError('forbidden');
      final app = await pumpCustomerApp(t, userId: 'u-1', orders: orders);
      await app.go('/orders/$order1Id');
      await t.tap(find.byKey(const Key('cancel-order')));
      await t.pumpAndSettle();
      await t.tap(find.text('Sì, annulla'));
      await t.pumpAndSettle();
      expect(find.text("Il locale ha già preso in carico l'ordine: per annullarlo chiamalo"), findsOneWidget);
    });

    testWidgets('aggiornato da un segnale Realtime finto e dal polling; orario promesso in evidenza', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t, userId: 'u-1');
      await app.go('/orders/$order1Id');
      expect(app.orders.changesUsers, ['u-1']);
      final before = app.orders.detailCalls.length;
      // segnale Realtime: si rilegge con la RPC
      app.orders.rows.first
        ..['status'] = 'accettato'
        ..['promised_time'] = '2026-12-16T20:30:00+00:00';
      app.orders.changesController.add(null);
      await t.pumpAndSettle();
      expect(app.orders.detailCalls.length, before + 1);
      expect(find.text('Accettato, in lavorazione'), findsOneWidget);
      expect(find.text('Consegna prevista: 21:30'), findsOneWidget);
      // polling di riserva
      app.orders.rows.first['status'] = 'in_consegna';
      await t.pump(const Duration(seconds: 13));
      await t.pumpAndSettle();
      expect(find.text('Consegnato al rider per la consegna'), findsOneWidget);
      // ordine concluso: polling fermo
      app.orders.rows.first['status'] = 'completato';
      await t.pump(const Duration(seconds: 13));
      await t.pumpAndSettle();
      final calls = app.orders.detailCalls.length;
      await t.pump(const Duration(seconds: 40));
      expect(app.orders.detailCalls.length, calls);
    });

    testWidgets('polling fermo con la schermata nascosta (app in background)', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t, userId: 'u-1');
      await app.go('/orders/$order1Id');
      expect(app.orders.changesController.hasListener, isTrue);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      // anche il canale Realtime si chiude (M15)
      expect(app.orders.changesController.hasListener, isFalse);
      final calls = app.orders.detailCalls.length;
      await t.pump(const Duration(seconds: 40));
      expect(app.orders.detailCalls.length, calls);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(app.orders.detailCalls.length, calls + 1);
      expect(app.orders.changesController.hasListener, isTrue);
    });

    testWidgets('ordine di un altro o inesistente: «Ordine non trovato»', (t) async {
      final app = await pumpCustomerApp(t, userId: 'u-1');
      await app.go('/orders/ffffffff-0000-4000-8000-000000000000');
      expect(find.text('Ordine non trovato'), findsOneWidget);
    });
  });

  group('carrello', () {
    testWidgets('righe, quantità, totale indicativo e minimo da 10 €', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t);
      app.container.read(cartProvider.notifier).replace(const Cart(
            locationId: lequileId,
            locationName: 'Lequile',
            lines: [CartLine(productId: cocaId, name: 'Coca Cola', unitPriceCents: 250, quantity: 1)],
          ));
      await app.go('/cart');
      expect(find.text('Ordine a Lequile'), findsOneWidget);
      expect(find.text('Consegna a domicilio secondo il comune, ordine minimo da 10 €. L\'asporto non ha minimo.'),
          findsOneWidget);
      await t.tap(find.byKey(const Key('line-plus-0')));
      await t.pumpAndSettle();
      expect(find.text('5 €'), findsWidgets);
      expect(app.container.read(cartProvider).itemCount, 2);
      await t.tap(find.byKey(const Key('line-remove-0')));
      await t.pumpAndSettle();
      expect(find.text('Il carrello è vuoto'), findsOneWidget);
    });

    testWidgets('riconciliazione: righe sparite tolte con avviso, prezzi aggiornati', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t);
      app.container.read(cartProvider.notifier).replace(const Cart(
            locationId: lequileId,
            locationName: 'Lequile',
            lines: [
              CartLine(productId: 'sparito', name: 'Mostro', unitPriceCents: 1000, quantity: 1),
              CartLine(productId: cocaId, name: 'Coca Cola', unitPriceCents: 200, quantity: 1),
            ],
          ));
      await app.go('/cart');
      expect(find.textContaining('Mostro'), findsOneWidget);
      expect(find.textContaining('Alcuni prezzi sono cambiati'), findsOneWidget);
      final cart = app.container.read(cartProvider);
      expect(cart.lines.single.unitPriceCents, 250);
    });

    testWidgets('Lecce (solo consultazione) non arriva alla cassa', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t, userId: 'u-1');
      app.container.read(cartProvider.notifier).replace(const Cart(
            locationId: lecceId,
            locationName: 'Lecce',
            lines: [
              CartLine(
                  productId: classicId,
                  name: 'Classic',
                  unitPriceCents: 800,
                  quantity: 1,
                  options: [CartOption(id: 'o-l-single', name: 'Single')])
            ],
          ));
      await app.go('/cart');
      expect(find.text('Il menu di questa sede è solo da consultare'), findsOneWidget);
      expect(t.widget<FilledButton>(find.byKey(const Key('go-checkout'))).onPressed, isNull);
      await app.go('/checkout');
      expect(find.text('Il menu di questa sede è solo da consultare'), findsWidgets);
      expect(
          t
              .widget<FilledButton>(
                  find.descendant(of: find.byKey(const Key('submit-order')), matching: find.byType(FilledButton)))
              .onPressed,
          isNull);
    });

    testWidgets('sede sospesa: cassa disattivata con avviso', (t) async {
      tall(t);
      final menu = FakeMenuRepository(locations: [lecce, _suspended(lequile)]);
      final app = await pumpCustomerApp(t, userId: 'u-1', menu: menu);
      app.container.read(cartProvider.notifier).replace(const Cart(
            locationId: lequileId,
            locationName: 'Lequile',
            lines: [CartLine(productId: cocaId, name: 'Coca Cola', unitPriceCents: 250, quantity: 1)],
          ));
      await app.go('/cart');
      expect(find.text('Gli ordini sono sospesi in questo momento'), findsOneWidget);
      expect(t.widget<FilledButton>(find.byKey(const Key('go-checkout'))).onPressed, isNull);
    });
  });
}

Location _suspended(Location l) => Location(
      id: l.id,
      name: l.name,
      address: l.address,
      openingHours: l.openingHours,
      deliveryHours: l.deliveryHours,
      ordersEnabled: false,
    );
