import 'package:supabase_flutter/supabase_flutter.dart';

/// Configurazione solo da `--dart-define`. Mai la service role key: qui va
/// esclusivamente la chiave anon/pubblicabile.
const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

bool get isSupabaseConfigured => supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;

/// Inizializza Supabase con la chiave pubblicabile (anon).
Future<void> initializeSupabase() =>
    Supabase.initialize(url: supabaseUrl, publishableKey: supabaseAnonKey);
