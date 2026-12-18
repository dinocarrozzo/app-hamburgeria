/// Configurazione solo da `--dart-define` (piano §1). Mai la service role key: qui va
/// esclusivamente la chiave anon/pubblicabile.
library;

class AppConfig {
  const AppConfig({
    required this.supabaseUrl,
    required this.supabaseAnonKey,
    this.mapTileUrl = '',
    this.mapTileAttribution = '',
  });

  /// Valori dati alla compilazione.
  static const fromEnvironment = AppConfig(
    supabaseUrl: String.fromEnvironment('SUPABASE_URL'),
    supabaseAnonKey: String.fromEnvironment('SUPABASE_ANON_KEY'),
    mapTileUrl: String.fromEnvironment('MAP_TILE_URL'),
    mapTileAttribution: String.fromEnvironment('MAP_TILE_ATTRIBUTION'),
  );

  final String supabaseUrl;
  final String supabaseAnonKey;

  /// Facoltativa: senza, nessuna mappa del rider (Blocco E, ripiego testuale).
  final String mapTileUrl;
  final String mapTileAttribution;

  /// Nomi delle impostazioni obbligatorie mancanti o non valide (vuoto = tutto a posto).
  /// L'indirizzo deve essere assoluto http(s) con un host (http solo per lo sviluppo locale).
  List<String> get missing {
    final result = <String>[];
    final url = Uri.tryParse(supabaseUrl.trim());
    final urlOk = url != null &&
        (url.scheme == 'https' || url.scheme == 'http') &&
        url.host.isNotEmpty;
    if (!urlOk) result.add('SUPABASE_URL');
    if (supabaseAnonKey.trim().isEmpty) result.add('SUPABASE_ANON_KEY');
    return result;
  }

  bool get isComplete => missing.isEmpty;
}
