import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:async';

import 'package:admin/auth/role_provider.dart';
import 'package:admin/push/push_registrar.dart';
import 'package:admin/push/push_token_source.dart';

/// Registro condiviso per verificare l'ordine delle chiamate.
class CallLog {
  final List<String> entries = [];
}

class FakeAuthRepository implements AuthRepository {
  FakeAuthRepository({this.userId, Map<String, Profile>? profiles, CallLog? log})
      : profiles = profiles ?? {},
        log = log ?? CallLog();

  final Map<String, Profile> profiles;
  final CallLog log;
  String? userId;
  final _raw = StreamController<String?>.broadcast();

  int loadCount = 0;
  final List<String> loadedIds = [];
  final List<({String email, String password})> signIns = [];
  Object? signInError;
  Object? signOutError;
  Completer<void>? signInGate;
  Object? loadError;
  Completer<void>? loadGate;

  @override
  String? get currentUserId => userId;

  /// Eventi grezzi dell'auth (come `onAuthStateChange`), con id ripetuti ammessi.
  void emitRaw(String? id) {
    userId = id;
    _raw.add(id);
  }

  @override
  Stream<String?> authUserIdChanges() => userIdChanges(_raw.stream, initial: userId);

  @override
  Future<void> signIn({required String email, required String password}) async {
    signIns.add((email: email, password: password));
    await signInGate?.future;
    if (signInError != null) throw signInError!;
  }

  final List<String> resetRequests = [];
  final List<({String email, String code})> verifies = [];
  final List<String> passwordUpdates = [];
  Object? resetError;
  Object? verifyError;
  Object? updateError;
  Completer<void>? resetGate;
  Completer<void>? verifyGate;
  Completer<void>? updateGate;
  /// Dopo una verifica riuscita il codice crea la sessione (come GoTrue), se valorizzato.
  String? userIdAfterVerify;

  @override
  Future<void> sendPasswordResetCode(String email) async {
    resetRequests.add(email);
    await resetGate?.future;
    if (resetError != null) throw resetError!;
  }

  @override
  Future<void> verifyRecoveryCode({required String email, required String code}) async {
    verifies.add((email: email, code: code));
    await verifyGate?.future;
    if (verifyError != null) throw verifyError!;
    if (userIdAfterVerify != null) emitRaw(userIdAfterVerify);
  }

  @override
  Future<void> updatePassword(String newPassword) async {
    passwordUpdates.add(newPassword);
    await updateGate?.future;
    if (updateError != null) throw updateError!;
  }

  @override
  Future<void> signOut() async {
    log.entries.add('signOut');
    if (signOutError != null) throw signOutError!;
    emitRaw(null);
  }

  @override
  Future<Profile> loadProfile(String userId) async {
    loadCount++;
    loadedIds.add(userId);
    await loadGate?.future;
    if (loadError != null) throw loadError!;
    final p = profiles[userId];
    if (p == null) throw StateError('no profile');
    return p;
  }
}

/// Errore come quello dell'RPC senza sessione.
class FakeNotAuthenticated implements Exception {
  @override
  String toString() => 'not_authenticated';
}

/// Modella l'autenticazione dell'RPC: `register` assegna il token all'utente
/// della sessione corrente (spostandone la proprietà, come `on conflict`);
/// `unregister` richiede una sessione e cancella solo i token di quell'utente.
class FakePushBackend implements PushBackend {
  FakePushBackend({CallLog? log, String? Function()? sessionUser})
      : log = log ?? CallLog(),
        sessionUser = sessionUser ?? (() => 'u-test');

  final CallLog log;
  final String? Function() sessionUser;

  /// Stato lato server: token -> proprietario.
  final Map<String, String> rows = {};
  final List<({String token, String platform, String app})> registered = [];
  /// Token realmente cancellati.
  final List<String> unregistered = [];
  Object? registerError;
  Object? unregisterError;
  Completer<void>? unregisterGate;
  Completer<void>? registerGate;

  @override
  Future<void> register({
    required String token,
    required String platform,
    required String app,
  }) async {
    log.entries.add('register:$token');
    await registerGate?.future;
    if (registerError != null) throw registerError!;
    final user = sessionUser();
    if (user == null) throw FakeNotAuthenticated();
    rows[token] = user;
    registered.add((token: token, platform: platform, app: app));
  }

  @override
  Future<void> unregister(String token) async {
    log.entries.add('unregister:$token');
    await unregisterGate?.future;
    if (unregisterError != null) throw unregisterError!;
    final user = sessionUser();
    if (user == null) throw FakeNotAuthenticated();
    if (rows[token] == user) {
      rows.remove(token);
      unregistered.add(token);
    }
  }
}

class FakePushTokenSource implements PushTokenSource {
  FakePushTokenSource({this.token, this.tokenError});

  String? token;
  Object? tokenError;
  Completer<String?>? tokenGate;
  final refresh = StreamController<String>.broadcast();

  @override
  String get platform => 'android';

  @override
  Future<String?> currentToken() async {
    if (tokenGate != null) return tokenGate!.future;
    if (tokenError != null) throw tokenError!;
    return token;
  }

  @override
  Stream<String> onTokenRefresh() => refresh.stream;

  PushPermission permission = PushPermission.granted;
  int permissionRequests = 0;
  int permissionReads = 0;

  @override
  Future<PushPermission> requestPermission() async {
    permissionRequests++;
    return permission;
  }

  @override
  Future<PushPermission> permissionStatus() async {
    permissionReads++;
    return permission;
  }
}

const staffProfile = Profile(id: 'u-staff', role: AppRole.staff, locationId: 'loc-1');
const adminProfile = Profile(id: 'u-admin', role: AppRole.admin);
const customerProfile = Profile(id: 'u-cust', role: AppRole.customer);
const riderProfile = Profile(id: 'u-rider', role: AppRole.rider, locationId: 'loc-1');

/// Cattura `debugPrint` (ripristinato a fine test) per tenere pulito l'output.
List<String> captureDebugPrint() {
  final printed = <String>[];
  final old = debugPrint;
  debugPrint = (String? m, {int? wrapWidth}) => printed.add(m ?? '');
  addTearDown(() => debugPrint = old);
  return printed;
}
