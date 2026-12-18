import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/key_value_store.dart';
import '../core/load_errors.dart';
import '../core/rome_time.dart';
import 'menu_models.dart';

/// Dato letto dal server o, se la lettura fallisce, dall'ultima copia salvata
/// ([stale] = true, con l'errore che ha impedito l'aggiornamento).
class Cached<T> {
  const Cached(this.data, {this.stale = false, this.savedAt, this.error});

  final T data;
  final bool stale;
  final DateTime? savedAt;
  final Object? error;

  /// Avviso da mostrare sopra una copia vecchia, con la data dell'ultimo aggiornamento
  /// (giorno e mese di Roma). «Sei offline» solo per gli errori di rete.
  String? get staleNotice {
    if (!stale) return null;
    final base = error != null && isNetworkError(error!)
        ? 'Sei offline: il menu potrebbe non essere aggiornato'
        : 'Non riusciamo ad aggiornare il menu: potrebbe non essere aggiornato';
    return savedAt == null ? base : '$base (aggiornato al ${formatRomeDayMonth(savedAt!)})';
  }
}

/// Copia di sedi e menu sul telefono (piano C1), sopra [KeyValueStore]. Ogni voce ha la
/// data e la versione di formato: un formato sconosciuto (app vecchia o nuova) si ignora,
/// e così una copia più vecchia di [maxAge] (prezzi e disponibilità di settimane fa) o
/// senza data.
class MenuCache {
  MenuCache(this._store, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  static const formatVersion = 1;
  static const maxAge = Duration(days: 7);
  static const locationsKey = 'menu_cache.locations';
  static String menuKey(String locationId) => 'menu_cache.menu.$locationId';

  final KeyValueStore _store;
  final DateTime Function() _clock;

  Future<void> _save(String key, Object data) => _store.setString(
        key,
        jsonEncode({'v': formatVersion, 'saved_at': _clock().toUtc().toIso8601String(), 'data': data}),
      );

  (Object, DateTime?)? _read(String key) {
    try {
      final raw = _store.getString(key);
      if (raw == null) return null;
      final json = jsonDecode(raw);
      if (json is! Map || json['v'] != formatVersion || json['data'] == null) return null;
      final savedAt = DateTime.tryParse(json['saved_at'] as String? ?? '')?.toUtc();
      if (savedAt == null || _clock().toUtc().difference(savedAt) > maxAge) return null;
      return (json['data'] as Object, savedAt);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveLocations(List<Location> locations) =>
      _save(locationsKey, [for (final l in locations) l.toJson()]);

  Cached<List<Location>>? readLocations({Object? error}) {
    final entry = _read(locationsKey);
    if (entry == null) return null;
    try {
      final list = [
        for (final l in entry.$1 as List) Location.fromJson(Map<String, dynamic>.from(l as Map)),
      ];
      return Cached(list, stale: true, savedAt: entry.$2, error: error);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveMenu(Menu menu) => _save(menuKey(menu.locationId), menu.toJson());

  Cached<Menu>? readMenu(String locationId, {Object? error}) {
    final entry = _read(menuKey(locationId));
    if (entry == null) return null;
    try {
      final menu = Menu.fromJson(Map<String, dynamic>.from(entry.$1 as Map));
      if (menu.locationId != locationId) return null;
      return Cached(menu, stale: true, savedAt: entry.$2, error: error);
    } catch (_) {
      return null;
    }
  }

  /// Legge dal server e salva; se la lettura fallisce restituisce la copia (stale) o, senza
  /// copia, rilancia l'errore. Un errore nel salvataggio non fa fallire la lettura.
  Future<Cached<List<Location>>> locations(Future<List<Location>> Function() fetch) async {
    final List<Location> fresh;
    try {
      fresh = await fetch();
    } catch (e) {
      final old = readLocations(error: e);
      if (old == null) rethrow;
      return old;
    }
    try {
      await saveLocations(fresh);
    } catch (_) {}
    return Cached(fresh);
  }

  Future<Cached<Menu>> menu(String locationId, Future<Menu> Function() fetch) async {
    final Menu fresh;
    try {
      fresh = await fetch();
    } catch (e) {
      final old = readMenu(locationId, error: e);
      if (old == null) rethrow;
      return old;
    }
    try {
      await saveMenu(fresh);
    } catch (_) {}
    return Cached(fresh);
  }
}

final menuCacheProvider = Provider<MenuCache>(
  (ref) => MenuCache(ref.watch(keyValueStoreProvider), clock: ref.watch(clockProvider)),
);
