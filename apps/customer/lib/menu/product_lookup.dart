import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'menu_models.dart';
import 'menu_providers.dart';

/// Prodotto trovato in una sede.
class ProductInLocation {
  const ProductInLocation(this.location, this.product, {this.stale = false});

  final Location location;
  final MenuProduct product;
  final bool stale;
}

/// Cerca il prodotto (collegamento `hamburgeria://product/<id>` o tocco nel menu): prima
/// nella sede indicata, poi in quella scelta, poi nelle altre. Null se non è più in vendita.
final productLookupProvider = FutureProvider.family<ProductInLocation?, (String, String?)>(
  (ref, key) async {
    final (productId, locationId) = key;
    final locations = (await ref.watch(locationsProvider.future)).data;
    final first = pickLocation(locations, locationId ?? ref.watch(selectedLocationIdProvider));
    final ordered = [?first, for (final l in locations) if (l.id != first?.id) l];
    Object? lastError;
    for (final l in ordered) {
      try {
        final menu = await ref.watch(menuProvider(l.id).future);
        final p = menu.data.product(productId);
        if (p != null) return ProductInLocation(l, p, stale: menu.stale);
      } catch (e) {
        lastError = e;
      }
    }
    if (lastError != null) throw lastError;
    return null;
  },
  retry: (_, _) => null,
);
