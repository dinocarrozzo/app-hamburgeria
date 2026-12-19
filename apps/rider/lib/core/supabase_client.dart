// Copiato da apps/customer/lib/core/supabase_client.dart (piano Fase 3, D1).
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_config.dart';

/// L'app usa solo codici di 6 cifre (primo accesso e recupero password), mai link magici:
/// senza `detectSessionInUri: false` supabase_flutter tratterebbe come sessione qualunque
/// link con `access_token`, `code` o `error` (iniezione di sessione).
const supabaseAuthOptions = FlutterAuthClientOptions(detectSessionInUri: false);

/// Inizializza Supabase con la chiave pubblicabile (anon). Ripristina la sessione salvata
/// prima di restituire, quindi l'id utente è già noto all'avvio dell'interfaccia.
Future<void> initializeSupabase(AppConfig config) => Supabase.initialize(
      url: config.supabaseUrl.trim(),
      publishableKey: config.supabaseAnonKey.trim(),
      authOptions: supabaseAuthOptions,
    );
