/// Errori di `place_order` in italiano semplice (piano D3). Mai testo del server.
library;

import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../cart/cart_models.dart';
import '../core/errors.dart';
import '../core/money.dart';

enum CheckoutProblemKind {
  signIn,
  ordersDisabled,
  locationClosed,
  invalidTime,
  deliveryClosed,
  deliveryUnavailable,
  invalidZone,
  belowMinimum,
  productUnavailable,
  choicesChanged,
  tooManyOpenOrders,
  phoneRequired,
  addressRequired,
  insufficientPoints,
  invalidReward,
  checkCart,
  idempotencyConflict,
  locationNotFound,
  generic,
}

class CheckoutProblem {
  const CheckoutProblem(this.kind, this.message, {this.productId});

  final CheckoutProblemKind kind;
  final String message;

  /// Riga del carrello da evidenziare (`product_unavailable`, aggiunte cambiate).
  final String? productId;

  /// Dopo questo errore le fasce orarie vanno ricalcolate.
  bool get recomputeSlots => const {
        CheckoutProblemKind.locationClosed,
        CheckoutProblemKind.invalidTime,
        CheckoutProblemKind.deliveryClosed,
      }.contains(kind);

  /// Gli orari della sede vanno riletti: potrebbero essere cambiati.
  bool get reloadLocation => const {
        CheckoutProblemKind.ordersDisabled,
        CheckoutProblemKind.locationNotFound,
        CheckoutProblemKind.locationClosed,
        CheckoutProblemKind.invalidTime,
      }.contains(kind);

  /// Le zone vanno rilette (e il comune scelto di nuovo).
  bool get reloadZones =>
      kind == CheckoutProblemKind.invalidZone || kind == CheckoutProblemKind.deliveryUnavailable;
}

String? _details(Object e) {
  if (e is! PostgrestException) return null;
  final d = e.details;
  return d?.toString();
}

String _productName(Cart cart, String? productId, String fallback) {
  for (final l in cart.lines) {
    if (l.productId == productId) return l.name;
  }
  return fallback;
}

/// Riga con l'opzione o l'ingrediente [id] (DETAIL di `invalid_option`, ...).
CartLine? _lineWith(Cart cart, String? id) {
  if (id == null) return null;
  for (final l in cart.lines) {
    if (l.options.any((o) => o.id == id) || l.removedIngredients.any((i) => i.id == id)) return l;
  }
  return null;
}

/// Testo dell'ordine minimo da DETAIL `{"subtotal": …, "min_order": …}` di `below_minimum`.
String _belowMinimum(String? details) {
  int? min;
  int? subtotal;
  try {
    final m = jsonDecode(details ?? '') as Map;
    min = parseCents(m['min_order']);
    subtotal = parseCents(m['subtotal']);
  } catch (_) {}
  if (min == null) {
    return "Non hai raggiunto l'ordine minimo per la consegna nel tuo comune: "
        "aggiungi qualcosa o scegli l'asporto";
  }
  final missing = subtotal == null ? null : min - subtotal;
  final tail = missing != null && missing > 0 ? ' (mancano ${formatEuro(missing)})' : '';
  return "L'ordine minimo per la consegna nel tuo comune è ${formatEuro(min)}$tail: "
      "aggiungi qualcosa o scegli l'asporto";
}

/// Problema da mostrare per un errore di `place_order` (codici di 0003, 0011, 0021).
CheckoutProblem describePlaceOrderError(Object e, Cart cart) {
  final code = e is PostgrestException ? e.message.trim() : null;
  final details = _details(e);
  const check = 'Controlla il carrello e riprova';
  return switch (code) {
    'not_authenticated' =>
      const CheckoutProblem(CheckoutProblemKind.signIn, 'La sessione è scaduta: accedi di nuovo per inviare l\'ordine'),
    'orders_disabled' => const CheckoutProblem(
        CheckoutProblemKind.ordersDisabled, 'Gli ordini sono sospesi in questo momento: riprova più tardi'),
    'location_closed' =>
      const CheckoutProblem(CheckoutProblemKind.locationClosed, 'Il locale ora è chiuso: scegli «Appena aprite» o un orario'),
    'invalid_time' => const CheckoutProblem(
        CheckoutProblemKind.invalidTime, "L'orario scelto non è più disponibile: scegline un altro"),
    'delivery_closed' => const CheckoutProblem(CheckoutProblemKind.deliveryClosed,
        "A quest'ora non consegniamo: scegli un altro orario o l'asporto"),
    'delivery_unavailable' => const CheckoutProblem(CheckoutProblemKind.deliveryUnavailable,
        "Le consegne sono sospese in questo momento: puoi ordinare d'asporto"),
    'invalid_zone' => const CheckoutProblem(
        CheckoutProblemKind.invalidZone, "L'elenco dei comuni è cambiato: scegli di nuovo il tuo comune"),
    'below_minimum' => CheckoutProblem(CheckoutProblemKind.belowMinimum, _belowMinimum(details)),
    'product_unavailable' => CheckoutProblem(
        CheckoutProblemKind.productUnavailable,
        '«${_productName(cart, details, 'Un prodotto')}» non è più disponibile: toglilo dal carrello',
        productId: details,
      ),
    'invalid_option' || 'option_limit' || 'invalid_ingredient' || 'ingredient_not_removable' => () {
        final line = _lineWith(cart, details);
        return CheckoutProblem(
          CheckoutProblemKind.choicesChanged,
          line == null
              ? 'Le scelte di un prodotto sono cambiate: toglilo dal carrello e aggiungilo di nuovo'
              : 'Le scelte di «${line.name}» sono cambiate: toglilo dal carrello e aggiungilo di nuovo',
          productId: line?.productId,
        );
      }(),
    'too_many_open_orders' => const CheckoutProblem(CheckoutProblemKind.tooManyOpenOrders,
        'Hai già 3 ordini in attesa di conferma: attendi che il locale li accetti'),
    'phone_required' =>
      const CheckoutProblem(CheckoutProblemKind.phoneRequired, 'Scrivi il numero di telefono'),
    'address_required' =>
      const CheckoutProblem(CheckoutProblemKind.addressRequired, "Scrivi l'indirizzo di consegna"),
    'insufficient_points' => const CheckoutProblem(
        CheckoutProblemKind.insufficientPoints, 'Non hai più punti sufficienti per questo premio: toglilo e riprova'),
    'invalid_reward' => const CheckoutProblem(
        CheckoutProblemKind.invalidReward, 'Questo premio non è più disponibile: toglilo e riprova'),
    'empty_order' || 'too_many_items' || 'invalid_quantity' || 'invalid_request' =>
      const CheckoutProblem(CheckoutProblemKind.checkCart, check),
    'idempotency_conflict' => const CheckoutProblem(CheckoutProblemKind.idempotencyConflict, genericErrorMessage),
    'location_not_found' => const CheckoutProblem(
        CheckoutProblemKind.locationNotFound, "Sede non trovata: aggiorna l'app e riprova"),
    _ => const CheckoutProblem(CheckoutProblemKind.generic, genericErrorMessage),
  };
}
