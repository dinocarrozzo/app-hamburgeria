import 'package:admin/auth/login_page.dart';
import 'package:admin/auth/role_provider.dart';
import 'package:admin/device/device_controls.dart';
import 'package:admin/main.dart';
import 'package:admin/push/messaging_facade.dart';
import 'package:admin/push/notification_router.dart';
import 'package:admin/push/push_open.dart';
import 'package:admin/push/push_registrar.dart';
import 'package:admin/push/push_setup.dart';
import 'package:admin/push/push_token_source.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'push/fake_messaging.dart';
import 'support/fakes.dart';

void main() {
  testWidgets('Firebase non configurato: nessun push, l\'app parte e mostra l\'accesso',
      (tester) async {
    final logs = <String>[];
    final setup = await initPushSetup(
      isAndroid: true,
      initializeFirebase: () async => throw Exception('no google-services.json'),
      createMessaging: FakeMessaging.new,
      log: logs.add,
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
        pushBackendProvider.overrideWithValue(FakePushBackend()),
        ...platformOverrides(setup, isAndroid: true),
      ],
      child: const AdminApp(),
    ));
    await tester.pump();
    expect(find.byType(LoginPage), findsOneWidget);
    final c = ProviderScope.containerOf(tester.element(find.byType(LoginPage)));
    expect(c.read(pushTokenSourceProvider), isA<NoPushTokenSource>());
    expect(c.read(messagingFacadeProvider), isNull);
    expect(c.read(deviceControlsProvider), isA<MethodChannelDeviceControls>());
    expect(find.byType(PushOpenBinding), findsOneWidget);
    expect(logs.single, contains('Firebase non configurato'));
  });

  testWidgets('con FCM: un tap ad app chiusa è raccolto prima dell\'accesso e resta in attesa',
      (tester) async {
    final messaging = FakeMessaging()..initialMessage = {'kind': 'new_order', 'order_id': 'o-1'};
    final setup = await initPushSetup(
      isAndroid: true,
      initializeFirebase: () async {},
      createMessaging: () => messaging,
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
        pushBackendProvider.overrideWithValue(FakePushBackend()),
        ...platformOverrides(setup, isAndroid: false),
      ],
      child: const AdminApp(),
    ));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(LoginPage)));
    expect(c.read(deviceControlsProvider), isA<NoopDeviceControls>());
    // Nessuno ascolta ancora (schermata di accesso): la richiesta arriva al primo ascoltatore.
    final got = <String>[];
    c.read(notificationRouterProvider).openOrderRequests.listen(got.add);
    await tester.pump();
    expect(got, ['o-1']);
  });
}
