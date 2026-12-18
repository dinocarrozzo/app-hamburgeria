import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'errors.dart';

/// Errore di rete (nessuna risposta dal server)? I tipi cambiano fra web e telefono
/// (ClientException, SocketException), quindi si riconoscono dal nome del tipo senza
/// importare `dart:io` (stessa scelta di `mapAuthError`).
bool isNetworkError(Object error) {
  if (error is TimeoutException) return true;
  final type = error.runtimeType.toString();
  return type.contains('SocketException') ||
      type.contains('ClientException') ||
      type.contains('HandshakeException');
}

/// Codice nudo di un errore `P0001` delle RPC (`campaign_not_found`, ...), altrimenti null.
String? rpcErrorCode(Object error) =>
    error is PostgrestException ? error.message.trim() : null;

/// Testo italiano per un caricamento fallito: mai testo grezzo del server.
String describeLoadError(Object error) =>
    isNetworkError(error) ? networkErrorMessage : genericErrorMessage;
