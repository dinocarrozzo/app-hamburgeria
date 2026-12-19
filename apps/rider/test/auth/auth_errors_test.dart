import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rider/auth/auth_errors.dart';
import 'package:rider/auth/auth_failure.dart';
import 'package:rider/core/errors.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SocketException implements Exception {}

void main() {
  group('mapAuthError', () {
    AuthFailureKind kind(Object e) => mapAuthError(e).kind;

    test('codici GoTrue', () {
      expect(kind(const AuthApiException('x', code: 'invalid_credentials', statusCode: '400')),
          AuthFailureKind.invalidCredentials);
      expect(kind(const AuthApiException('x', code: 'email_not_confirmed')), AuthFailureKind.emailNotConfirmed);
      expect(kind(const AuthApiException('x', code: 'otp_expired')), AuthFailureKind.invalidCode);
      expect(kind(const AuthApiException('x', code: 'over_request_rate_limit')), AuthFailureKind.tooManyAttempts);
      expect(kind(const AuthApiException('x', statusCode: '429')), AuthFailureKind.tooManyAttempts);
      expect(kind(AuthWeakPasswordException(message: 'x', statusCode: '422', reasons: const [])),
          AuthFailureKind.weakPassword);
      expect(kind(const AuthApiException('x', code: 'same_password')), AuthFailureKind.samePassword);
      expect(kind(const AuthApiException('Invalid login credentials', statusCode: '400')), AuthFailureKind.unknown);
    });

    test('rete e altro', () {
      expect(kind(AuthRetryableFetchException()), AuthFailureKind.network);
      expect(kind(TimeoutException('t')), AuthFailureKind.network);
      expect(kind(SocketException()), AuthFailureKind.network);
      expect(kind(StateError('x')), AuthFailureKind.unknown);
    });
  });

  group('testi italiani: mai il testo del server', () {
    String msg(AuthFailureKind k) => describeAuthError(AuthFailure(k));

    test('un messaggio per ogni ramo', () {
      expect(msg(AuthFailureKind.invalidCredentials), 'Email o password non corrette');
      expect(msg(AuthFailureKind.invalidCode), 'Codice non valido o scaduto: chiedine uno nuovo');
      expect(msg(AuthFailureKind.tooManyAttempts), 'Troppi tentativi: riprova tra qualche minuto');
      expect(msg(AuthFailureKind.network), networkErrorMessage);
      expect(msg(AuthFailureKind.unknown), genericErrorMessage);
      for (final k in AuthFailureKind.values) {
        expect(msg(k), isNotEmpty);
      }
    });

    test('il testo grezzo del server non esce', () {
      const e = AuthApiException('User not found in auth.users table', code: 'user_not_found');
      expect(describeAuthError(e), genericErrorMessage);
    });
  });

  group('recupero password: messaggio neutro', () {
    test('qualunque esito tranne rete e troppi tentativi dà il messaggio neutro', () {
      expect(describePasswordResetRequest(null), passwordResetSentMessage);
      expect(describePasswordResetRequest(const AuthApiException('x', code: 'user_not_found')), passwordResetSentMessage);
      expect(describePasswordResetRequest(StateError('x')), passwordResetSentMessage);
      expect(describePasswordResetRequest(const AuthFailure(AuthFailureKind.network)), networkErrorMessage);
      expect(describePasswordResetRequest(const AuthFailure(AuthFailureKind.tooManyAttempts)),
          'Troppi tentativi: riprova tra qualche minuto');
      expect(passwordResetRequestAccepted(null), isTrue);
      expect(passwordResetRequestAccepted(const AuthFailure(AuthFailureKind.network)), isFalse);
    });
  });
}
