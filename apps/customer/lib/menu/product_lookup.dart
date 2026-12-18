import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'menu_models.dart';
import 'menu_providers.dart';

/// Prodotto trovato in una sede.
class ProductInLocation {
  const ProductInLocation(this.location, this.product, {this.staleNotice});

  final Location location;
  final MenuProduct product;

  /// Avviso della copia salvata (menu non aggiornato), null se il menu è fresco.
  final String? staleNotice;
}

/// Ordine in cui cercare il prodotto: la sede indicata nell'indirizzo; altrimenti prima le
/// sedi dove si può ordinare (la scelta per prima), poi le altre. Così un collegamento a un
/// prodotto venduto in due sedi apre la versione ordinabile (Lequile) e non quella di sola
/// consultazione.
List<Location> productSearchOrder(List<Location> locations, String? locationId, String? selectedId) {
  Location? explicit;
  for (final l in locations) {
    if (l.id == locationId) explicit = l;
  }
  final rest = [for (final l in locations) if (l.id != explicit?.id) l]
    ..sort((a, b) {
      if (a.ordersSupported != b.ordersSupported) return a.ordersSupported ? -1 : 1;
      if ((a.id == selectedId) != (b.id == selectedId)) return a.id == selectedId ? -1 : 1;
      return 0;
    });
  return [?explicit, ...rest];
}

/// Cerca il prodotto (collegamento `hamburgeria://product/<id>` o tocco nel menu) nelle sedi
/// nell'ordine di [productSearchOrder]. Null se non è più in vendita; se non lo trova e una
/// lettura è fallita, l'errore passa (offline non si dice «non più disponibile»).
final productLookupProvider = FutureProvider.family<ProductInLocation?, (String, String?)>(
  (ref, key) async {
    final (productId, locationId) = key;
    final locations = (await ref.watch(locationsProvider.future)).data;
    final ordered = productSearchOrder(locations, locationId, ref.watch(selectedLocationIdProvider));
    Object? lastError;
    for (final l in ordered) {
      try {
        final menu = await ref.watch(menuProvider(l.id).future);
        final p = menu.data.product(productId);
        if (p != null) return ProductInLocation(l, p, staleNotice: menu.staleNotice);
      } catch (e) {
        lastError = e;
      }
    }
    if (lastError != null) throw lastError;
    return null;
  },
  retry: (_, _) => null,
);
