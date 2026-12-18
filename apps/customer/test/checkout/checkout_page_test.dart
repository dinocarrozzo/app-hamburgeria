import 'dart:async';

import 'package:customer/cart/cart_controller.dart';
import 'package:customer/cart/cart_models.dart';
import 'package:customer/checkout/checkout_memory.dart';
import 'package:customer/core/key_value_store.dart';
import 'package:customer/core/rome_time.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import '../support/menu_fixtures.dart';
import '../support/orders_fakes.dart';

void tall(WidgetTester t) {
  t.view.physicalSize = const Size(800, 3200);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

const baconLine = CartLine(
  productId: bigBaconId,
  name: 'BigBacon Cheese',
  unitPriceCents: 900,
  quantity: 1,
  options: [CartOption(id: 'o-doppio', name: 'Doppio burger', priceCents: 400)],
  removedIngredients: [CartIngredient(id: 'i-cipolla', name: 'Cipolla rossa caramellata')],
);
const cokeLine = CartLine(productId: cocaId, name: 'Coca Cola', unitPriceCents: 250, quantity: 1);
const lequileCart = Cart(locationId: lequileId, locationName: 'Lequile', lines: [baconLine]);

Future<TestApp> openCheckout(
  WidgetTester t, {
  Cart cart = lequileCart,
  DateTime? now,
  FakeOrdersRepository? orders,
  FakeDeliveryZonesRepository? zones,
  MemoryKeyValueStore? store,
}) async {
  tall(t);
  final app = await pumpCustomerApp(t, userId: 'u-1', now: now, orders: orders, zones: zones, store: store);
  app.container.read(cartProvider.notifier).replace(cart);
  await app.go('/checkout');
  return app;
}

FilledButton submitButton(WidgetTester t) =>
    t.widget<FilledButton>(find.descendant(of: find.byKey(const Key('submit-order')), matching: find.byType(FilledButton)));

Future<void> chooseZone(WidgetTester t, String zoneId) async {
  await t.tap(find.byKey(const Key('field-zone')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(Key('zone-$zoneId')).last);
  await t.pumpAndSettle();
}

Future<void> fillAddress(WidgetTester t, [String text = 'Via Roma 3']) async {
  await t.enterText(find.byKey(const Key('field-address')), text);
  await t.pumpAndSettle();
}

Future<void> tapSubmit(WidgetTester t) async {
  await t.tap(find.byKey(const Key('submit-order')));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('consegna: comuni da elenco, tariffa e minimo prima dell\'invio, invio e dettaglio', (t) async {
    final app = await openCheckout(t);
    expect(find.text('Ordine a Lequile'), findsOneWidget);
    // dati dal profilo
    expect(find.widgetWithText(TextFormField, 'Mario Rossi'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '+39 333 1234567'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'mario@posta.it'), findsOneWidget);
    // comune da scegliere: nessuna tariffa ancora, pulsante disattivato
    expect(find.text('scegli il comune'), findsOneWidget);
    expect(find.text('Scegli il comune di consegna'), findsOneWidget);
    expect(submitButton(t).onPressed, isNull);
    expect(find.byKey(const Key('delivery-window')), findsOneWidget);
    expect(find.text('Consegne dalle 19:30 alle 23:15 · ordini a domicilio entro le 22:45'), findsOneWidget);
    // Lecce: minimo 20, il carrello fa 13
    await chooseZone(t, zoneLecceId);
    expect(find.text('Consegna 3 € · minimo 20 €'), findsWidgets);
    expect(find.text("Mancano 7 € per l'ordine minimo di 20 € a Lecce"), findsOneWidget);
    expect(submitButton(t).onPressed, isNull);
    // fuori zona in fondo all'elenco con tariffa 5
    await chooseZone(t, zoneFallbackId);
    expect(find.descendant(of: find.byKey(const Key('fee-row')), matching: find.text('5 €')), findsOneWidget);
    // Lequile: minimo 10 raggiunto, tariffa 3, totale 16
    await chooseZone(t, zoneLequileId);
    expect(find.textContaining('Mancano'), findsNothing);
    expect(find.descendant(of: find.byKey(const Key('fee-row')), matching: find.text('3 €')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('total-row')), matching: find.text('16 €')), findsOneWidget);
    expect(find.textContaining('Paghi alla consegna, in contanti o con carta (POS)'), findsOneWidget);
    await fillAddress(t);
    await t.enterText(find.byKey(const Key('field-address-notes')), 'Citofono Rossi');
    await t.tap(find.byKey(const Key('use-position')));
    await t.pumpAndSettle();
    expect(find.text('Posizione aggiunta: il rider la vedrà sulla mappa'), findsOneWidget);
    await tapSubmit(t);
    final call = app.orders.placeCalls.single;
    expect(call['p_idempotency_key'], 'key-1');
    expect(call['p_type'], 'delivery');
    expect(call['p_time_mode'], 'asap');
    expect(call['p_zone_id'], zoneLequileId);
    expect(call['p_address'], 'Via Roma 3');
    expect(call['p_address_notes'], 'Citofono Rossi');
    expect(call['p_dest_lat'], 40.31);
    expect(call['p_customer_name'], 'Mario Rossi');
    expect(call['p_items'], [
      {
        'product_id': bigBaconId,
        'quantity': 1,
        'option_ids': ['o-doppio'],
        'removed_ingredient_ids': ['i-cipolla'],
      }
    ]);
    // conferma e dettaglio
    expect(app.location, '/orders/$order1Id?placed=1');
    expect(find.text('Ordine inviato!'), findsOneWidget);
    expect(find.text("Il locale deve ancora confermarlo: ti avviseremo con l'orario."), findsOneWidget);
    expect(app.container.read(cartProvider).isEmpty, isTrue);
    // indirizzo e comune ricordati sul telefono
    final memory = CheckoutMemory.read(app.store);
    expect(memory.address, 'Via Roma 3');
    expect(memory.zoneId, zoneLequileId);
  });

  testWidgets('indirizzo e comune ricordati sono già compilati', (t) async {
    final store = MemoryKeyValueStore();
    await const CheckoutMemory(address: 'Via Verdi 9', addressNotes: 'Scala A', zoneId: zoneLequileId).save(store);
    await openCheckout(t, store: store);
    expect(find.widgetWithText(TextFormField, 'Via Verdi 9'), findsOneWidget);
    expect(find.byKey(const Key('zone-terms')), findsOneWidget);
    expect(submitButton(t).onPressed, isNotNull);
  });

  testWidgets('asporto: niente comune, tariffa né minimo; pagamento al ritiro', (t) async {
    // comune ricordato (consegna 3 €): con l'asporto non deve contare
    final store = MemoryKeyValueStore();
    await const CheckoutMemory(address: 'Via Verdi 9', zoneId: zoneLequileId).save(store);
    final app = await openCheckout(t,
        store: store, cart: const Cart(locationId: lequileId, locationName: 'Lequile', lines: [cokeLine]));
    expect(find.descendant(of: find.byKey(const Key('total-row')), matching: find.text('5,50 €')), findsOneWidget);
    await t.tap(find.text('Asporto'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('field-zone')), findsNothing);
    expect(find.byKey(const Key('field-address')), findsNothing);
    expect(find.byKey(const Key('fee-row')), findsNothing);
    expect(find.textContaining('minimo'), findsNothing);
    expect(find.textContaining('Paghi al ritiro'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('total-row')), matching: find.text('2,50 €')), findsOneWidget);
    await tapSubmit(t);
    final call = app.orders.placeCalls.single;
    expect(call['p_type'], 'pickup');
    expect(call['p_zone_id'], isNull);
    expect(call['p_address'], isNull);
  });

  testWidgets('campi obbligatori della consegna: senza indirizzo nessun invio', (t) async {
    final app = await openCheckout(t);
    await chooseZone(t, zoneLequileId);
    await tapSubmit(t);
    expect(find.text("Scrivi l'indirizzo di consegna"), findsOneWidget);
    expect(app.orders.placeCalls, isEmpty);
    await t.enterText(find.byKey(const Key('field-phone')), '12');
    await fillAddress(t);
    await tapSubmit(t);
    expect(app.orders.placeCalls, isEmpty);
  });

  testWidgets('«Prima possibile» disattivato a locale chiuso: si sceglie giorno e fascia', (t) async {
    final app = await openCheckout(t, now: romeWallClock(2026, 12, 16, 12, 0));
    final asap = t.widget<RadioListTile<bool>>(find.byKey(const Key('time-asap')));
    expect(asap.enabled, isFalse);
    expect(find.text('Non disponibile: il locale ora è chiuso'), findsOneWidget);
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    expect(find.text('Scegli un orario'), findsWidgets);
    expect(submitButton(t).onPressed, isNull);
    // consegna: le fasce di oggi partono dalle 19:30 (orario di arrivo)
    await t.tap(find.byKey(const ValueKey('field-slot-Oggi-null')));
    await t.pumpAndSettle();
    expect(find.text('18:00'), findsNothing);
    await t.tap(find.text('19:30').last);
    await t.pumpAndSettle();
    await tapSubmit(t);
    final call = app.orders.placeCalls.single;
    expect(call['p_time_mode'], 'scheduled');
    expect(call['p_requested_time'], '2026-12-16T18:30:00.000Z');
  });

  testWidgets('consegna dopo le 22:45: «prima possibile» solo per l\'asporto', (t) async {
    await openCheckout(t, now: romeWallClock(2026, 12, 16, 22, 50));
    expect(t.widget<RadioListTile<bool>>(find.byKey(const Key('time-asap'))).enabled, isFalse);
    expect(find.text("Non disponibile: a quest'ora la consegna arriverebbe fuori fascia"), findsOneWidget);
    await t.tap(find.text('Asporto'));
    await t.pumpAndSettle();
    expect(t.widget<RadioListTile<bool>>(find.byKey(const Key('time-asap'))).enabled, isTrue);
  });

  testWidgets('doppio tocco su «Invia ordine» nello stesso frame: una sola chiamata', (t) async {
    final orders = FakeOrdersRepository()..placeGate = Completer<void>();
    final app = await openCheckout(t, orders: orders);
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    final button = submitButton(t);
    button.onPressed!();
    button.onPressed!();
    await t.pump();
    expect(app.orders.placeCalls, hasLength(1));
    expect(submitButton(t).onPressed, isNull);
    orders.placeGate!.complete();
    await t.pumpAndSettle();
    expect(app.orders.placeCalls, hasLength(1));
  });

  testWidgets('rete persa: «Riprova» con la stessa chiave; dati cambiati -> chiave nuova', (t) async {
    final orders = FakeOrdersRepository()..placeErrors.addAll([ClientException(), ClientException()]);
    final app = await openCheckout(t, orders: orders);
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    await tapSubmit(t);
    expect(find.text("Non sappiamo se l'ordine è arrivato. Tocca «Riprova»: non verrà inviato due volte."),
        findsOneWidget);
    expect(find.text('Riprova'), findsOneWidget);
    await tapSubmit(t);
    expect(app.orders.placeCalls.map((c) => c['p_idempotency_key']), ['key-1', 'key-1']);
    await t.enterText(find.byKey(const Key('field-note')), 'Ben cotto');
    await t.pumpAndSettle();
    expect(find.text('Invia ordine'), findsOneWidget);
    await tapSubmit(t);
    expect(app.orders.placeCalls.map((c) => c['p_idempotency_key']), ['key-1', 'key-1', 'key-2']);
    expect(app.location, '/orders/$order1Id?placed=1');
  });

  testWidgets('product_unavailable: messaggio e riga evidenziata da togliere', (t) async {
    final orders = FakeOrdersRepository()..placeErrors.add(rpcError('product_unavailable', details: bigBaconId));
    final app = await openCheckout(
        t, orders: orders, cart: const Cart(locationId: lequileId, locationName: 'Lequile', lines: [baconLine, cokeLine]));
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    await tapSubmit(t);
    expect(find.text('«BigBacon Cheese» non è più disponibile: toglilo dal carrello'), findsOneWidget);
    expect(find.text('Da togliere: non si può ordinare così'), findsOneWidget);
    expect(find.byKey(const Key('line-remove-0')), findsOneWidget);
    expect(find.byKey(const Key('line-remove-1')), findsNothing);
    await t.tap(find.byKey(const Key('line-remove-0')));
    await t.pumpAndSettle();
    expect(app.container.read(cartProvider).lines.single.productId, cocaId);
  });

  testWidgets('below_minimum dal server: importo minimo e mancante', (t) async {
    final orders = FakeOrdersRepository()
      ..placeErrors.add(rpcError('below_minimum', details: '{"min_order": 20.00, "subtotal": 13.00}'));
    await openCheckout(t, orders: orders);
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    await tapSubmit(t);
    expect(find.text("L'ordine minimo per la consegna nel tuo comune è 20 € (mancano 7 €): "
        "aggiungi qualcosa o scegli l'asporto"), findsOneWidget);
  });

  testWidgets('delivery_unavailable: consegna nascosta, si passa all\'asporto', (t) async {
    final orders = FakeOrdersRepository()..placeErrors.add(rpcError('delivery_unavailable'));
    final app = await openCheckout(t, orders: orders);
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    await tapSubmit(t);
    expect(find.text("Le consegne sono sospese in questo momento: puoi ordinare d'asporto"), findsWidgets);
    expect(find.byKey(const Key('order-type')), findsNothing);
    expect(find.byKey(const Key('field-address')), findsNothing);
    expect(app.zones.calls.length, greaterThanOrEqualTo(2));
    await tapSubmit(t);
    expect(app.orders.placeCalls.last['p_type'], 'pickup');
  });

  testWidgets('invalid_zone: zone rilette e comune da scegliere di nuovo', (t) async {
    final orders = FakeOrdersRepository()..placeErrors.add(rpcError('invalid_zone'));
    final app = await openCheckout(t, orders: orders);
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    await tapSubmit(t);
    expect(find.text("L'elenco dei comuni è cambiato: scegli di nuovo il tuo comune"), findsOneWidget);
    expect(find.text('scegli il comune'), findsOneWidget);
    expect(submitButton(t).onPressed, isNull);
    expect(app.zones.calls.length, greaterThanOrEqualTo(2));
  });

  testWidgets('delivery_closed: orario azzerato e messaggio', (t) async {
    final orders = FakeOrdersRepository()..placeErrors.add(rpcError('delivery_closed'));
    await openCheckout(t, orders: orders);
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    await tapSubmit(t);
    expect(find.text("A quest'ora non consegniamo: scegli un altro orario o l'asporto"), findsOneWidget);
    expect(find.text('Scegli un orario'), findsWidgets);
    expect(submitButton(t).onPressed, isNull);
  });

  testWidgets('ordini sospesi e troppi ordini aperti: messaggi semplici', (t) async {
    final orders = FakeOrdersRepository()
      ..placeErrors.addAll([rpcError('too_many_open_orders'), rpcError('orders_disabled')]);
    await openCheckout(t, orders: orders);
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    await tapSubmit(t);
    expect(find.text('Hai già 3 ordini in attesa di conferma: attendi che il locale li accetti'), findsOneWidget);
    await tapSubmit(t);
    expect(find.text('Gli ordini sono sospesi in questo momento: riprova più tardi'), findsOneWidget);
  });

  testWidgets('premio fedeltà facoltativo: solo quelli con punti sufficienti', (t) async {
    final app = await openCheckout(t);
    expect(find.text('Hai 42 punti: puoi aggiungere un premio a questo ordine.'), findsOneWidget);
    expect(find.byKey(const Key('reward-r-bibita')), findsOneWidget);
    expect(find.byKey(const Key('reward-r-panino')), findsNothing);
    await t.tap(find.byKey(const Key('reward-r-bibita')));
    await t.pumpAndSettle();
    expect(find.text('Premio: Bibita omaggio'), findsOneWidget);
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    await tapSubmit(t);
    expect(app.orders.placeCalls.single['p_reward_id'], 'r-bibita');
  });

  testWidgets('sede senza zone: tariffa unica, nessuna scelta', (t) async {
    final app = await openCheckout(t, zones: FakeDeliveryZonesRepository({}));
    expect(find.byKey(const Key('field-zone')), findsNothing);
    expect(find.text('Consegna: 0 €'), findsOneWidget);
    await fillAddress(t);
    await tapSubmit(t);
    expect(app.orders.placeCalls.single['p_zone_id'], isNull);
  });

  testWidgets('ospite: la cassa chiede l\'accesso e il carrello resta; dopo l\'accesso torna alla cassa', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t);
    app.container.read(cartProvider.notifier).replace(lequileCart);
    await app.go('/cart');
    await t.tap(find.byKey(const Key('go-checkout')));
    await t.pumpAndSettle();
    expect(app.router.state.uri.path, '/login');
    expect(app.router.state.uri.queryParameters['next'], '/checkout');
    expect(app.container.read(cartProvider).lines.single.productId, bigBaconId);
    await t.enterText(find.byType(TextFormField).first, 'mario@posta.it');
    await t.enterText(find.byType(TextFormField).at(1), 'password1');
    await t.tap(find.widgetWithText(FilledButton, 'Accedi'));
    await t.pumpAndSettle();
    expect(app.router.state.uri.path, '/checkout');
    expect(find.text('Ordine a Lequile'), findsOneWidget);
  });
}
