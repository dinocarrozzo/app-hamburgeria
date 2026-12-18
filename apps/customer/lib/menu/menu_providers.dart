import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/key_value_store.dart';
import 'menu_cache.dart';
import 'menu_models.dart';
import 'menu_repository.dart';

/// Sedi (con la copia salvata se il server non risponde). Nessun retry automatico.
final locationsProvider = FutureProvider<Cached<List<Location>>>(
  (ref) {
    final repo = ref.watch(menuRepositoryProvider);
    return ref.watch(menuCacheProvider).locations(repo.locations);
  },
  retry: (_, _) => null,
);

/// Menu di una sede.
final menuProvider = FutureProvider.family<Cached<Menu>, String>(
  (ref, locationId) {
    final repo = ref.watch(menuRepositoryProvider);
    return ref.watch(menuCacheProvider).menu(locationId, () => repo.menu(locationId));
  },
  retry: (_, _) => null,
);

/// Sede scelta: la prima volta [pickLocation] sceglie quella dove si ordina (Lequile),
/// poi vale l'ultima scelta, salvata sul telefono.
const lastLocationKey = 'last_location_id';

/// Sede da mostrare: [preferredId] se esiste ancora; altrimenti la prima in cui si può
/// ordinare (`orders_supported`); altrimenti la prima. Null senza sedi.
Location? pickLocation(List<Location> locations, String? preferredId) {
  if (locations.isEmpty) return null;
  for (final l in locations) {
    if (l.id == preferredId) return l;
  }
  for (final l in locations) {
    if (l.ordersSupported) return l;
  }
  return locations.first;
}

class SelectedLocationId extends Notifier<String?> {
  @override
  String? build() {
    try {
      return ref.watch(keyValueStoreProvider).getString(lastLocationKey);
    } catch (_) {
      return null;
    }
  }

  Future<void> select(String id) async {
    state = id;
    try {
      await ref.read(keyValueStoreProvider).setString(lastLocationKey, id);
    } catch (_) {
      // Non ricordarla non è grave.
    }
  }
}

final selectedLocationIdProvider =
    NotifierProvider<SelectedLocationId, String?>(SelectedLocationId.new);

/// Sede corrente (scelta o predefinita) mentre le sedi si caricano o falliscono.
final currentLocationProvider = Provider<AsyncValue<Location?>>((ref) {
  final preferred = ref.watch(selectedLocationIdProvider);
  return ref.watch(locationsProvider).whenData((c) => pickLocation(c.data, preferred));
});
