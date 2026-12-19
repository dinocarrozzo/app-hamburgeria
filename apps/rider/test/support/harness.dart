// Adattato da apps/customer/test/support/harness.dart (piano Fase 3, D13).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:rider/app.dart';
import 'package:rider/auth/auth_repository.dart';
import 'package:rider/auth/rider_access.dart';
import 'package:rider/core/key_value_store.dart';
import 'package:rider/push/foreground_alarm.dart';
import 'package:rider/push/messaging_facade.dart';
import 'package:rider/push/push_registrar.dart';
import 'package:rider/push/push_token_source.dart';
import 'package:rider/router.dart';

import 'fakes.dart';

const rider1 = RiderProfile(
  id: 'r-1',
  role: 'rider',
  fullName: 'Luca Bianchi',
  phone: '+39 333 7654321',
  email: 'luca@posta.it',
  locationId: 'loc-1',
);

RiderProfile profileWithRole(String id, String role) =>
    RiderProfile(id: id, role: role, fullName: 'Prova $role', email: '$role@posta.it', locationId: 'loc-1');

/// Tutto quello che un test può controllare dell'app avviata.
class TestApp {
  TestApp(this.tester, this.auth, this.profiles, this.push, this.tokens, this.store, this.messaging, this.player);

  final WidgetTester tester;
  final FakeAuthRepository auth;
  final FakeRiderProfileRepository profiles;
  final FakePushBackend push;
  final FakePushTokenSource tokens;
  final MemoryKeyValueStore store;

  /// null = nessun push (Firebase non configurato).
  final FakeMessaging? messaging;
  final FakeAlertPlayer player;

  ProviderContainer get container => ProviderScope.containerOf(tester.element(find.byType(RiderApp)));

  GoRouter get router => container.read(routerProvider);

  String get location => router.state.uri.toString();

  Future<void> go(String location) async {
    router.go(location);
    await tester.pumpAndSettle();
  }
}

/// Avvia l'app completa (router, splash, shell) con i repository finti.
Future<TestApp> pumpRiderApp(
  WidgetTester tester, {
  String? userId,
  FakeAuthRepository? auth,
  FakeRiderProfileRepository? profiles,
  MemoryKeyValueStore? store,
  FakeMessaging? messaging,
  FakePushTokenSource? tokens,
  FakeAlertPlayer? player,
  Duration? alarmMax,
  CallLog? log,
  double textScale = 1,
  bool settle = true,

  /// `true` = notifiche già decise: la pagina di spiegazione non si apre.
  bool promptDone = true,
}) async {
  final callLog = log ?? auth?.log ?? CallLog();
  final a = auth ?? FakeAuthRepository(userId: userId, log: callLog);
  final p = profiles ??
      FakeRiderProfileRepository({
        'r-1': rider1,
        'c-1': profileWithRole('c-1', 'customer'),
        's-1': profileWithRole('s-1', 'staff'),
        'a-1': profileWithRole('a-1', 'admin'),
      });
  final backend = FakePushBackend(log: callLog, sessionUser: () => a.userId);
  final tok = tokens ?? FakePushTokenSource();
  final kv = store ?? MemoryKeyValueStore();
  if (promptDone) kv.values.putIfAbsent('notification_prompt_done_v1', () => '1');
  final pl = player ?? FakeAlertPlayer();
  if (textScale != 1) {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }
  await tester.pumpWidget(ProviderScope(
    overrides: [
      authRepositoryProvider.overrideWithValue(a),
      riderProfileRepositoryProvider.overrideWithValue(p),
      pushBackendProvider.overrideWithValue(backend),
      pushTokenSourceProvider.overrideWithValue(tok),
      messagingFacadeProvider.overrideWithValue(messaging),
      pushTimeoutProvider.overrideWithValue(const Duration(seconds: 1)),
      keyValueStoreProvider.overrideWithValue(kv),
      alertPlayerProvider.overrideWithValue(pl),
      if (alarmMax != null) foregroundAlarmMaxDurationProvider.overrideWithValue(alarmMax),
    ],
    child: const RiderApp(),
  ));
  if (settle) await tester.pumpAndSettle();
  return TestApp(tester, a, p, backend, tok, kv, messaging, pl);
}
