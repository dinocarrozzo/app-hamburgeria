// Adattato da apps/customer/test/support (fakes.dart, push_fakes.dart; piano Fase 3, D13).
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rider/auth/auth_failure.dart';
import 'package:rider/auth/auth_repository.dart';
import 'package:rider/auth/rider_access.dart';
import 'package:rider/push/foreground_alarm.dart';
import 'package:rider/push/messaging_facade.dart';
import 'package:rider/push/push_registrar.dart';
import 'package:rider/push/push_token_source.dart';

/// Registro condiviso per verificare l'ordine delle chiamate.
class CallLog {
  final List<String> entries = [];
}

class FakeAuthRepository implements AuthRepository {
  FakeAuthRepository({this.userId, CallLog? log}) : log = log ?? CallLog();

  final CallLog log;
  String? userId;
  final _raw = StreamController<String?>.broadcast();

  /// Utente che `signIn` e `verifyRecoveryCode` collegano.
  String signedInUserId = 'r-1';

  final List<({String email, String password})> signIns = [];
  final List<String> resetRequests = [];
  final List<({String email, String code})> recoveryCodes = [];
  final List<String> passwordUpdates = [];

  Object? signInError;
  Object? resetRequestError;
  Object? recoveryError;
  Object? updatePasswordError;

  /// Errore di `signOut`. Come GoTrue, la sessione locale è già cancellata (null emesso)
  /// prima dell'errore, salvo [signOutKeepsSession] (uscita davvero non avvenuta).
  Object? signOutError;
  bool signOutKeepsSession = false;
  Completer<void>? signInGate;
  Completer<void>? signOutGate;
  Completer<void>? callGate;

  @override
  String? get currentUserId => userId;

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
    await signOutGate?.future;
    if (signOutError != null && signOutKeepsSession) throw signOutError!;
    emitRaw(null);
    if (signOutError != null) throw signOutError!;
  }
}

AuthFailure failure(AuthFailureKind kind) => AuthFailure(kind);

class FakeRiderProfileRepository implements RiderProfileRepository {
  FakeRiderProfileRepository([Map<String, RiderProfile>? profiles]) : profiles = profiles ?? {};

  final Map<String, RiderProfile> profiles;
  int loadCount = 0;
  Object? error;

  /// Se impostato, `load` lo attende (profilo in lettura).
  Completer<void>? gate;

  @override
  Future<RiderProfile> load(String userId) async {
    loadCount++;
    await gate?.future;
    if (error != null) throw error!;
    final p = profiles[userId];
    if (p == null) throw StateError('profilo non trovato');
    return p;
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
}

class FakePushTokenSource implements PushTokenSource {
  FakePushTokenSource({this.token = 'tok-1', this.platform = 'android'});

  String? token;
  Object? tokenError;
  final refresh = StreamController<String>.broadcast();
  int permissionRequests = 0;

  @override
  final String platform;

  @override
  Future<String?> currentToken() async {
    if (tokenError != null) throw tokenError!;
    return token;
  }

  @override
  Stream<String> onTokenRefresh() => refresh.stream;

  /// Permesso attuale e risposta del dialogo di sistema.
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

/// Firebase Messaging finto: i test spingono tocchi e messaggi in primo piano.
class FakeMessaging implements MessagingFacade {
  FakeMessaging({this.initial});

  Map<String, dynamic>? initial;
  final opened = StreamController<Map<String, dynamic>>.broadcast();
  final foreground = StreamController<PushMessage>.broadcast();
  int initialReads = 0;

  @override
  Future<Map<String, dynamic>?> getInitialMessage() async {
    initialReads++;
    final value = initial;
    initial = null;
    return value;
  }

  @override
  Stream<Map<String, dynamic>> get onMessageOpenedApp => opened.stream;

  @override
  Stream<PushMessage> get onMessage => foreground.stream;

  @override
  Future<String?> getToken() async => 'tok-1';

  @override
  Stream<String> get onTokenRefresh => const Stream.empty();

  @override
  Future<PushPermission> permissionStatus() async => PushPermission.granted;

  @override
  Future<PushPermission> requestPermission() async => PushPermission.granted;
}

/// Suono finto: conta avvii e arresti.
class FakeAlertPlayer implements AlertPlayer {
  int starts = 0;
  int stops = 0;
  bool get playing => starts > stops;

  @override
  Future<void> startLoop() async => starts++;

  @override
  Future<void> stop() async => stops++;
}

/// Contenitore minimo per i test di unità dell'allarme interno (nessuna interfaccia).
ProviderContainer alarmContainer(FakeAlertPlayer player, {Duration? max}) {
  final container = ProviderContainer(overrides: [
    alertPlayerProvider.overrideWithValue(player),
    if (max != null) foregroundAlarmMaxDurationProvider.overrideWithValue(max),
  ]);
  return container;
}
