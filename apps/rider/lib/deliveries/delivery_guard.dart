import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shift/shift_repository.dart' show rpcTimeout;
import 'deliveries_controllers.dart';
import 'deliveries_repository.dart';

/// Il rider ha una consegna in corso? Serve per bloccare l'uscita dall'app e la chiusura del turno
/// (decisions §35).
enum InProgressCheck {
  /// Nessuna consegna `in_consegna`: si può uscire o chiudere il turno.
  none,

  /// C'è almeno una consegna in corso.
  yes,

  /// Non si riesce a saperlo (rete): chi decide se bloccare è il chiamante.
  unknown,
}

const exitBlockedByDeliveryMessage =
    'Hai una consegna in corso: concludila o rilasciala prima di uscire';
const exitCannotCheckMessage =
    'Non riesco a controllare se hai una consegna in corso: controlla la connessione e riprova';
const shiftEndBlockedByDeliveryMessage =
    'Hai una consegna in corso: concludila o rilasciala prima di chiudere il turno';

/// Rilegge `my_deliveries()` **dal server** (la schermata delle consegne può non essere aperta:
/// l'elenco in memoria può essere vecchio). Se la lettura fallisce ma l'elenco in memoria dice già
/// che c'è una consegna in corso, vale quello. Non lancia mai.
Future<InProgressCheck> checkDeliveryInProgress(Ref ref) async {
  try {
    final mine = await ref
        .read(deliveriesRepositoryProvider)
        .mine()
        .timeout(rpcTimeout);
    return mine.any((d) => d.inProgress)
        ? InProgressCheck.yes
        : InProgressCheck.none;
  } catch (_) {
    return ref.read(mineControllerProvider).inProgress.isNotEmpty
        ? InProgressCheck.yes
        : InProgressCheck.unknown;
  }
}

/// Per i widget: `ref.read(deliveryInProgressProvider)()`.
final deliveryInProgressProvider = Provider<Future<InProgressCheck> Function()>(
  (ref) =>
      () => checkDeliveryInProgress(ref),
);
