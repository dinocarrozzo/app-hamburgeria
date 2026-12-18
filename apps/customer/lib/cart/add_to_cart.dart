import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Riga pronta per il carrello, costruita dalla scheda prodotto. Il carrello vero
/// (`CartController`, salvataggio sul telefono, riconciliazione) arriva nel Blocco D, che
/// sovrascrive [addToCartProvider]; i prezzi qui sono solo un'anteprima.
class ProductSelection {
  const ProductSelection({
    required this.locationId,
    required this.productId,
    required this.name,
    required this.unitPriceCents,
    required this.quantity,
    this.options = const [],
    this.removedIngredients = const [],
  });

  final String locationId;
  final String productId;
  final String name;
  final int unitPriceCents;
  final int quantity;
  final List<({String id, String name, int priceCents})> options;
  final List<({String id, String name})> removedIngredients;
}

/// Esito dell'aggiunta al carrello.
enum AddToCartResult { added, unavailable }

/// Aggiunge una riga al carrello. Fino al Blocco D risponde [AddToCartResult.unavailable]
/// e la scheda prodotto lo spiega al cliente.
final addToCartProvider = Provider<Future<AddToCartResult> Function(ProductSelection)>(
  (ref) => (_) async => AddToCartResult.unavailable,
);
