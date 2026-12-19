import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rider/deliveries/delivery_errors.dart';

import '../support/delivery_fakes.dart';

void main() {
  group('describeClaimError: un testo per ogni codice del server', () {
    final expected = {
      'already_claimed': "L'ha già presa un altro rider",
      'invalid_transition': 'Questa consegna non è più disponibile',
      'not_in_shift': 'Apri prima il turno',
      'order_not_found': 'Questa consegna non esiste più',
      'forbidden': 'Non puoi prendere questa consegna con questo account',
      'not_authenticated': 'Sessione scaduta: esci e accedi di nuovo',
    };
    expected.forEach((code, text) {
      test(code, () {
        final f = describeClaimError(rpcError(code));
        expect(f.message, text);
        expect(f.uncertain, isFalse, reason: 'il server ha risposto: esito noto');
      });
    });

    test('azioni collegate: already_claimed e invalid_transition rileggono l\'elenco, not_in_shift il turno', () {
      expect(describeClaimError(rpcError('already_claimed')).refreshList, isTrue);
      expect(describeClaimError(rpcError('invalid_transition')).refreshList, isTrue);
      expect(describeClaimError(rpcError('order_not_found')).refreshList, isTrue);
      expect(describeClaimError(rpcError('not_in_shift')).reloadShift, isTrue);
      expect(describeClaimError(rpcError('forbidden')).refreshList, isFalse);
    });

    test('rete, timeout e codici sconosciuti: esito incerto (si rilegge my_deliveries)', () {
      expect(describeClaimError(FakeSocketException()).uncertain, isTrue);
      expect(describeClaimError(TimeoutException('x')).uncertain, isTrue);
      expect(describeClaimError(rpcError('codice_nuovo')).uncertain, isTrue);
      expect(describeClaimError(StateError('boh')).uncertain, isTrue);
      expect(describeClaimError(FakeSocketException()).message, 'Non è partita: controlla la connessione e riprova');
      expect(describeClaimError(rpcError('codice_nuovo')).message, 'Qualcosa non ha funzionato. Riprova tra poco.');
    });
  });

  group('describeReleaseError', () {
    test('codici noti, mai il testo grezzo', () {
      expect(describeReleaseError(rpcError('forbidden')).message, 'Non puoi rilasciare questa consegna');
      expect(
        describeReleaseError(rpcError('invalid_transition')).message,
        startsWith('Questa consegna non è più in corso'),
      );
      expect(describeReleaseError(rpcError('order_not_found')).message, 'Questa consegna non esiste più');
      expect(describeReleaseError(rpcError('forbidden')).uncertain, isFalse);
      expect(describeReleaseError(FakeSocketException()).uncertain, isTrue);
      expect(describeReleaseError(rpcError('xyz')).message, isNot(contains('xyz')));
    });
  });
}
