import 'dart:async';

import 'package:admin/auth/auth_errors.dart';
import 'package:admin/auth/auth_failure.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeClientException implements Exception {}

void main() {
  AuthFailureKind kind(Object e) => mapAuthError(e).kind;

  test('codici GoTrue -> tipi', () {
    expect(kind(const AuthException('x', code: 'otp_expired')), AuthFailureKind.invalidCode);
    expect(kind(const AuthException('x', code: 'same_password')), AuthFailureKind.samePassword);
    expect(kind(const AuthException('x', code: 'weak_password')), AuthFailureKind.weakPassword);
    expect(kind(const AuthException('x', code: 'over_email_send_rate_limit')),
        AuthFailureKind.tooManyAttempts);
    expect(kind(const AuthException('x', statusCode: '429')), AuthFailureKind.tooManyAttempts);
    expect(kind(const AuthException('x', code: 'reauthentication_needed')),
        AuthFailureKind.reauthenticationNeeded);
    expect(kind(const AuthException('x', code: 'session_not_found')), AuthFailureKind.sessionExpired);
    expect(kind(const AuthException('x', statusCode: '401')), AuthFailureKind.sessionExpired);
    expect(kind(const AuthException('x', code: 'boh')), AuthFailureKind.unknown);
  });

  test('rete distinta da tutto il resto', () {
    expect(kind(TimeoutException('t')), AuthFailureKind.network);
    expect(kind(AuthRetryableFetchException(message: 'x')), AuthFailureKind.network);
    expect(kind(_FakeClientException()), AuthFailureKind.network);
    expect(kind(Exception('altro')), AuthFailureKind.unknown);
  });

  test('i messaggi non contengono mai il testo del server', () {
    const e = AuthException('SEGRETO del server', code: 'otp_expired');
    expect(describeAuthError(e), isNot(contains('SEGRETO')));
    expect(describeAuthError(e), 'Codice non valido o scaduto: chiedine uno nuovo');
    expect(describeAuthError(Exception('SEGRETO')), genericAuthMessage);
    expect(describeAuthError(TimeoutException('t')), networkAuthMessage);
  });

  test('richiesta del codice: messaggio sempre uguale, tranne rete e troppi tentativi', () {
    expect(describePasswordResetRequest(null), passwordResetSentMessage);
    // Utente inesistente, errore del server e simili: stesso testo di quando va a buon fine.
    expect(describePasswordResetRequest(const AuthException('User not found', code: 'user_not_found')),
        passwordResetSentMessage);
    expect(describePasswordResetRequest(Exception('boom')), passwordResetSentMessage);
    expect(passwordResetRequestAccepted(Exception('boom')), isTrue);
    expect(describePasswordResetRequest(TimeoutException('t')), networkAuthMessage);
    expect(passwordResetRequestAccepted(TimeoutException('t')), isFalse);
    expect(describePasswordResetRequest(const AuthException('x', statusCode: '429')),
        'Troppi tentativi: riprova tra qualche minuto');
    expect(passwordResetRequestAccepted(const AuthException('x', statusCode: '429')), isFalse);
  });
}
