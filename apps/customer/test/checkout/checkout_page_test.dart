import 'dart:async';

import 'package:customer/cart/cart_controller.dart';
import 'package:customer/cart/cart_models.dart';
import 'package:customer/auth/sign_out.dart';
import 'package:customer/checkout/checkout_memory.dart';
import 'package:customer/checkout/delivery_zones.dart';
import 'package:customer/core/key_value_store.dart';
import 'package:customer/core/rome_time.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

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
  FakeMenuRepository? menu,
}) async {
  tall(t);
  final app = await pumpCustomerApp(t, userId: 'u-1', now: now, orders: orders, zones: zones, store: store, menu: menu);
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
    expect(find.text('Consegne dalle 19:30 alle 23:15 · per oggi ordina prima delle 22:45 (o prenota un orario)'), findsOneWidget);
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
    expect(find.text('Posizione aggiunta: aiuterà il rider a trovarti'), findsOneWidget);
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

  testWidgets('locale chiuso, consegna: «Appena aprite» non disponibile, si sceglie una fascia; nota esatta', (t) async {
    final app = await openCheckout(t, now: romeWallClock(2026, 12, 16, 12, 0));
    final asap = t.widget<RadioListTile<bool>>(find.byKey(const Key('time-asap')));
    expect(asap.enabled, isFalse);
    expect(find.text('Appena aprite'), findsOneWidget);
    expect(find.text("Non disponibile: all'apertura la consegna arriverebbe fuori fascia"), findsOneWidget);
    expect(find.text("L'ordine verrà ricevuto e confermato in orario di apertura della sede. Apriamo alle 18:00."),
        findsOneWidget);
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

  testWidgets('locale chiuso, asporto: «Appena aprite» va scelto e manda l\'istante di apertura', (t) async {
    final app = await openCheckout(t, now: romeWallClock(2026, 12, 16, 12, 0));
    await t.tap(find.text('Asporto'));
    await t.pumpAndSettle();
    // niente è già scelto
    expect(submitButton(t).onPressed, isNull);
    expect(find.text('Apriamo alle 18:00: il locale ti dirà a che ora sarà pronto'), findsOneWidget);
    await t.tap(find.byKey(const Key('time-asap')));
    await t.pumpAndSettle();
    await tapSubmit(t);
    final call = app.orders.placeCalls.single;
    expect(call['p_time_mode'], 'asap');
    expect(call['p_requested_time'], '2026-12-16T17:00:00.000Z');
  });

  testWidgets('«Prima possibile» scelto a locale aperto non diventa «Appena aprite» se intanto chiude', (t) async {
    final orders = FakeOrdersRepository()..placeErrors.add(rpcError('location_closed'));
    final app = await openCheckout(t, now: romeWallClock(2026, 12, 17, 0, 29), orders: orders);
    await t.tap(find.text('Asporto'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('time-asap')));
    await t.pumpAndSettle();
    await tapSubmit(t);
    // a locale aperto nessun orario di conferma: il server appena chiuso risponde location_closed
    expect(app.orders.placeCalls.single['p_requested_time'], isNull);
    expect(find.text('Il locale ora è chiuso: scegli «Appena aprite» o un orario'), findsOneWidget);
    expect(submitButton(t).onPressed, isNull);
  });

  testWidgets('esito ignoto a locale chiuso: il riepilogo dice «appena apriamo» e il ritento è identico', (t) async {
    final orders = FakeOrdersRepository()..placeErrors.add(TimeoutException('x'));
    final app = await openCheckout(t, now: romeWallClock(2026, 12, 16, 12, 0), orders: orders);
    await t.tap(find.text('Asporto'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('time-asap')));
    await t.pumpAndSettle();
    await tapSubmit(t);
    expect(find.text('Asporto a Lequile, appena apriamo (oggi alle 18:00)'), findsOneWidget);
    await tapSubmit(t);
    expect(app.orders.placeCalls, hasLength(2));
    expect(app.orders.placeCalls[1], app.orders.placeCalls[0]);
  });

  testWidgets('nota «orario di apertura» solo a locale chiuso; mai con ordini sospesi', (t) async {
    await openCheckout(t);
    expect(find.byKey(const Key('outside-hours-note')), findsNothing);
    final app = await openCheckout(
      t,
      now: romeWallClock(2026, 12, 16, 12, 0),
      menu: FakeMenuRepository(locations: [copyLocation(lequile, ordersEnabled: false)]),
    );
    await t.tap(find.text('Asporto'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('time-asap')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('outside-hours-note')), findsNothing);
    expect(find.text('Gli ordini sono sospesi in questo momento'), findsWidgets);
    expect(submitButton(t).onPressed, isNull);
    expect(app.orders.placeCalls, isEmpty);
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

  testWidgets('esito ignoto: modulo bloccato, «Riprova» rimanda la STESSA bozza con la STESSA chiave (MJ1)',
      (t) async {
    final orders = FakeOrdersRepository()..placeErrors.addAll([ClientException(), ClientException()]);
    final app = await openCheckout(t, orders: orders, now: romeWallClock(2026, 12, 16, 12, 0));
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    await t.tap(find.byKey(const ValueKey('field-slot-Oggi-null')));
    await t.pumpAndSettle();
    await t.tap(find.text('19:30').last);
    await t.pumpAndSettle();
    await tapSubmit(t);
    expect(find.text("Non sappiamo se l'ordine è arrivato. Tocca «Riprova»: non verrà inviato due volte."),
        findsOneWidget);
    // modulo bloccato: nessun campo da cambiare, solo «Riprova» o il controllo degli ordini
    expect(find.byKey(const Key('field-note')), findsNothing);
    expect(find.byKey(const Key('field-address')), findsNothing);
    expect(find.byKey(const Key('order-type')), findsNothing);
    expect(find.byKey(const Key('check-orders')), findsOneWidget);
    expect(find.text('Riprova'), findsOneWidget);
    expect(find.byKey(const Key('frozen-summary')), findsOneWidget);
    // passano i minuti (il timer ridisegna): la bozza resta quella; la chiave sul telefono
    // scade o sparisce: «Riprova» usa comunque quella dell'esito ignoto
    await t.pump(const Duration(minutes: 3));
    app.store.values.remove(pendingOrderStoreKey);
    await tapSubmit(t);
    expect(find.text('Riprova'), findsOneWidget);
    await tapSubmit(t);
    expect(app.orders.placeCalls, hasLength(3));
    expect(app.orders.placeCalls.map((c) => c['p_idempotency_key']), ['key-1', 'key-1', 'key-1']);
    expect(app.orders.placeCalls[1], app.orders.placeCalls[0]);
    expect(app.orders.placeCalls[2], app.orders.placeCalls[0]);
    expect(app.orders.placeCalls[2]['p_requested_time'], '2026-12-16T18:30:00.000Z');
    expect(app.location, '/orders/$order1Id?placed=1');
  });

  testWidgets('esito ignoto, poi risposta certa (orario scaduto): il modulo si sblocca e la chiave cambia', (t) async {
    final orders = FakeOrdersRepository()..placeErrors.addAll([ClientException(), rpcError('invalid_time')]);
    final app = await openCheckout(t, orders: orders);
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    await tapSubmit(t);
    expect(find.byKey(const Key('field-note')), findsNothing);
    await tapSubmit(t);
    expect(find.text("L'orario scelto non è più disponibile: scegline un altro"), findsOneWidget);
    expect(find.byKey(const Key('field-note')), findsOneWidget);
    expect(find.text('Invia ordine'), findsOneWidget);
    await t.enterText(find.byKey(const Key('field-note')), 'Ben cotto');
    await t.pumpAndSettle();
    await tapSubmit(t);
    expect(app.orders.placeCalls.map((c) => c['p_idempotency_key']), ['key-1', 'key-1', 'key-2']);
  });

  testWidgets('esito ignoto: «Controlla i miei ordini»; riaprendo la cassa un avviso lo ricorda', (t) async {
    final orders = FakeOrdersRepository()..placeErrors.add(ClientException());
    final app = await openCheckout(t, orders: orders);
    expect(find.byKey(const Key('previous-uncertain')), findsNothing);
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    await tapSubmit(t);
    await t.tap(find.byKey(const Key('check-orders')));
    await t.pumpAndSettle();
    expect(app.router.state.uri.path, '/orders');
    await app.go('/checkout');
    expect(find.byKey(const Key('previous-uncertain')), findsOneWidget);
    expect(find.byKey(const Key('field-note')), findsOneWidget);
    await t.tap(find.byKey(const Key('previous-check-orders')));
    await t.pumpAndSettle();
    expect(app.router.state.uri.path, '/orders');
  });

  testWidgets('errore del server con un codice non P0001: errore normale, non «esito ignoto» (MD5)', (t) async {
    final orders = FakeOrdersRepository()..placeErrors.add(PostgrestException(message: 'x', code: 'PGRST202'));
    await openCheckout(t, orders: orders);
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    await tapSubmit(t);
    expect(find.textContaining('Non sappiamo'), findsNothing);
    expect(find.byKey(const Key('checkout-message')), findsOneWidget);
    expect(find.byKey(const Key('field-note')), findsOneWidget);
    expect(find.text('Invia ordine'), findsOneWidget);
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

  testWidgets('delivery_unavailable: consegna nascosta, l\'asporto lo sceglie il cliente (MD4)', (t) async {
    final orders = FakeOrdersRepository()..placeErrors.add(rpcError('delivery_unavailable'));
    final app = await openCheckout(t, orders: orders);
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    await tapSubmit(t);
    expect(find.text("Le consegne sono sospese in questo momento: puoi ordinare d'asporto"), findsWidgets);
    expect(find.byKey(const Key('order-type')), findsNothing);
    expect(find.byKey(const Key('field-address')), findsNothing);
    expect(app.zones.calls.length, greaterThanOrEqualTo(2));
    // nessun invio d'asporto con un secondo tocco: prima la scelta esplicita
    expect(submitButton(t).onPressed, isNull);
    await tapSubmit(t);
    expect(app.orders.placeCalls, hasLength(1));
    await t.tap(find.byKey(const Key('switch-to-pickup')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('switch-to-pickup')), findsNothing);
    expect(find.textContaining('Paghi al ritiro'), findsOneWidget);
    await tapSubmit(t);
    expect(app.orders.placeCalls.last['p_type'], 'pickup');
  });

  testWidgets('delivery_unavailable vale per questa apertura: riaprendo la cassa la consegna torna (MD2)', (t) async {
    final orders = FakeOrdersRepository()..placeErrors.add(rpcError('delivery_unavailable'));
    final app = await openCheckout(t, orders: orders);
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    await tapSubmit(t);
    expect(find.byKey(const Key('order-type')), findsNothing);
    await app.go('/cart');
    await app.go('/checkout');
    expect(find.byKey(const Key('order-type')), findsOneWidget);
    expect(find.byKey(const Key('field-address')), findsOneWidget);
  });

  testWidgets('zone rilette a ogni apertura: tariffa e minimo di adesso (MD2)', (t) async {
    final app = await openCheckout(t);
    final first = app.zones.calls.length;
    await chooseZone(t, zoneLequileId);
    expect(find.descendant(of: find.byKey(const Key('fee-row')), matching: find.text('3 €')), findsOneWidget);
    await app.go('/cart');
    app.zones.zones = {
      lequileId: [
        const DeliveryZone(id: zoneLequileId, name: 'Lequile', feeCents: 400, minOrderCents: 1500, sortOrder: 1),
        zoneFallback,
      ],
    };
    await app.go('/checkout');
    expect(app.zones.calls.length, greaterThan(first));
    await chooseZone(t, zoneLequileId);
    expect(find.descendant(of: find.byKey(const Key('fee-row')), matching: find.text('4 €')), findsOneWidget);
    expect(find.text("Mancano 2 € per l'ordine minimo di 15 € a Lequile"), findsOneWidget);
  });

  testWidgets('comuni in caricamento: invio bloccato, consegna «in caricamento» (mn1)', (t) async {
    final zones = FakeDeliveryZonesRepository()..gate = Completer<void>();
    final store = MemoryKeyValueStore();
    await const CheckoutMemory(address: 'Via Verdi 9', zoneId: zoneLequileId).save(store);
    tall(t);
    final app = await pumpCustomerApp(t, userId: 'u-1', zones: zones, store: store);
    app.container.read(cartProvider.notifier).replace(lequileCart);
    app.router.go('/checkout');
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Caricamento dei comuni e delle tariffe'), findsOneWidget);
    expect(find.text('in caricamento'), findsOneWidget);
    expect(submitButton(t).onPressed, isNull);
    zones.gate!.complete();
    await t.pumpAndSettle();
    expect(find.text('Caricamento dei comuni e delle tariffe'), findsNothing);
    expect(submitButton(t).onPressed, isNotNull);
  });

  testWidgets('indirizzo cambiato dopo la posizione: la posizione si toglie (mn5)', (t) async {
    final app = await openCheckout(t);
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    await t.tap(find.byKey(const Key('use-position')));
    await t.pumpAndSettle();
    await fillAddress(t, 'Via Garibaldi 12');
    expect(find.text("Posizione tolta perché hai cambiato l'indirizzo: se sei lì, aggiungila di nuovo"),
        findsOneWidget);
    await tapSubmit(t);
    expect(app.orders.placeCalls.single['p_dest_lat'], isNull);
    expect(app.orders.placeCalls.single['p_address'], 'Via Garibaldi 12');
  });

  testWidgets('sessione scaduta: «Accedi di nuovo» porta all\'accesso e poi alla cassa (mn6)', (t) async {
    final orders = FakeOrdersRepository()..placeErrors.add(rpcError('not_authenticated'));
    final app = await openCheckout(t, orders: orders);
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    await tapSubmit(t);
    await t.tap(find.byKey(const Key('checkout-sign-in')));
    await t.pumpAndSettle();
    expect(app.router.state.uri.path, '/login');
    expect(app.router.state.uri.queryParameters['next'], '/checkout');
  });

  testWidgets('fasce dopo mezzanotte con la notte scritta (mn3)', (t) async {
    await openCheckout(t, now: romeWallClock(2026, 12, 16, 23, 0));
    await t.tap(find.text('Asporto'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('time-scheduled')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('field-day-Oggi')));
    await t.pumpAndSettle();
    await t.tap(find.text('Domani').last);
    await t.pumpAndSettle();
    expect(find.text('00:00 · notte tra mer 16 e gio 17'), findsOneWidget);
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

  testWidgets('sede senza zone: tariffa unica, nessuna scelta; un comune ricordato non si invia (M04)', (t) async {
    final store = MemoryKeyValueStore();
    await const CheckoutMemory(address: 'Via Verdi 9', zoneId: zoneLequileId).save(store);
    final app = await openCheckout(t, zones: FakeDeliveryZonesRepository({}), store: store);
    expect(find.byKey(const Key('field-zone')), findsNothing);
    expect(find.text('Consegna: 0 €'), findsOneWidget);
    await tapSubmit(t);
    expect(app.orders.placeCalls.single['p_zone_id'], isNull);
    expect(app.orders.placeCalls.single['p_address'], 'Via Verdi 9');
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

  testWidgets('uscita dall\'account: indirizzo ricordato e chiave in sospeso cancellati, carrello tenuto (MD1)',
      (t) async {
    final orders = FakeOrdersRepository()..placeErrors.add(ClientException());
    final app = await openCheckout(t, orders: orders);
    await chooseZone(t, zoneLequileId);
    await fillAddress(t);
    await tapSubmit(t);
    await const CheckoutMemory(address: 'Via Roma 3', zoneId: zoneLequileId).save(app.store);
    expect(app.store.values.containsKey(pendingOrderStoreKey), isTrue);
    expect(await app.container.read(signOutProvider)(), isTrue);
    expect(app.store.values.containsKey(pendingOrderStoreKey), isFalse);
    expect(app.store.values.containsKey(checkoutMemoryKey), isFalse);
    expect(app.store.values.containsKey(cartStoreKey), isTrue);
  });
}
