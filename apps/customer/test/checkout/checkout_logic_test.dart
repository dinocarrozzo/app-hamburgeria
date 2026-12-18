import 'dart:async';

import 'package:customer/cart/cart_controller.dart';
import 'package:customer/cart/cart_models.dart';
import 'package:customer/checkout/checkout_draft.dart';
import 'package:customer/checkout/delivery_zones.dart';
import 'package:customer/checkout/order_submitter.dart';
import 'package:customer/checkout/place_order_errors.dart';
import 'package:customer/checkout/time_slots.dart';
import 'package:customer/core/key_value_store.dart';
import 'package:customer/core/rome_time.dart';
import 'package:customer/menu/menu_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/menu_fixtures.dart';
import '../support/orders_fakes.dart';

const baconLine = CartLine(
  productId: bigBaconId,
  name: 'BigBacon Cheese',
  unitPriceCents: 900,
  quantity: 1,
  options: [CartOption(id: 'o-doppio', name: 'Doppio burger', priceCents: 400)],
  removedIngredients: [CartIngredient(id: 'i-cipolla', name: 'Cipolla')],
);
const cart = Cart(locationId: lequileId, locationName: 'Lequile', lines: [baconLine]);

CheckoutDraft draft({
  OrderType type = OrderType.delivery,
  DateTime? time,
  String phone = '+39 333 1234567',
  String address = 'Via Roma 3',
  String notes = 'Citofono Rossi',
  String note = '',
  String? zone = zoneLequileId,
  String? reward,
  String email = 'mario@posta.it',
  String name = 'Mario Rossi',
  Cart c = cart,
  double? lat,
  double? lng,
}) =>
    CheckoutDraft(
      cart: c,
      type: type,
      requestedTime: time,
      customerName: name,
      phone: phone,
      email: email,
      address: address,
      addressNotes: notes,
      note: note,
      zoneId: zone,
      rewardId: reward,
      destLat: lat,
      destLng: lng,
    );

