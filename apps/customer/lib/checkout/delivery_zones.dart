/// Zone di consegna per sede (0021, decisions §21): il cliente sceglie il comune da un
/// elenco; ogni zona ha tariffa e ordine minimo, la zona `is_fallback` è «Altro comune».
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

import '../core/money.dart';
import '../menu/menu_models.dart';

class DeliveryZone {
  const DeliveryZone({
    required this.id,
    required this.name,
    required this.feeCents,
    this.minOrderCents = 0,
    this.sortOrder = 0,
    this.isFallback = false,
  });

  final String id;
  final String name;
  final int feeCents;
  final int minOrderCents;
  final int sortOrder;
  final bool isFallback;

  /// Nome nell'elenco: la zona di ripiego si chiama sempre «Altro comune».
  String get label => isFallback ? 'Altro comune (consegna fuori zona)' : name;

  /// «Consegna 3 € · minimo 10 €».
  String get terms =>
      minOrderCents > 0 ? 'Consegna ${formatEuro(feeCents)} · minimo ${formatEuro(minOrderCents)}' : 'Consegna ${formatEuro(feeCents)}';

  factory DeliveryZone.fromJson(Map<String, dynamic> json) => DeliveryZone(
        id: json['id'] as String,
        name: json['name'] as String,
        feeCents: parseCents(json['fee']),
        minOrderCents: parseOptionalCents(json['min_order']) ?? 0,
        sortOrder: (json['sort_order'] as num?)?.toInt() ?? 0,
        isFallback: json['is_fallback'] as bool? ?? false,
      );
}

/// Zone in ordine per l'elenco: le normali per `sort_order` e nome, il «fuori zona» in fondo.
List<DeliveryZone> sortZones(Iterable<DeliveryZone> zones) => [...zones]..sort((a, b) {
    if (a.isFallback != b.isFallback) return a.isFallback ? 1 : -1;
    final s = a.sortOrder.compareTo(b.sortOrder);
    if (s != 0) return s;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });

/// Condizioni della consegna a domicilio per una sede.
sealed class DeliveryTerms {
  const DeliveryTerms();
}

/// Consegna non offerta (il server ha risposto `delivery_unavailable`: zone tutte sospese).
class DeliveryUnavailable extends DeliveryTerms {
  const DeliveryUnavailable();
}

/// Sede senza zone: tariffa unica `locations.delivery_fee`, nessun minimo, nessuna scelta.
class FlatDelivery extends DeliveryTerms {
  const FlatDelivery(this.feeCents);

  final int feeCents;
}

/// Sede con zone attive: il comune si sceglie dall'elenco.
class ZonedDelivery extends DeliveryTerms {
  const ZonedDelivery(this.zones);

  final List<DeliveryZone> zones;

  DeliveryZone? byId(String? id) {
    for (final z in zones) {
      if (z.id == id) return z;
    }
    return null;
  }

  /// Minimo più basso fra le zone (per il carrello: «ordine minimo da 10 €»).
  int get lowestMinimumCents => zones.map((z) => z.minOrderCents).fold<int?>(null, (m, v) => m == null || v < m ? v : m) ?? 0;
}

/// Condizioni della consegna. Le zone si leggono solo attive (RLS): con nessuna zona
/// visibile la sede è trattata come «senza zone»; se in realtà le zone sono tutte
/// sospese il server risponde `delivery_unavailable` e [unavailable] nasconde la consegna.
DeliveryTerms deliveryTerms(Location location, List<DeliveryZone> activeZones, {bool unavailable = false}) {
  if (unavailable) return const DeliveryUnavailable();
  if (activeZones.isEmpty) return FlatDelivery(location.deliveryFeeCents);
  return ZonedDelivery(sortZones(activeZones));
}

/// Tariffa di consegna mostrata prima dell'invio: null se serve ancora scegliere il comune.
int? deliveryFeeFor(DeliveryTerms terms, String? zoneId) => switch (terms) {
      DeliveryUnavailable() => null,
      FlatDelivery(:final feeCents) => feeCents,
      ZonedDelivery() => terms.byId(zoneId)?.feeCents,
    };

/// Quanto manca all'ordine minimo della zona (0 = raggiunto o nessun minimo). Il minimo
/// guarda solo i prodotti (senza consegna né premio), come `place_order`.
int missingForMinimum(DeliveryTerms terms, String? zoneId, int subtotalCents) {
  if (terms is! ZonedDelivery) return 0;
  final z = terms.byId(zoneId);
  if (z == null) return 0;
  final missing = z.minOrderCents - subtotalCents;
  return missing > 0 ? missing : 0;
}

abstract class DeliveryZonesRepository {
  /// Zone attive della sede (anche per gli ospiti).
  Future<List<DeliveryZone>> activeZones(String locationId);
}

class SupabaseDeliveryZonesRepository implements DeliveryZonesRepository {
  SupabaseDeliveryZonesRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<List<DeliveryZone>> activeZones(String locationId) async {
    final rows = await _client
        .from('delivery_zones')
        .select('id, name, fee, min_order, sort_order, is_fallback')
        .eq('location_id', locationId)
        .eq('active', true)
        .order('sort_order', ascending: true)
        .order('name', ascending: true);
    return [for (final r in rows) DeliveryZone.fromJson(r)];
  }
}

final deliveryZonesRepositoryProvider = Provider<DeliveryZonesRepository>(
  (ref) => throw UnimplementedError('deliveryZonesRepositoryProvider non sovrascritto'),
);

final deliveryZonesProvider = FutureProvider.family<List<DeliveryZone>, String>(
  (ref, locationId) async => sortZones(await ref.watch(deliveryZonesRepositoryProvider).activeZones(locationId)),
  retry: (_, _) => null,
);

/// Sedi per cui il server ha risposto `delivery_unavailable` in questa sessione dell'app.
class DeliveryUnavailableLocations extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void mark(String locationId) => state = {...state, locationId};
}

final deliveryUnavailableProvider =
    NotifierProvider<DeliveryUnavailableLocations, Set<String>>(DeliveryUnavailableLocations.new);
