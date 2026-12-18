import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_failure.dart';
import 'validators.dart';

/// Esito della registrazione.
enum SignUpResult {
  /// Conferma email attiva (caso normale): serve il codice di 6 cifre.
  confirmationRequired,

  /// Conferma email disattivata nel progetto: utente già collegato.
  signedIn,
}

/// Emette l'id utente solo quando cambia davvero: i rinnovi del token (stesso id) non
/// devono ricaricare il profilo. [initial] è l'id già noto: il primo evento uguale si scarta.
/// Gli errori dello stream (es. un rinnovo del token fallito offline) si scartano qui:
/// `onAuthStateChange` è un ReplaySubject che li ripete ai nuovi iscritti, e con
/// `await for` il primo errore chiuderebbe lo stream (nessun login successivo arriverebbe).
/// (Stessa correzione in apps/admin/lib/auth/role_provider.dart.)
Stream<String?> distinctUserIds(Stream<String?> raw, {String? initial}) async* {
  var last = initial;
  await for (final id in raw.handleError(_ignoreAuthStreamError)) {
    if (id == last) continue;
    last = id;
    yield id;
  }
}

void _ignoreAuthStreamError(Object _) {}

/// Accesso dei clienti. Nessun tipo Supabase esce da qui: gli errori sono [AuthFailure].
abstract class AuthRepository {
  /// Cambi dell'id utente (null = uscito), solo quando l'id cambia.
  Stream<String?> userIdChanges();
  String? get currentUserId;
  String? get currentEmail;

  Future<void> signIn({required String email, required String password});

  /// I metadati `full_name` e `phone` sono letti da `handle_new_user` (0002).
  Future<SignUpResult> signUp({
    required String email,
    required String password,
    required String fullName,
    required String phone,
  });

  Future<void> verifySignupCode({required String email, required String code});
  Future<void> resendSignupCode(String email);
  Future<void> sendPasswordResetCode(String email);

  /// Recupero, passo 1: verifica il codice. Se è giusto GoTrue crea la sessione e il codice
  /// è consumato: il passo 2 non deve più chiederlo.
  Future<void> verifyRecoveryCode({required String email, required String code});

  /// Recupero, passo 2 (ritentabile senza codice): salva la nuova password dell'utente
  /// collegato.
  Future<void> updatePassword(String newPassword);
  Future<void> signOut();
}

class SupabaseAuthRepository implements AuthRepository {
  /// [rawIdEvents] sostituisce `onAuthStateChange` (solo test).
  SupabaseAuthRepository(this._client, {this.rawIdEvents});

  final SupabaseClient _client;
  final Stream<String?>? rawIdEvents;

  GoTrueClient get _auth => _client.auth;

  @override
  String? get currentUserId => _auth.currentUser?.id;

  @override
  String? get currentEmail => _auth.currentUser?.email;

  @override
  Stream<String?> userIdChanges() => distinctUserIds(
        rawIdEvents ??
            _auth.onAuthStateChange
                .handleError(_ignoreAuthStreamError)
                .map((s) => s.session?.user.id),
        initial: currentUserId,
      );

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } catch (e) {
      throw mapAuthError(e);
    }
  }

  @override
  Future<void> signIn({required String email, required String password}) => _guard(
        () => _auth.signInWithPassword(email: cleanText(email), password: password),
      );

  @override
  Future<SignUpResult> signUp({
    required String email,
    required String password,
    required String fullName,
    required String phone,
  }) =>
      _guard(() async {
        final res = await _auth.signUp(
          email: cleanText(email),
          password: password,
          data: {'full_name': cleanText(fullName), 'phone': cleanText(phone)},
        );
        if (res.session != null) return SignUpResult.signedIn;
        // Con la conferma email attiva GoTrue non dà errore per un'email già confermata:
        // restituisce un utente senza identità (protezione contro l'enumerazione).
        final identities = res.user?.identities;
        if (identities != null && identities.isEmpty) {
          throw const AuthFailure(AuthFailureKind.emailAlreadyRegistered);
        }
        return SignUpResult.confirmationRequired;
      });

  @override
  Future<void> verifySignupCode({required String email, required String code}) => _guard(
        () => _auth.verifyOTP(type: OtpType.signup, email: cleanText(email), token: code.trim()),
      );

  @override
  Future<void> resendSignupCode(String email) =>
      _guard(() => _auth.resend(type: OtpType.signup, email: cleanText(email)));

  @override
  Future<void> sendPasswordResetCode(String email) =>
      _guard(() => _auth.resetPasswordForEmail(cleanText(email)));

  @override
  Future<void> verifyRecoveryCode({required String email, required String code}) => _guard(
        () => _auth.verifyOTP(type: OtpType.recovery, email: cleanText(email), token: code.trim()),
      );

  @override
  Future<void> updatePassword(String newPassword) =>
      _guard(() => _auth.updateUser(UserAttributes(password: newPassword)));

  @override
  Future<void> signOut() => _guard(() => _auth.signOut());
}

/// Sovrascritto in `main.dart` (e nei test).
final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => throw UnimplementedError('authRepositoryProvider non sovrascritto'),
);
