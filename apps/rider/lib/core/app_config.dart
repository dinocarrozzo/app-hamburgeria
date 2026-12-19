// Adattato da apps/customer/lib/core/app_config.dart (piano Fase 3, D1): nessuna variabile MAP_* (decisions §30).
/// Configurazione solo da `--dart-define`. Mai la service role key: qui va esclusivamente la
/// chiave anon/pubblicabile.
library;

class AppConfig {
  const AppConfig({
    required this.supabaseUrl,
    required this.supabaseAnonKey,
    this.privacyContactEmail = '',
  });

  /// Valori dati alla compilazione.
  static const fromEnvironment = AppConfig(
    supabaseUrl: String.fromEnvironment('SUPABASE_URL'),
    supabaseAnonKey: String.fromEnvironment('SUPABASE_ANON_KEY'),
    privacyContactEmail: String.fromEnvironment('PRIVACY_CONTACT_EMAIL'),
  );

  final String supabaseUrl;
  final String supabaseAnonKey;

  /// Facoltativa: indirizzo a cui scrivere per i dati personali (Blocco E).
  final String privacyContactEmail;

  /// Nomi delle impostazioni obbligatorie mancanti o non valide (vuoto = tutto a posto).
  /// L'indirizzo deve essere assoluto http(s) con un host (http solo per lo sviluppo locale).
  List<String> get missing {
    final result = <String>[];
    final url = Uri.tryParse(supabaseUrl.trim());
    final urlOk = url != null && (url.scheme == 'https' || url.scheme == 'http') && url.host.isNotEmpty;
    if (!urlOk) result.add('SUPABASE_URL');
    if (supabaseAnonKey.trim().isEmpty) result.add('SUPABASE_ANON_KEY');
    return result;
  }

  bool get isComplete => missing.isEmpty;
}
