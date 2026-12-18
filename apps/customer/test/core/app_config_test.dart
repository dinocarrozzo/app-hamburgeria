import 'package:customer/core/app_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('configurazione completa', () {
    const c = AppConfig(supabaseUrl: 'https://abc.supabase.co', supabaseAnonKey: 'k');
    expect(c.isComplete, isTrue);
    expect(c.missing, isEmpty);
    expect(c.mapTileUrl, '');
  });

  test('mancano entrambe', () {
    const c = AppConfig(supabaseUrl: '', supabaseAnonKey: ' ');
    expect(c.isComplete, isFalse);
    expect(c.missing, ['SUPABASE_URL', 'SUPABASE_ANON_KEY']);
  });

  test('indirizzo non valido', () {
    for (final url in ['abc.supabase.co', 'ftp://x.y', 'https://', 'qualcosa']) {
      expect(AppConfig(supabaseUrl: url, supabaseAnonKey: 'k').missing, ['SUPABASE_URL'],
          reason: url);
    }
    expect(const AppConfig(supabaseUrl: 'http://127.0.0.1:54321', supabaseAnonKey: 'k').isComplete,
        isTrue);
  });

  test('MAP_TILE_URL facoltativa', () {
    const c = AppConfig(supabaseUrl: 'https://a.b', supabaseAnonKey: 'k', mapTileUrl: '');
    expect(c.isComplete, isTrue);
  });

  test('senza dart-define la build di test non è configurata', () {
    expect(AppConfig.fromEnvironment.isComplete, isFalse);
  });
}
