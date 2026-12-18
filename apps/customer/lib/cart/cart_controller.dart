import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/key_value_store.dart';
import 'add_to_cart.dart';
import 'cart_models.dart';

/// Chiave del carrello sul telefono.
const cartStoreKey = 'cart_v1';

/// Chiave dell'ordine in sospeso (chiave di idempotenza + impronta, `OrderSubmitter`).
const pendingOrderStoreKey = 'pending_order_v1';

/// Carrello salvato sul telefono a ogni modifica (piano D2). Una sola sede per carrello:
/// aggiungere da un'altra sede risponde [AddToCartResult.otherLocation] e la scheda chiede
/// di svuotarlo (`replaceCart: true`).
class CartController extends Notifier<Cart> {
  @override
  Cart build() {
    try {
      final raw = ref.watch(keyValueStoreProvider).getString(cartStoreKey);
      if (raw == null) return Cart.empty;
      return Cart.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
    } catch (_) {
      // Copia rovinata o archivio non leggibile: si riparte da un carrello vuoto.
      return Cart.empty;
    }
  }

  Future<void> _save(Cart next) async {
    state = next;
    final store = ref.read(keyValueStoreProvider);
    try {
      if (next.isEmpty) {
        await store.remove(cartStoreKey);
      } else {
        await store.setString(cartStoreKey, jsonEncode(next.toJson()));
      }
    } catch (_) {
      // Non salvarlo non è grave: resta in memoria finché l'app è aperta.
    }
  }

  AddToCartResult add(ProductSelection s, {bool replaceCart = false}) {
    final current = state;
    if (!current.isEmpty && current.locationId != s.locationId && !replaceCart) {
      return AddToCartResult.otherLocation;
    }
    final base = (!current.isEmpty && current.locationId == s.locationId) ? current : Cart.empty;
    final optionsTotal = s.options.fold(0, (sum, o) => sum + o.priceCents);
    final line = CartLine(
      productId: s.productId,
      name: s.name,
      unitPriceCents: s.unitPriceCents - optionsTotal,
      quantity: s.quantity.clamp(1, CartLine.maxQuantity),
      options: [for (final o in s.options) CartOption(id: o.id, name: o.name, priceCents: o.priceCents)],
      removedIngredients: [for (final i in s.removedIngredients) CartIngredient(id: i.id, name: i.name)],
    );
    final lines = [...base.lines];
    final i = lines.indexWhere((l) => l.identity == line.identity);
    if (i >= 0) {
      final q = lines[i].quantity + line.quantity;
      if (q > CartLine.maxQuantity) return AddToCartResult.full;
      lines[i] = lines[i].copyWith(quantity: q, unitPriceCents: line.unitPriceCents, options: line.options);
    } else {
      if (lines.length >= Cart.maxLines) return AddToCartResult.full;
      lines.add(line);
    }
    _save(Cart(locationId: s.locationId, locationName: s.locationName ?? base.locationName, lines: lines));
    return AddToCartResult.added;
  }

  /// Quantità della riga [index] (1..20); 0 la toglie.
  void setQuantity(int index, int quantity) {
    if (index < 0 || index >= state.lines.length) return;
    if (quantity <= 0) return remove(index);
    final lines = [...state.lines];
    lines[index] = lines[index].copyWith(quantity: quantity.clamp(1, CartLine.maxQuantity));
    _save(Cart(locationId: state.locationId, locationName: state.locationName, lines: lines));
  }

  void remove(int index) {
    if (index < 0 || index >= state.lines.length) return;
    final lines = [...state.lines]..removeAt(index);
    if (lines.isEmpty) return clear();
    _save(Cart(locationId: state.locationId, locationName: state.locationName, lines: lines));
  }

  /// Toglie tutte le righe del prodotto [productId] (dopo `product_unavailable`).
  void removeProduct(String productId) {
    final lines = [for (final l in state.lines) if (l.productId != productId) l];
    if (lines.isEmpty) return clear();
    _save(Cart(locationId: state.locationId, locationName: state.locationName, lines: lines));
  }

  void replace(Cart cart) => cart.isEmpty ? clear() : _save(cart);

  /// Svuota il carrello; anche la chiave di idempotenza in sospeso decade (piano D3).
  void clear() {
    _save(Cart.empty);
    try {
      ref.read(keyValueStoreProvider).remove(pendingOrderStoreKey);
    } catch (_) {}
  }
}

final cartProvider = NotifierProvider<CartController, Cart>(CartController.new);
