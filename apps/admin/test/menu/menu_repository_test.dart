import 'package:admin/menu/menu_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'menu_fakes.dart';

void main() {
  group('describeMenuError', () {
    const expected = {
      'invalid_payload': 'Dati del prodotto non validi',
      'invalid_price': 'Prezzo non valido',
      'invalid_group': 'Gruppo di aggiunte non valido: controlla minimo e massimo',
      'category_not_found': 'Categoria non trovata',
      'forbidden': 'Operazione non consentita',
      'product_not_in_location': 'Prodotto non presente in questa sede',
      'not_authenticated': 'Sessione scaduta: accedi di nuovo',
      'invalid_request': 'Richiesta non valida',
    };
    const generic = 'Operazione non riuscita. Riprova.';

    test('ogni codice ha il suo messaggio italiano', () {
      expected.forEach((code, msg) => expect(describeMenuError(pgCode(code)), msg, reason: code));
      expect(describeMenuError(PostgrestException(message: ' forbidden ')), 'Operazione non consentita');
    });

    test('23503 -> "La categoria contiene prodotti" solo cancellando una categoria', () {
      final fk = pgCode(
          'update or delete on table "categories" violates foreign key constraint "products_category_id_fkey"',
          code: '23503');
      expect(describeMenuError(fk, categoryDeletion: true), 'La categoria contiene prodotti');
      expect(describeMenuError(fk), generic);
      expect(describeMenuError(pgCode('forbidden'), categoryDeletion: true),
          'Operazione non consentita');
    });

    test('sconosciuti e altri errori -> generico, mai testo grezzo', () {
      final raw = [
        pgCode('duplicate key value violates unique constraint "x"', code: '23505'),
        pgCode('new row violates row-level security policy', code: '42501'),
        Exception('SocketException: rete giù'),
        StateError('x'),
        'invalid_price', // non un PostgrestException
      ];
      for (final e in raw) {
        final msg = describeMenuError(e);
        expect(msg, generic, reason: '$e');
        expect(describeMenuError(e, categoryDeletion: true), generic, reason: '$e');
      }
    });
  });

  test('menuRepositoryProvider va sovrascritto', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(() => c.read(menuRepositoryProvider), throwsA(anything));
  });

  test('SupabaseMenuRepository implementa MenuRepository (solo tipo)', () {
    MenuRepository Function(SupabaseClient) make = SupabaseMenuRepository.new;
    expect(make, isNotNull);
  });
}
