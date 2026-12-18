import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_config.dart';

/// Inizializza Supabase con la chiave pubblicabile (anon). Ripristina la sessione salvata
/// prima di restituire, quindi l'id utente è già noto all'avvio dell'interfaccia.
Future<void> initializeSupabase(AppConfig config) => Supabase.initialize(
      url: config.supabaseUrl.trim(),
      publishableKey: config.supabaseAnonKey.trim(),
    );
