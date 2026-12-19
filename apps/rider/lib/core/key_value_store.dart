import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Piccolo archivio chiave/valore sul telefono (presa visione dell'informativa, Blocco E; copiato
/// da apps/customer, piano Fase 3 D1). Astrazione di `shared_preferences` per i test.
abstract class KeyValueStore {
  String? getString(String key);
  Future<void> setString(String key, String value);
  Future<void> remove(String key);

  /// Cancella tutto ciò che l'app ha salvato sul telefono (dopo l'eliminazione dell'account).
  Future<void> clear();
}

/// In memoria: test, e ripiego se le preferenze del telefono non si aprono.
class MemoryKeyValueStore implements KeyValueStore {
  MemoryKeyValueStore([Map<String, String>? initial]) : values = {...?initial};

  final Map<String, String> values;

  @override
  String? getString(String key) => values[key];

  @override
  Future<void> setString(String key, String value) async => values[key] = value;

  @override
  Future<void> remove(String key) async => values.remove(key);

  @override
  Future<void> clear() async => values.clear();
}

/// `shared_preferences` (copia in memoria letta all'avvio, scritture asincrone).
class SharedPreferencesStore implements KeyValueStore {
  SharedPreferencesStore(this._prefs);

  final SharedPreferences _prefs;

  static Future<KeyValueStore> open() async {
    try {
      return SharedPreferencesStore(await SharedPreferences.getInstance());
    } catch (e) {
      // Nessun archivio: l'app funziona lo stesso, senza ricordare nulla.
      return MemoryKeyValueStore();
    }
  }

  @override
  String? getString(String key) => _prefs.getString(key);

  @override
  Future<void> setString(String key, String value) => _prefs.setString(key, value);

  @override
  Future<void> remove(String key) => _prefs.remove(key);

  @override
  Future<void> clear() => _prefs.clear();
}

/// Sovrascritto in `main.dart` con [SharedPreferencesStore]; nei test resta in memoria.
final keyValueStoreProvider = Provider<KeyValueStore>((ref) => MemoryKeyValueStore());
