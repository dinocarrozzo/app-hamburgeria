import 'package:flutter_test/flutter_test.dart';
import 'package:rider/core/app_config.dart';

void main() {
  test('configurazione completa', () {
    const c = AppConfig(supabaseUrl: 'https://abc.supabase.co', supabaseAnonKey: 'k');
    expect(c.isComplete, isTrue);
    expect(c.missing, isEmpty);
    expect(c.privacyContactEmail, '');
  });

  test('mancano entrambe', () {
    const c = AppConfig(supabaseUrl: '', supabaseAnonKey: ' ');
    expect(c.isComplete, isFalse);
    expect(c.missing, ['SUPABASE_URL', 'SUPABASE_ANON_KEY']);
  });

  test('indirizzo non valido', () {
    for (final url in ['abc.supabase.co', 'ftp://x.y', 'https://', 'qualcosa']) {
      expect(AppConfig(supabaseUrl: url, supabaseAnonKey: 'k').missing, ['SUPABASE_URL'], reason: url);
    }
    expect(const AppConfig(supabaseUrl: 'http://127.0.0.1:54321', supabaseAnonKey: 'k').isComplete, isTrue);
  });

  test('PRIVACY_CONTACT_EMAIL è facoltativa e non entra tra le impostazioni obbligatorie', () {
    const c = AppConfig(supabaseUrl: 'https://a.b', supabaseAnonKey: 'k', privacyContactEmail: '');
    expect(c.isComplete, isTrue);
  });
}
