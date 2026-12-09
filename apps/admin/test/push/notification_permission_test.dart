import 'package:admin/device/device_controls.dart';
import 'package:admin/push/notification_permission.dart';
import 'package:admin/push/push_token_source.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../device/fake_device_controls.dart';
import '../support/fakes.dart';

void main() {
  group('shouldShowNotificationsBanner (pura)', () {
    for (final p in PushPermission.values) {
      for (final dismissed in [false, true]) {
        final expected = p == PushPermission.denied && !dismissed;
        test('$p, chiuso=$dismissed -> $expected',
            () => expect(shouldShowNotificationsBanner(p, dismissed: dismissed), expected));
      }
    }
  });

  group('NotificationPermissionController', () {
    late FakePushTokenSource source;
    late ProviderContainer c;
    setUp(() {
      source = FakePushTokenSource(token: 't');
      c = ProviderContainer(overrides: [pushTokenSourceProvider.overrideWithValue(source)]);
      addTearDown(c.dispose);
    });
    NotificationPermissionState state() => c.read(notificationPermissionProvider);
    NotificationPermissionController ctl() => c.read(notificationPermissionProvider.notifier);

    test('all\'avvio nessuna richiesta e nessun banner', () {
      expect(state().status, PushPermission.unknown);
      expect(state().showBanner, isFalse);
      expect(source.permissionRequests, 0);
    });

    test('dopo l\'accesso: richiesta; negato -> banner; chiuso -> non torna più', () async {
      source.permission = PushPermission.denied;
      await ctl().requestAfterLogin();
      expect(source.permissionRequests, 1);
      expect(state().showBanner, isTrue);
      ctl().dismiss();
      expect(state().showBanner, isFalse);
      await ctl().requestAfterLogin(); // nuovo accesso nello stesso processo
      expect(state().showBanner, isFalse);
    });

    test('concesso: nessun banner', () async {
      await ctl().requestAfterLogin();
      expect(state().status, PushPermission.granted);
      expect(state().showBanner, isFalse);
    });

    test('refresh (ritorno dalle impostazioni) legge senza chiedere e toglie il banner', () async {
      source.permission = PushPermission.denied;
      await ctl().requestAfterLogin();
      source.permission = PushPermission.granted;
      await ctl().refresh();
      expect(source.permissionRequests, 1);
      expect(source.permissionReads, 1);
      expect(state().showBanner, isFalse);
    });

    test('refresh prima di qualunque richiesta non fa nulla', () async {
      await ctl().refresh();
      expect(source.permissionReads, 0);
    });
  });

  group('NotificationsDisabledBanner', () {
    Future<(ProviderContainer, FakeDeviceControls)> pump(WidgetTester tester, PushPermission p) async {
      final source = FakePushTokenSource(token: 't')..permission = p;
      final device = FakeDeviceControls();
      final c = ProviderContainer(overrides: [
        pushTokenSourceProvider.overrideWithValue(source),
        deviceControlsProvider.overrideWithValue(device),
      ]);
      addTearDown(c.dispose);
      await c.read(notificationPermissionProvider.notifier).requestAfterLogin();
      await tester.pumpWidget(UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(home: Scaffold(body: NotificationsDisabledBanner())),
      ));
      return (c, device);
    }

    testWidgets('negato: testo italiano, il pulsante apre le impostazioni di notifica', (tester) async {
      final (_, device) = await pump(tester, PushPermission.denied);
      expect(find.text('Le notifiche sono disattivate: apri le impostazioni del tablet per riceverle'),
          findsOneWidget);
      await tester.tap(find.text('Apri impostazioni'));
      await tester.pump();
      expect(device.calls, ['openNotificationSettings']);
    });

    testWidgets('"Chiudi" lo nasconde', (tester) async {
      await pump(tester, PushPermission.denied);
      await tester.tap(find.text('Chiudi'));
      await tester.pump();
      expect(find.textContaining('Le notifiche sono disattivate'), findsNothing);
    });

    testWidgets('concesso o non applicabile: niente', (tester) async {
      await pump(tester, PushPermission.granted);
      expect(find.textContaining('Le notifiche sono disattivate'), findsNothing);
      await pump(tester, PushPermission.notApplicable);
      expect(find.textContaining('Le notifiche sono disattivate'), findsNothing);
    });
  });
}
