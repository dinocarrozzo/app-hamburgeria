import '../core/errors.dart';

/// Che cosa fare dopo un errore di una presa o di un rilascio.
class DeliveryFailure {
  const DeliveryFailure(this.message, {this.refreshList = false, this.reloadShift = false, this.uncertain = false});

  /// Testo in italiano semplice.
  final String message;

  /// L'elenco non era aggiornato: si rilegge.
  final bool refreshList;

  /// Il turno non era come l'app credeva: si rilegge.
  final bool reloadShift;

  /// L'esito non si conosce (rete persa, risposta mai arrivata, codice sconosciuto): prima di
  /// dire qualcosa si rilegge `my_deliveries()`.
  final bool uncertain;
}

const _notConnected = 'Non è partita: controlla la connessione e riprova';

/// Errori di `claim_delivery`. Ogni codice del server ha il suo testo.
DeliveryFailure describeClaimError(Object error) {
  if (isNetworkError(error)) return const DeliveryFailure(_notConnected, uncertain: true);
  return switch (rpcErrorCode(error)) {
    'already_claimed' => const DeliveryFailure("L'ha già presa un altro rider", refreshList: true),
    'invalid_transition' => const DeliveryFailure('Questa consegna non è più disponibile', refreshList: true),
    'order_not_found' => const DeliveryFailure('Questa consegna non esiste più', refreshList: true),
    'not_in_shift' => const DeliveryFailure('Apri prima il turno', reloadShift: true),
    'forbidden' => const DeliveryFailure('Non puoi prendere questa consegna con questo account'),
    'not_authenticated' => const DeliveryFailure('Sessione scaduta: esci e accedi di nuovo'),
    _ => const DeliveryFailure(genericErrorMessage, uncertain: true),
  };
}

/// Errori di `release_delivery`.
DeliveryFailure describeReleaseError(Object error) {
  if (isNetworkError(error)) {
    return const DeliveryFailure('Non è partita: controlla la connessione e riprova', uncertain: true);
  }
  return switch (rpcErrorCode(error)) {
    'invalid_transition' => const DeliveryFailure(
      'Questa consegna non è più in corso: non c\'è nulla da rilasciare',
      refreshList: true,
    ),
    'order_not_found' => const DeliveryFailure('Questa consegna non esiste più', refreshList: true),
    'forbidden' => const DeliveryFailure('Non puoi rilasciare questa consegna'),
    'not_authenticated' => const DeliveryFailure('Sessione scaduta: esci e accedi di nuovo'),
    _ => const DeliveryFailure(genericErrorMessage, uncertain: true),
  };
}

/// Errori di `complete_delivery`. `invalid_transition` e `forbidden` vogliono dire che la
/// consegna non è più come l'app credeva (già conclusa, annullata o riassegnata dal locale): si
/// rilegge `my_deliveries()` e si spiega da lì ([refreshList]). Rete o codice sconosciuto: esito
/// incerto, si rilegge prima di dire qualcosa.
DeliveryFailure describeCompleteError(Object error) {
  if (isNetworkError(error)) {
    return const DeliveryFailure('Non è partita: controlla la connessione e riprova', uncertain: true);
  }
  return switch (rpcErrorCode(error)) {
    'invalid_transition' => const DeliveryFailure('Questa consegna non è più in corso', refreshList: true),
    'forbidden' => const DeliveryFailure('Questa consegna non è più tua', refreshList: true),
    'order_not_found' => const DeliveryFailure('Questa consegna non esiste più', refreshList: true),
    'invalid_payment' => const DeliveryFailure('Scegli se il cliente ha pagato in contanti o con il POS'),
    'not_authenticated' => const DeliveryFailure('Sessione scaduta: esci e accedi di nuovo'),
    _ => const DeliveryFailure(genericErrorMessage, uncertain: true),
  };
}
