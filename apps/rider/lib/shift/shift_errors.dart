import '../core/errors.dart';

/// Esito di una chiamata sul turno, in italiano semplice (mai testo grezzo del server).
class ShiftFailure {
  const ShiftFailure(this.message, {this.reload = false});

  final String message;

  /// true = lo stato del turno non era quello che l'app credeva: si rilegge (non è un errore).
  final bool reload;
}

/// Errori di `start_shift()`. `shift_already_open` non è un errore per il rider: il turno è già
/// aperto, basta rileggerlo.
ShiftFailure describeStartShiftError(Object error) {
  if (isNetworkError(error)) {
    return const ShiftFailure('Non sono riuscito ad aprire il turno: controlla la connessione e riprova');
  }
  return switch (rpcErrorCode(error)) {
    'shift_already_open' => const ShiftFailure('', reload: true),
    'forbidden' => const ShiftFailure('Questo account non può aprire il turno'),
    'not_authenticated' => const ShiftFailure('Sessione scaduta: esci e accedi di nuovo'),
    _ => const ShiftFailure(genericErrorMessage),
  };
}

/// Errori di `end_shift()`. `no_open_shift`: il turno era già chiuso, si rilegge senza errore.
ShiftFailure describeEndShiftError(Object error) {
  if (isNetworkError(error)) {
    return const ShiftFailure('Non sono riuscito a chiudere il turno: controlla la connessione e riprova');
  }
  return switch (rpcErrorCode(error)) {
    'no_open_shift' => const ShiftFailure('', reload: true),
    'delivery_in_progress' => const ShiftFailure(
      'Hai una consegna in corso: concludila o rilasciala prima di chiudere il turno',
    ),
    'not_authenticated' => const ShiftFailure('Sessione scaduta: esci e accedi di nuovo'),
    _ => const ShiftFailure(genericErrorMessage),
  };
}
