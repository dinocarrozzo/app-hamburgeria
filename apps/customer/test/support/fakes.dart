import 'dart:async';

import 'package:customer/auth/auth_failure.dart';
import 'package:customer/auth/auth_repository.dart';
import 'package:customer/core/deep_link_binding.dart';
import 'package:customer/profile/profile_repository.dart';
import 'package:customer/push/push_registrar.dart';
import 'package:customer/push/push_token_source.dart';

/// Registro condiviso per verificare l'ordine delle chiamate.
class CallLog {
  final List<String> entries = [];
}

class FakeAuthRepository implements AuthRepository {
  FakeAuthRepository({this.userId, this.email, CallLog? log}) : log = log ?? CallLog();

  final CallLog log;
  String? userId;
  String? email;
  final _raw = StreamController<String?>.broadcast();

  /// Utente che `signIn`, `verifySignupCode` e `verifyRecoveryCode` collegano.
  String signedInUserId = 'u-1';

  final List<({String email, String password})> signIns = [];
  final List<Map<String, String>> signUps = [];
  final List<({String email, String code})> verifications = [];
  final List<String> resends = [];
  final List<String> resetRequests = [];
  final List<({String email, String code})> recoveryCodes = [];
  final List<String> passwordUpdates = [];

  Object? signInError;
  Object? signUpError;
  Object? verifyError;
  Object? resendError;
  Object? resetRequestError;
  Object? recoveryError;
  Object? updatePasswordError;
  /// Errore di `signOut`. Come GoTrue, la sessione locale è già cancellata (null emesso)
  /// prima dell'errore, salvo [signOutKeepsSession] (uscita davvero non avvenuta).
  Object? signOutError;
  bool signOutKeepsSession = false;
  Completer<void>? signInGate;
  Completer<void>? signUpGate;

  /// Se impostato, codice, reinvio, richiesta di recupero, verifica del recupero e
  /// salvataggio della password lo attendono (chiamata in corso).
  Completer<void>? callGate;
  SignUpResult signUpResult = SignUpResult.confirmationRequired;

  @override
  String? get currentUserId => userId;

  @override
  String? get currentEmail => email;

  /// Eventi grezzi dell'auth (come `onAuthStateChange`), con id ripetuti ammessi.
  void emitRaw(String? id) {
    userId = id;
    _raw.add(id);
  }

  @override
  Stream<String?> userIdChanges() => distinctUserIds(_raw.stream, initial: userId);

  @override
  Future<void> signIn({required String email, required String password}) async {
    signIns.add((email: email, password: password));
    log.entries.add('signIn');
    await signInGate?.future;
    if (signInError != null) throw signInError!;
    emitRaw(signedInUserId);
  }

  @override
  Future<SignUpResult> signUp({
    required String email,
    required String password,
    required String fullName,
    required String phone,
  }) async {
    signUps.add({'email': email, 'password': password, 'full_name': fullName, 'phone': phone});
    await signUpGate?.future;
    if (signUpError != null) throw signUpError!;
    if (signUpResult == SignUpResult.signedIn) emitRaw(signedInUserId);
    return signUpResult;
  }

  @override
  Future<void> verifySignupCode({required String email, required String code}) async {
    verifications.add((email: email, code: code));
    await callGate?.future;
    if (verifyError != null) throw verifyError!;
    emitRaw(signedInUserId);
  }

  @override
  Future<void> resendSignupCode(String email) async {
    resends.add(email);
    await callGate?.future;
    if (resendError != null) throw resendError!;
  }

  @override
  Future<void> sendPasswordResetCode(String email) async {
    resetRequests.add(email);
    await callGate?.future;
    if (resetRequestError != null) throw resetRequestError!;
  }

  @override
  Future<void> verifyRecoveryCode({required String email, required String code}) async {
    recoveryCodes.add((email: email, code: code));
    await callGate?.future;
    if (recoveryError != null) throw recoveryError!;
    emitRaw(signedInUserId);
  }

  @override
  Future<void> updatePassword(String newPassword) async {
    passwordUpdates.add(newPassword);
    await callGate?.future;
    if (updatePasswordError != null) throw updatePasswordError!;
  }

