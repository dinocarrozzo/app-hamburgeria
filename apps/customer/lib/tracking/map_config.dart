// Copiato da apps/admin/lib/map/map_config.dart (piano Fase 2, D1 ed E1); adattato: i valori
// arrivano da AppConfig (stesse variabili --dart-define), nessun altro cambiamento al controllo.
import 'package:flutter_map/flutter_map.dart' show TileProvider;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_config.dart';

/// Tessere della mappa: SOLO da `--dart-define=MAP_TILE_URL=https://…/{z}/{x}/{y}.png?key=…`
/// (fornitore con piano adatto all'uso commerciale, es. MapTiler o Stadia; da scegliere, vedi
/// README). Nessun valore predefinito: il server pubblico di OpenStreetMap non è per le app
/// commerciali (tile usage policy), quindi senza configurazione il dettaglio dell'ordine mostra un
/// riquadro testuale «Il rider è in viaggio verso di te». `MAP_TILE_ATTRIBUTION` (facoltativa)
/// è l'attribuzione del fornitore, mostrata accanto a "© OpenStreetMap contributors".
///
/// La chiave del fornitore finisce nell'app (come la chiave anon di Supabase): va limitata dal
/// pannello del fornitore ai domini/app del committente.

enum MapConfigProblem {
  /// Variabile assente: nessuna mappa.
  missing,

  /// Non `https` o senza `{z}`, `{x}`, `{y}`.
  invalid,

  /// Server pubblico di OpenStreetMap: non ammesso per traffico commerciale.
  publicOsm,
}

class MapTileConfig {
  const MapTileConfig({this.urlTemplate, this.providerAttribution, this.problem});

  /// null se la mappa non si può mostrare ([problem] dice perché).
  final String? urlTemplate;
  final String? providerAttribution;
  final MapConfigProblem? problem;
}

MapTileConfig parseMapTileConfig(String rawUrl, String rawAttribution) {
  final url = rawUrl.trim();
  final attribution = rawAttribution.trim().isEmpty ? null : rawAttribution.trim();
  if (url.isEmpty) return const MapTileConfig(problem: MapConfigProblem.missing);
  // Niente Uri.parse: i segnaposto ({s}, {z}…) non sono caratteri validi in un host.
  final match = RegExp(r'^https://([^/?#\s]+)/\S*$', caseSensitive: false).firstMatch(url);
  final valid = match != null && url.contains('{z}') && url.contains('{x}') && url.contains('{y}');
  if (!valid) return const MapTileConfig(problem: MapConfigProblem.invalid);
  // Autorità: solo host (lettere, cifre, . - _ e segnaposto {s}) con porta facoltativa; niente
  // credenziali (@), caratteri codificati (%) o host vuoti (§19, M5).
  final authority = RegExp(r'^([a-z0-9{}._-]+)(:[0-9]{1,5})?$').firstMatch(match.group(1)!.toLowerCase());
  if (authority == null) return const MapTileConfig(problem: MapConfigProblem.invalid);
  final host = authority.group(1)!.replaceAll(RegExp(r'\.+$'), '');
  if (host.isEmpty || host.startsWith('.') || host.contains('..')) {
    return const MapTileConfig(problem: MapConfigProblem.invalid);
  }
  // Server pubblici/comunitari di OpenStreetMap (policy d'uso): ogni host con un'etichetta
  // "openstreetmap" (tile.openstreetmap.org/.de/.fr…) e osm.org con i sottodomini.
  final labels = host.split('.');
  if (labels.contains('openstreetmap') || host == 'osm.org' || host.endsWith('.osm.org')) {
    return const MapTileConfig(problem: MapConfigProblem.publicOsm);
  }
  return MapTileConfig(urlTemplate: url, providerAttribution: attribution);
}

final mapTileConfigProvider =
    Provider<MapTileConfig>((ref) => parseMapTileConfig(
          AppConfig.fromEnvironment.mapTileUrl,
          AppConfig.fromEnvironment.mapTileAttribution,
        ));

/// Fornitore delle immagini delle tessere: null = quello di rete di flutter_map (i test ne
/// mettono uno finto, senza rete).
final mapTileProviderProvider = Provider<TileProvider?>((ref) => null);