void main() {
  group('zone e tariffa', () {
    test('elenco ordinato, «Altro comune» in fondo', () {
      final t = deliveryTerms(lequile, [zoneFallback, zoneLecce, zoneLequile]) as ZonedDelivery;
      expect([for (final z in t.zones) z.label], ['Lequile', 'Lecce', 'Altro comune (consegna fuori zona)']);
      expect(zoneLequile.terms, 'Consegna 3 € · minimo 10 €');
      expect(t.lowestMinimumCents, 1000);
    });

    test('tariffa mostrata: della zona scelta; nessuna zona = tariffa unica; nessuna scelta = da scegliere', () {
      final zoned = deliveryTerms(lequile, [zoneLequile, zoneFallback]);
      expect(deliveryFeeFor(zoned, zoneFallbackId), 500);
      expect(deliveryFeeFor(zoned, zoneLequileId), 300);
      expect(deliveryFeeFor(zoned, null), isNull);
      final flat = deliveryTerms(
          Location(id: 'x', name: 'X', openingHours: lequileHours, deliveryFeeCents: 250), const []);
      expect(flat, isA<FlatDelivery>());
      expect(deliveryFeeFor(flat, null), 250);
      expect(deliveryTerms(lequile, [zoneLequile], unavailable: true), isA<DeliveryUnavailable>());
    });

    test('minimo mancante: solo i prodotti, uguale ammesso', () {
      final t = deliveryTerms(lequile, [zoneLequile, zoneLecce]);
      expect(missingForMinimum(t, zoneLequileId, 800), 200);
      expect(missingForMinimum(t, zoneLequileId, 1000), 0);
      expect(missingForMinimum(t, zoneLecceId, 1300), 700);
      expect(missingForMinimum(t, null, 100), 0);
      expect(missingForMinimum(const FlatDelivery(300), null, 100), 0);
    });
  });

  group('parametri di place_order', () {
    test('nomi, UTC troncato al minuto, righe', () {
      final t = romeWallClock(2026, 12, 16, 21, 30).add(const Duration(seconds: 42));
      final p = draft(time: t, lat: 40.3, lng: 18.1).params();
      expect(p, {
        'p_location_id': lequileId,
        'p_type': 'delivery',
        'p_time_mode': 'scheduled',
        'p_requested_time': '2026-12-16T20:30:00.000Z',
        'p_phone': '+39 333 1234567',
        'p_email': 'mario@posta.it',
        'p_address': 'Via Roma 3',
        'p_note': null,
        'p_items': [
          {
            'product_id': bigBaconId,
            'quantity': 1,
            'option_ids': ['o-doppio'],
            'removed_ingredient_ids': ['i-cipolla'],
          }
        ],
        'p_reward_id': null,
        'p_customer_name': 'Mario Rossi',
        'p_address_notes': 'Citofono Rossi',
        'p_dest_lat': 40.3,
        'p_dest_lng': 18.1,
        'p_zone_id': zoneLequileId,
      });
    });

    test('asporto: niente indirizzo, note, coordinate né zona; asap senza orario', () {
      final p = draft(type: OrderType.pickup, lat: 1, lng: 2).params();
      expect(p['p_type'], 'pickup');
      expect(p['p_time_mode'], 'asap');
      expect(p['p_requested_time'], isNull);
      for (final k in ['p_address', 'p_address_notes', 'p_dest_lat', 'p_dest_lng', 'p_zone_id']) {
        expect(p[k], isNull, reason: k);
      }
    });

    test('impronta stabile e diversa per ogni campo', () {
      final base = draft().fingerprint();
      expect(draft().fingerprint(), base);
      final variants = [
        draft(type: OrderType.pickup),
        draft(time: DateTime.utc(2026, 12, 16, 21)),
        draft(phone: '+39 333 0000000'),
        draft(address: 'Via Verdi 1'),
        draft(notes: 'Scala B'),
        draft(note: 'Ben cotto'),
        draft(zone: zoneLecceId),
        draft(reward: 'r-bibita'),
        draft(email: 'altra@posta.it'),
        draft(name: 'Luigi'),
        draft(lat: 1, lng: 2),
        draft(c: Cart(locationId: lequileId, lines: [baconLine.copyWith(quantity: 2)])),
        draft(c: const Cart(locationId: lecceId, lines: [baconLine])),
      ];
      for (final v in variants) {
        expect(v.fingerprint(), isNot(base));
      }
    });

    test("impronta: un altro orario programmato è un altro ordine", () {
      final a = draft(time: DateTime.utc(2026, 12, 16, 20, 30));
      final b = draft(time: DateTime.utc(2026, 12, 16, 20, 45));
      expect(a.fingerprint(), isNot(b.fingerprint()));
      // stessi minuti, secondi diversi: stesso orario inviato, stessa impronta
      expect(draft(time: DateTime.utc(2026, 12, 16, 20, 30, 10)).fingerprint(), a.fingerprint());
    });
  });

  group('errori di place_order', () {
    CheckoutProblem d(String code, {String? details}) => describePlaceOrderError(rpcError(code, details: details), cart);

    test('ogni codice ha il suo messaggio in italiano (mai il codice)', () {
      const codes = {
        'not_authenticated': CheckoutProblemKind.signIn,
        'orders_disabled': CheckoutProblemKind.ordersDisabled,
        'location_closed': CheckoutProblemKind.locationClosed,
        'invalid_time': CheckoutProblemKind.invalidTime,
        'delivery_closed': CheckoutProblemKind.deliveryClosed,
        'delivery_unavailable': CheckoutProblemKind.deliveryUnavailable,
        'invalid_zone': CheckoutProblemKind.invalidZone,
        'below_minimum': CheckoutProblemKind.belowMinimum,
        'product_unavailable': CheckoutProblemKind.productUnavailable,
        'invalid_option': CheckoutProblemKind.choicesChanged,
        'option_limit': CheckoutProblemKind.choicesChanged,
        'invalid_ingredient': CheckoutProblemKind.choicesChanged,
        'ingredient_not_removable': CheckoutProblemKind.choicesChanged,
        'too_many_open_orders': CheckoutProblemKind.tooManyOpenOrders,
        'phone_required': CheckoutProblemKind.phoneRequired,
        'address_required': CheckoutProblemKind.addressRequired,
        'insufficient_points': CheckoutProblemKind.insufficientPoints,
        'invalid_reward': CheckoutProblemKind.invalidReward,
        'empty_order': CheckoutProblemKind.checkCart,
        'too_many_items': CheckoutProblemKind.checkCart,
        'invalid_quantity': CheckoutProblemKind.checkCart,
        'invalid_request': CheckoutProblemKind.checkCart,
        'idempotency_conflict': CheckoutProblemKind.idempotencyConflict,
        'location_not_found': CheckoutProblemKind.locationNotFound,
        'boh': CheckoutProblemKind.generic,
      };
      codes.forEach((code, kind) {
        final p = d(code);
        expect(p.kind, kind, reason: code);
        expect(p.message, isNot(contains(code)), reason: code);
        expect(p.message, isNotEmpty);
      });
      expect(describePlaceOrderError(TimeoutException('x'), cart).kind, CheckoutProblemKind.generic);
    });

    test('below_minimum con DETAIL: minimo e importo mancante', () {
      final p = d('below_minimum', details: '{"min_order": 20.00, "subtotal": 13.00}');
      expect(p.message, "L'ordine minimo per la consegna nel tuo comune è 20 € (mancano 7 €): "
          "aggiungi qualcosa o scegli l'asporto");
      expect(d('below_minimum', details: 'strano').message, contains('ordine minimo'));
    });

    test('product_unavailable nomina la riga; aggiunte cambiate trovano la riga dall\'id', () {
      final p = d('product_unavailable', details: bigBaconId);
      expect(p.message, '«BigBacon Cheese» non è più disponibile: toglilo dal carrello');
      expect(p.productId, bigBaconId);
      final o = d('invalid_option', details: 'o-doppio');
      expect(o.productId, bigBaconId);
      expect(o.message, contains('BigBacon Cheese'));
      expect(d('option_limit', details: 'g-formato').productId, isNull);
    });

    test('azioni: fasce da ricalcolare, zone da rileggere', () {
      expect(d('delivery_closed').recomputeSlots, isTrue);
      expect(d('invalid_time').recomputeSlots, isTrue);
      expect(d('location_closed').recomputeSlots, isTrue);
      expect(d('invalid_zone').reloadZones, isTrue);
      expect(d('delivery_unavailable').reloadZones, isTrue);
      expect(d('phone_required').recomputeSlots, isFalse);
    });
  });

  group('OrderSubmitter e chiave di idempotenza', () {
    late FakeOrdersRepository repo;
    late MemoryKeyValueStore store;
    late int keys;
    OrderSubmitter submitter() => OrderSubmitter(
          repository: repo,
          store: store,
          newKey: () => 'key-${++keys}',
          timeout: const Duration(milliseconds: 50),
        );

    setUp(() {
      repo = FakeOrdersRepository();
      store = MemoryKeyValueStore();
      keys = 0;
    });

    test('riuscito: chiave inviata, poi cancellata', () async {
      final r = await submitter().submit(draft());
      expect(r, isA<Placed>());
      expect((r as Placed).orderId, order1Id);
      expect(repo.placeCalls.single['p_idempotency_key'], 'key-1');
      expect(repo.placeCalls.single['p_zone_id'], zoneLequileId);
      expect(store.values.containsKey(pendingOrderStoreKey), isFalse);
    });

    test('rete persa -> Unknown; il ritento usa la STESSA chiave (anche dopo un riavvio)', () async {
      repo.placeErrors.add(ClientException());
      final r1 = await submitter().submit(draft());
      expect(r1, isA<Unknown>());
      // nuovo oggetto = app riaperta: la chiave è sul telefono
      final r2 = await submitter().submit(draft());
      expect(r2, isA<Placed>());
      expect(repo.placeCalls.map((c) => c['p_idempotency_key']), ['key-1', 'key-1']);
    });

    test('tempo scaduto -> Unknown, stessa chiave', () async {
      repo.placeGate = Completer<void>();
      final r1 = await submitter().submit(draft());
      expect(r1, isA<Unknown>());
      repo.placeGate = null;
      await submitter().submit(draft());
      expect(repo.placeCalls.map((c) => c['p_idempotency_key']), ['key-1', 'key-1']);
    });

    test('dati cambiati dopo un errore -> chiave nuova', () async {
      repo.placeErrors.add(rpcError('below_minimum', details: '{"min_order":10,"subtotal":9}'));
      final r1 = await submitter().submit(draft());
      expect((r1 as Failed).problem.kind, CheckoutProblemKind.belowMinimum);
      await submitter().submit(draft(c: Cart(locationId: lequileId, lines: [baconLine.copyWith(quantity: 2)])));
      expect(repo.placeCalls.map((c) => c['p_idempotency_key']), ['key-1', 'key-2']);
    });

    test('stessi dati dopo un errore del server -> stessa chiave (nessun ordine era stato creato)', () async {
      repo.placeErrors.add(rpcError('location_closed'));
      await submitter().submit(draft());
      await submitter().submit(draft());
      expect(repo.placeCalls.map((c) => c['p_idempotency_key']), ['key-1', 'key-1']);
    });

    test('idempotency_conflict -> chiave scartata, la prossima è nuova', () async {
      repo.placeErrors.add(rpcError('idempotency_conflict'));
      final r = await submitter().submit(draft());
      expect((r as Failed).problem.kind, CheckoutProblemKind.idempotencyConflict);
      await submitter().submit(draft());
      expect(repo.placeCalls.map((c) => c['p_idempotency_key']), ['key-1', 'key-2']);
    });

    test('chiave casuale in formato UUID v4', () {
      final k = randomUuidV4();
      expect(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$').hasMatch(k), isTrue);
      expect(randomUuidV4(), isNot(k));
    });
  });
}
