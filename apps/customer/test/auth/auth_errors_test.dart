import 'dart:async';

import 'package:customer/auth/auth_errors.dart';
import 'package:customer/auth/auth_failure.dart';
import 'package:customer/core/errors.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SocketException implements Exception {}

void main() {
  group('mapAuthError', () {
    AuthFailureKind kind(Object e) => mapAuthError(e).kind;

    test('codici GoTrue', () {
      expect(kind(const AuthApiException('x', code: 'invalid_credentials', statusCode: '400')),
          AuthFailureKind.invalidCredentials);
      expect(kind(const AuthApiException('x', code: 'email_not_confirmed')),
          AuthFailureKind.emailNotConfirmed);
      expect(kind(const AuthApiException('x', code: 'user_already_exists')),
          AuthFailureKind.emailAlreadyRegistered);
      expect(kind(const AuthApiException('x', code: 'email_exists')),
          AuthFailureKind.emailAlreadyRegistered);
      expect(kind(const AuthApiException('x', code: 'otp_expired')), AuthFailureKind.invalidCode);
      expect(kind(const AuthApiException('x', code: 'over_request_rate_limit')),
          AuthFailureKind.tooManyAttempts);
      expect(kind(const AuthApiException('x', code: 'over_email_send_rate_limit')),
          AuthFailureKind.tooManyAttempts);
      expect(kind(const AuthApiException('x', statusCode: '429')), AuthFailureKind.tooManyAttempts);
      expect(kind(AuthWeakPasswordException(message: 'x', statusCode: '422', reasons: const [])),
          AuthFailureKind.weakPassword);
      expect(kind(const AuthApiException('x', code: 'weak_password')), AuthFailureKind.weakPassword);
      expect(kind(const AuthApiException('Invalid login credentials', statusCode: '400')),
          AuthFailureKind.unknown);
    });

    test('rete', () {
      expect(kind(AuthRetryableFetchException()), AuthFailureKind.network);
      expect(kind(TimeoutException('t')), AuthFailureKind.network);
      expect(kind(SocketException()), AuthFailureKind.network);
    });

    test('altro', () {
      expect(kind(StateError('x')), AuthFailureKind.unknown);
      expect(kind(const AuthFailure(AuthFailureKind.invalidCode)), AuthFailureKind.invalidCode);
    });
  });

  group('describeAuthError: un messaggio per ogni ramo', () {
    String msg(AuthFailureKind k) => describeAuthError(AuthFailure(k));

    test('testi del piano', () {
      expect(msg(AuthFailureKind.invalidCredentials), 'Email o password non corrette');
      expect(msg(AuthFailureKind.emailNotConfirmed),
          'Conferma la tua email con il codice che ti abbiamo inviato');
      expect(msg(AuthFailureKind.emailAlreadyRegistered),
          'Questa email è già registrata: accedi o recupera la password');
      expect(msg(AuthFailureKind.invalidCode), 'Codice non valido o scaduto: chiedine uno nuovo');
      expect(msg(AuthFailureKind.tooManyAttempts), 'Troppi tentativi: riprova tra qualche minuto');
      expect(msg(AuthFailureKind.network), 'Connessione assente: controlla internet e riprova');
      expect(msg(AuthFailureKind.unknown), genericErrorMessage);
      expect(msg(AuthFailureKind.weakPassword), contains('Password troppo debole'));
    });

    test('mai il testo del server', () {
      const raw = AuthApiException('Database error saving new user', statusCode: '500');
      expect(describeAuthError(raw), genericErrorMessage);
      expect(describeAuthError(Exception('boom')), genericErrorMessage);
    });
  });

  group('recupero password: risposta neutra', () {
    test('successo, utente inesistente, email non confermata, codice qualunque -> neutro', () {
      expect(describePasswordResetRequest(null), passwordResetSentMessage);
      expect(describePasswordResetRequest(const AuthApiException('User not found', code: 'user_not_found')),
          passwordResetSentMessage);
      expect(describePasswordResetRequest(const AuthApiException('x', code: 'email_not_confirmed')),
          passwordResetSentMessage);
      expect(describePasswordResetRequest(const AuthApiException('x', code: 'invalid_credentials')),
          passwordResetSentMessage);
      expect(describePasswordResetRequest(StateError('x')), passwordResetSentMessage);
      expect(passwordResetRequestAccepted(null), isTrue);
    });

    test('rete e troppi tentativi si dicono (non rivelano nulla sull\'account)', () {
      expect(describePasswordResetRequest(AuthRetryableFetchException()), networkErrorMessage);
      expect(describePasswordResetRequest(const AuthApiException('x', statusCode: '429')),
          'Troppi tentativi: riprova tra qualche minuto');
      expect(passwordResetRequestAccepted(AuthRetryableFetchException()), isFalse);
    });
  });
}
