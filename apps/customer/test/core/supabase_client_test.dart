import 'dart:io';

import 'package:customer/core/supabase_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('i link esterni non creano sessioni (solo codici di 6 cifre)', () {
    expect(supabaseAuthOptions.detectSessionInUri, isFalse);
  });

  test("initializeSupabase usa le opzioni dell'accesso", () {
    // Il codice sorgente è la sola prova possibile senza un Supabase vero: l'opzione
    // deve essere passata a Supabase.initialize, non solo dichiarata.
    final src = _read('lib/core/supabase_client.dart');
    expect(src, contains('authOptions: supabaseAuthOptions'));
  });
}

String _read(String path) => File(path).readAsStringSync();
