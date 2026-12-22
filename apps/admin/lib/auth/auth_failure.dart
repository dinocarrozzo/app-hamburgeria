import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthException, AuthRetryableFetchException, AuthWeakPasswordException;

/// Tipi di errore dell'accesso, senza tipi Supabase: i widget vedono solo questi.
enum AuthFailureKind {
  invalidCredentials,
  emailNotConfirmed,
  emailAlreadyRegistered,
  invalidCode,
  tooManyAttempts,
  weakPassword,
  samePassword,
  reauthenticationNeeded,
  sessionExpired,
  network,
  unknown,
}

class AuthFailure implements Exception {
  const AuthFailure(this.kind);

  final AuthFailureKind kind;

  @override
  String toString() => 'AuthFailure(${kind.name})';
}

/// Traduce un errore di Supabase Auth (o di rete) in [AuthFailure]. Si basa sui codici di
/// GoTrue (`AuthException.code`), con lo stato HTTP 429 come ripiego per i limiti; il
/// testo del server non esce mai da qui.
AuthFailure mapAuthError(Object error) {
  if (error is AuthFailure) return error;
  if (error is TimeoutException || error is AuthRetryableFetchException) {
    return const AuthFailure(AuthFailureKind.network);
  }
  if (error is AuthWeakPasswordException) return const AuthFailure(AuthFailureKind.weakPassword);
  if (error is AuthException) {
    switch (error.code) {
      case 'invalid_credentials':
        return const AuthFailure(AuthFailureKind.invalidCredentials);
      case 'email_not_confirmed':
        return const AuthFailure(AuthFailureKind.emailNotConfirmed);
      case 'user_already_exists':
      case 'email_exists':
        return const AuthFailure(AuthFailureKind.emailAlreadyRegistered);
      // GoTrue risponde otp_expired sia per il codice scaduto sia per quello sbagliato.
      case 'otp_expired':
      case 'otp_disabled':
        return const AuthFailure(AuthFailureKind.invalidCode);
      case 'over_request_rate_limit':
      case 'over_email_send_rate_limit':
      case 'over_sms_send_rate_limit':
        return const AuthFailure(AuthFailureKind.tooManyAttempts);
      case 'weak_password':
        return const AuthFailure(AuthFailureKind.weakPassword);
      case 'same_password':
        return const AuthFailure(AuthFailureKind.samePassword);
      case 'reauthentication_needed':
      case 'reauthentication_not_valid':
        return const AuthFailure(AuthFailureKind.reauthenticationNeeded);
      case 'session_expired':
      case 'session_not_found':
      case 'bad_jwt':
      case 'no_authorization':
        return const AuthFailure(AuthFailureKind.sessionExpired);
    }
    if (error.statusCode == '429') return const AuthFailure(AuthFailureKind.tooManyAttempts);
    if (error.statusCode == '401') return const AuthFailure(AuthFailureKind.sessionExpired);
    return const AuthFailure(AuthFailureKind.unknown);
  }
  // Errori del client HTTP senza risposta (offline): i nomi dei tipi cambiano fra web e
  // mobile (ClientException, SocketException), quindi si riconoscono dal tipo a runtime
  // senza importare dart:io.
  final type = error.runtimeType.toString();
  if (type.contains('SocketException') ||
      type.contains('ClientException') ||
      type.contains('HandshakeException') ||
      type.contains('TlsException')) {
    return const AuthFailure(AuthFailureKind.network);
  }
  return const AuthFailure(AuthFailureKind.unknown);
}
