import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'cart_controller.dart';

/// Riga pronta per il carrello, costruita dalla scheda prodotto. [unitPriceCents] è il
/// prezzo di UN pezzo con le aggiunte (anteprima: il totale vero è del server).
class ProductSelection {
  const ProductSelection({
    required this.locationId,
    required this.productId,
    required this.name,
    required this.unitPriceCents,
    required this.quantity,
    this.locationName,
    this.options = const [],
    this.removedIngredients = const [],
  });

  final String locationId;
  final String? locationName;
  final String productId;
  final String name;
  final int unitPriceCents;
  final int quantity;
  final List<({String id, String name, int priceCents})> options;
  final List<({String id, String name})> removedIngredients;
}

/// Esito dell'aggiunta al carrello.
enum AddToCartResult {
  added,

  /// Carrello non disponibile (errore imprevisto).
  unavailable,

  /// Il carrello contiene prodotti di un'altra sede: chiedere se svuotarlo.
  otherLocation,

  /// Troppe righe (50) o quantità oltre 20 per la stessa riga.
  full,
}

typedef AddToCart = Future<AddToCartResult> Function(ProductSelection selection, {bool replaceCart});

/// Aggiunge una riga al carrello ([CartController.add]); sovrascrivibile nei test.
final addToCartProvider = Provider<AddToCart>(
  (ref) => (s, {replaceCart = false}) async => ref.read(cartProvider.notifier).add(s, replaceCart: replaceCart),
);
