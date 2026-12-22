import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_failure.dart';
import 'validators.dart';

enum AppRole {
  customer,
  staff,
  admin,
  /// Rider (Fase 1b): usa la sua app, non il pannello ("Accesso non autorizzato").
  rider;

  static AppRole fromDb(String value) => switch (value) {
        'customer' => AppRole.customer,
        'staff' => AppRole.staff,
        'admin' => AppRole.admin,
        'rider' => AppRole.rider,
        _ => throw FormatException('Ruolo sconosciuto: $value'),
      };
}

class Profile {
  const Profile({required this.id, required this.role, this.locationId});

  final String id;
  final AppRole role;
  final String? locationId;

  /// Solo staff e admin usano il pannello e registrano token push 'staff'.
  bool get usesPanel => role == AppRole.staff || role == AppRole.admin;

  factory Profile.fromRow(Map<String, dynamic> row) => Profile(
        id: row['id'] as String,
        role: AppRole.fromDb(row['role'] as String),
        locationId: row['location_id'] as String?,
      );
}

/// Emette l'id utente solo quando cambia davvero: i rinnovi del token
/// (stesso id) non devono ricaricare il profilo né smontare il pannello.
/// [initial] è l'id già noto all'ascoltatore: il primo evento uguale è scartato.
/// Gli errori dello stream si scartano: `onAuthStateChange` è un ReplaySubject che li
/// ripete ai nuovi iscritti, e con `await for` il primo errore chiuderebbe lo stream.
Stream<String?> userIdChanges(Stream<String?> raw, {String? initial}) async* {
  var last = initial;
  await for (final id in raw.handleError(_ignoreAuthStreamError)) {
    if (id == last) continue;
    last = id;
    yield id;
  }
}

void _ignoreAuthStreamError(Object _) {}

abstract class AuthRepository {
  Stream<String?> authUserIdChanges();
  String? get currentUserId;
  Future<void> signIn({required String email, required String password});

  /// Recupero password, passo 1: invia il codice di 6 cifre per email. Lancia [AuthFailure].
  Future<void> sendPasswordResetCode(String email);

  /// Passo 2: verifica il codice. Se è giusto GoTrue crea la sessione e il codice è
  /// consumato: il passo 3 non deve più chiederlo. Lancia [AuthFailure].
  Future<void> verifyRecoveryCode({required String email, required String code});

  /// Passo 3 (ritentabile senza codice) e «Cambia password»: salva la nuova password
  /// dell'utente collegato. Lancia [AuthFailure].
  Future<void> updatePassword(String newPassword);
  Future<void> signOut();
  Future<Profile> loadProfile(String userId);
}

class SupabaseAuthRepository implements AuthRepository {
  /// [rawIdEvents] sostituisce `onAuthStateChange` (solo test).
  SupabaseAuthRepository(this._client, {this.rawIdEvents});

  final SupabaseClient _client;
  final Stream<String?>? rawIdEvents;

  @override
  String? get currentUserId => _client.auth.currentUser?.id;

  @override
  Stream<String?> authUserIdChanges() => userIdChanges(
        rawIdEvents ??
            _client.auth.onAuthStateChange
                .handleError(_ignoreAuthStreamError)
                .map((state) => state.session?.user.id),
        initial: currentUserId,
      );

  @override
  Future<void> signIn({required String email, required String password}) async {
    await _client.auth.signInWithPassword(email: email, password: password);
  }

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } catch (e) {
      throw mapAuthError(e);
    }
  }

  @override
  Future<void> sendPasswordResetCode(String email) =>
      _guard(() => _client.auth.resetPasswordForEmail(cleanText(email)));

  @override
  Future<void> verifyRecoveryCode({required String email, required String code}) => _guard(
        () => _client.auth
            .verifyOTP(type: OtpType.recovery, email: cleanText(email), token: code.trim()),
      );

  @override
  Future<void> updatePassword(String newPassword) =>
      _guard(() => _client.auth.updateUser(UserAttributes(password: newPassword)));

  @override
  Future<void> signOut() => _client.auth.signOut();

  @override
  Future<Profile> loadProfile(String userId) async {
    final row = await _client
        .from('profiles')
        .select('id, role, location_id')
        .eq('id', userId)
        .maybeSingle();
    if (row == null) throw StateError('Profilo non trovato');
    return Profile.fromRow(row);
  }
}

/// Sovrascritto in `main.dart` (e nei test).
final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => throw UnimplementedError('authRepositoryProvider non sovrascritto'),
);

final authUserIdProvider = StreamProvider<String?>(
  (ref) async* {
    final repo = ref.watch(authRepositoryProvider);
    yield repo.currentUserId;
    yield* repo.authUserIdChanges();
  },
  retry: (_, _) => null,
);

/// `null` quando non c'è sessione. Nessun retry automatico (Riverpod 3):
/// la pagina di errore deve restare stabile finché l'utente non preme "Riprova".
final currentProfileProvider = FutureProvider<Profile?>(
  (ref) async {
    final userId = await ref.watch(authUserIdProvider.future);
    if (userId == null) return null;
    return ref.watch(authRepositoryProvider).loadProfile(userId);
  },
  retry: (_, _) => null,
);
