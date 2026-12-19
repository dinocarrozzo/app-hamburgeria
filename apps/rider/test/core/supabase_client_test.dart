import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rider/core/supabase_client.dart';

void main() {
  test('i link esterni non creano sessioni (solo codici di 6 cifre)', () {
    expect(supabaseAuthOptions.detectSessionInUri, isFalse);
  });

  test("initializeSupabase usa le opzioni dell'accesso", () {
    // Senza un Supabase vero il codice sorgente è la sola prova: l'opzione deve essere passata
    // a Supabase.initialize, non solo dichiarata.
    final src = File('lib/core/supabase_client.dart').readAsStringSync();
    expect(src, contains('authOptions: supabaseAuthOptions'));
  });
}
