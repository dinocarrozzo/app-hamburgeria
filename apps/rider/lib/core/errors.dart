import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

/// Messaggi comuni: nessun testo tecnico del server arriva mai all'interfaccia (piano §3).
const genericErrorMessage = 'Qualcosa non ha funzionato. Riprova tra poco.';
const networkErrorMessage = 'Connessione assente: controlla internet e riprova';

/// Errore di rete (nessuna risposta dal server)? I tipi cambiano fra piattaforme
/// (ClientException, SocketException), quindi si riconoscono dal nome del tipo senza importare
/// `dart:io`.
bool isNetworkError(Object error) {
  if (error is TimeoutException) return true;
  final type = error.runtimeType.toString();
  return type.contains('SocketException') ||
      type.contains('ClientException') ||
      type.contains('HandshakeException');
}

/// Codice nudo di un errore `P0001` delle RPC (`already_claimed`, ...), altrimenti null.
String? rpcErrorCode(Object error) => error is PostgrestException ? error.message.trim() : null;

/// Testo italiano per un errore di una RPC del rider. Codice sconosciuto o testo grezzo del
/// server -> messaggio generico (mai mostrato così com'è). I Blocchi C, D ed E aggiungono qui
/// i propri codici (`already_claimed`, `not_in_shift`, ...), con testi più specifici nelle loro
/// schermate.
String describeRiderError(Object error) {
  if (isNetworkError(error)) return networkErrorMessage;
  return switch (rpcErrorCode(error)) {
    'not_authenticated' => 'Sessione scaduta: esci e accedi di nuovo',
    'forbidden' => 'Questo account non può fare questa operazione',
    'not_in_shift' => 'Apri prima il turno',
    _ => genericErrorMessage,
  };
}