  @override
  Future<void> signOut() async {
    log.entries.add('signOut');
    if (signOutError != null && signOutKeepsSession) throw signOutError!;
    emitRaw(null);
    if (signOutError != null) throw signOutError!;
  }
}

AuthFailure failure(AuthFailureKind kind) => AuthFailure(kind);

class FakeProfileRepository implements ProfileRepository {
  FakeProfileRepository([Map<String, CustomerProfile>? profiles]) : profiles = profiles ?? {};

  final Map<String, CustomerProfile> profiles;
  int loadCount = 0;
  Object? error;

  @override
  Future<CustomerProfile> load(String userId) async {
    loadCount++;
    if (error != null) throw error!;
    final p = profiles[userId];
    if (p == null) throw StateError('profilo non trovato');
    return p;
  }

  // Blocco E
  final List<({String userId, String fullName, String phone})> updates = [];
  Object? updateError;
  Map<String, dynamic> exported = {'scope': 'app_clienti', 'profile': {'full_name': 'Mario Rossi'}, 'orders': []};
  Object? exportError;
  int exports = 0;
  Object? deleteError;
  CallLog? log;

  @override
  Future<CustomerProfile> update(String userId, {required String fullName, required String phone}) async {
    updates.add((userId: userId, fullName: fullName, phone: phone));
    if (updateError != null) throw updateError!;
    final old = profiles[userId]!;
    final p = CustomerProfile(id: old.id, role: old.role, fullName: fullName, phone: phone, email: old.email);
    profiles[userId] = p;
    return p;
  }

  @override
  Future<Map<String, dynamic>> exportData() async {
    exports++;
    if (exportError != null) throw exportError!;
    return exported;
  }

  @override
  Future<void> deleteAccount() async {
    log?.entries.add('delete_my_account');
    if (deleteError != null) throw deleteError!;
  }
}

/// Errore come quello dell'RPC senza sessione.
class FakeNotAuthenticated implements Exception {}

/// Modella l'RPC: `register` assegna il token all'utente della sessione; `unregister`
/// richiede una sessione e cancella solo i token di quell'utente.
class FakePushBackend implements PushBackend {
  FakePushBackend({CallLog? log, String? Function()? sessionUser})
      : log = log ?? CallLog(),
        sessionUser = sessionUser ?? (() => 'u-test');

  final CallLog log;
  final String? Function() sessionUser;
  final Map<String, String> rows = {};
  final List<({String token, String platform, String app})> registered = [];
  final List<String> unregistered = [];
  Object? registerError;

  /// Se impostato, `register` attende questo completer (registrazione in corso).
  Completer<void>? registerGate;

  @override
  Future<void> register({required String token, required String platform, required String app}) async {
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
    final user = sessionUser();
    if (user == null) throw FakeNotAuthenticated();
    if (rows[token] == user) {
      rows.remove(token);
      unregistered.add(token);
    }
  }

  int tests = 0;
  Object? testError;

  @override
  Future<void> sendTest() async {
    if (testError != null) throw testError!;
    tests++;
  }
}

class FakePushTokenSource implements PushTokenSource {
  FakePushTokenSource({this.token = 'tok-1', this.platform = 'android'});

  String? token;
  Object? tokenError;
  final refresh = StreamController<String>.broadcast();
  int permissionRequests = 0;

  /// Se impostato, la lettura del token attende questo completer (primo avvio lento).
  Completer<void>? tokenGate;

  @override
  final String platform;

  @override
  Future<String?> currentToken() async {
    await tokenGate?.future;
    if (tokenError != null) throw tokenError!;
    return token;
  }

  @override
  Stream<String> onTokenRefresh() => refresh.stream;

  /// Permesso attuale (Blocco E) e risposta del dialogo di sistema.
  PushPermission status = PushPermission.granted;
  PushPermission requestResult = PushPermission.granted;

  @override
  Future<PushPermission> requestPermission() async {
    permissionRequests++;
    status = requestResult;
    return requestResult;
  }

  @override
  Future<PushPermission> permissionStatus() async => status;
}

class FakeLinkSource implements LinkSource {
  FakeLinkSource({this.initial});

  String? initial;
  final controller = StreamController<String>.broadcast();

  @override
  Future<String?> initialLink() async => initial;

  @override
  Stream<String> links() => controller.stream;
}
