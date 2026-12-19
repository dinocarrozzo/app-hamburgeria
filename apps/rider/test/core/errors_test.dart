import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rider/core/errors.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SocketException implements Exception {}

void main() {
  group('describeRiderError: mai testo grezzo del server', () {
    test('codici noti', () {
      expect(describeRiderError(const PostgrestException(message: 'not_in_shift', code: 'P0001')), 'Apri prima il turno');
      expect(describeRiderError(const PostgrestException(message: 'not_authenticated')),
          'Sessione scaduta: esci e accedi di nuovo');
    });

    test('codice sconosciuto o testo del server -> messaggio generico', () {
      for (final m in ['codice_mai_visto', 'duplicate key value violates unique constraint "x"', '']) {
        expect(describeRiderError(PostgrestException(message: m)), genericErrorMessage, reason: m);
      }
      expect(describeRiderError(StateError('dettaglio interno')), genericErrorMessage);
      expect(genericErrorMessage, 'Qualcosa non ha funzionato. Riprova tra poco.');
    });

    test('rete', () {
      expect(describeRiderError(TimeoutException('t')), networkErrorMessage);
      expect(describeRiderError(SocketException()), networkErrorMessage);
    });
  });
}
