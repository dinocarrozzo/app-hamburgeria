// Adattato da apps/customer/test/support/harness.dart (piano Fase 3, D13).
import 'dart:io';

import 'package:flutter/widgets.dart' show Key, Size;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:rider/app.dart';
import 'package:rider/auth/auth_repository.dart';
import 'package:rider/auth/rider_access.dart';
import 'package:rider/core/key_value_store.dart';
import 'package:rider/core/app_info.dart';
import 'package:rider/core/link_opener.dart';
import 'package:rider/core/text_sharer.dart';
import 'package:rider/profile/privacy_page.dart';
import 'package:rider/report/report_repository.dart';
import 'package:rider/core/rome_time.dart';
import 'package:rider/deliveries/deliveries_repository.dart';
import 'package:rider/shift/shift_repository.dart';
import 'package:rider/push/foreground_alarm.dart';
import 'package:rider/push/messaging_facade.dart';
import 'package:rider/push/push_registrar.dart';
import 'package:rider/push/push_token_source.dart';
import 'package:rider/router.dart';
import 'package:rider/tracking/location_backend.dart';
import 'package:rider/tracking/location_notice.dart';
import 'package:rider/tracking/position_source.dart';

import 'delivery_fakes.dart';
import 'report_fakes.dart';
import 'fakes.dart';
import 'position_fakes.dart';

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
  TestApp(this.tester, this.auth, this.profiles, this.push, this.tokens, this.store, this.messaging, this.player,
      this.shift, this.deliveries, this.signal, this.links, this.positions, this.locations, this.reports, this.sharer);

  final WidgetTester tester;
  final FakeAuthRepository auth;
  final FakeRiderProfileRepository profiles;
  final FakePushBackend push;
  final FakePushTokenSource tokens;
  final MemoryKeyValueStore store;

  /// null = nessun push (Firebase non configurato).
  final FakeMessaging? messaging;
  final FakeAlertPlayer player;
  final FakeShiftRepository shift;
  final FakeDeliveriesRepository deliveries;
  final FakeSignal signal;
  final FakeLinkOpener links;
  final FakePositionSource positions;
  final FakeLocationBackend locations;
  final FakeReportRepository reports;
  final FakeTextSharer sharer;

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
  FakeShiftRepository? shift,
  FakeDeliveriesRepository? deliveries,
  FakeSignal? signal,
  FakeLinkOpener? links,
  FakePositionSource? positions,
  FakeLocationBackend? locations,
  FakeReportRepository? reports,
  FakeTextSharer? sharer,
  String privacyEmail = '',
  DateTime? now,

  /// Dimensione della finestra in dp (telefono: 412×892; tablet: 1000×700). null = quella di prova (800×600).
  Size? size,
  CallLog? log,
  double textScale = 1,
  bool settle = true,

  /// `true` = notifiche già decise: la pagina di spiegazione non si apre.
  bool promptDone = true,

  /// `true` = informativa breve sulla posizione già letta da r-1 (la pagina non si apre).
  bool noticeAcked = true,
}) async {
  final callLog = log ?? auth?.log ?? CallLog();
  final a = auth ?? FakeAuthRepository(userId: userId, log: callLog);
  final p = profiles ??
      FakeRiderProfileRepository({
        'r-1': rider1,
        'r-2': profileWithRole('r-2', 'rider'),
        'c-1': profileWithRole('c-1', 'customer'),
        's-1': profileWithRole('s-1', 'staff'),
        'a-1': profileWithRole('a-1', 'admin'),
      });
  final backend = FakePushBackend(log: callLog, sessionUser: () => a.userId);
  final tok = tokens ?? FakePushTokenSource();
  final kv = store ?? MemoryKeyValueStore();
  if (promptDone) kv.values.putIfAbsent('notification_prompt_done_v1', () => '1');
  if (noticeAcked) kv.values.putIfAbsent(locationNoticeKey('r-1'), () => locationNoticeVersion);
  final pl = player ?? FakeAlertPlayer();
  final sh = shift ?? FakeShiftRepository();
  final dl = deliveries ?? FakeDeliveriesRepository();
  final sg = signal ?? FakeSignal();
  final lk = links ?? FakeLinkOpener();
  final ps = positions ?? FakePositionSource();
  final lb = locations ?? FakeLocationBackend();
  final rp = reports ?? FakeReportRepository();
  final sr = sharer ?? FakeTextSharer();
  if (size != null) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }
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
      shiftRepositoryProvider.overrideWithValue(sh),
      deliveriesRepositoryProvider.overrideWithValue(dl),
      deliveriesSignalProvider.overrideWithValue(sg),
      linkOpenerProvider.overrideWithValue(lk),
      positionSourceProvider.overrideWithValue(ps),
      locationBackendProvider.overrideWithValue(lb),
      reportRepositoryProvider.overrideWithValue(rp),
      textSharerProvider.overrideWithValue(sr),
      privacyContactEmailProvider.overrideWithValue(privacyEmail),
      // Il testo dell'informativa si legge dal file (sincrono): l'asset vero lo prova un test a parte.
      riderPrivacyTextProvider.overrideWith((ref) => File(riderPrivacyAsset).readAsStringSync()),
      if (now != null) clockProvider.overrideWithValue(() => now),
      if (alarmMax != null) foregroundAlarmMaxDurationProvider.overrideWithValue(alarmMax),
    ],
    child: const RiderApp(),
  ));
  if (settle) await tester.pumpAndSettle();
  return TestApp(tester, a, p, backend, tok, kv, messaging, pl, sh, dl, sg, lk, ps, lb, rp, sr);
}

/// Tocca «Esci» nel profilo (in fondo alla pagina: prima lo si porta in vista).
Future<void> tapSignOut(WidgetTester t, {bool warnIfMissed = true}) async {
  final button = find.byKey(const Key('profile-signout'));
  await t.ensureVisible(button);
  await t.pump();
  await t.tap(button, warnIfMissed: warnIfMissed);
}
