import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rider/core/key_value_store.dart';
import 'package:rider/push/notification_permission.dart';
import 'package:rider/push/push_token_source.dart';

import '../support/fakes.dart';
import '../support/harness.dart';

void main() {
  test('testo fisso richiesto dal piano (D15)', () {
    expect(notificationsOffMessage, 'Notifiche non attive: non sentirai le nuove consegne');
  });

  test('notificationsOff: chi non funziona', () {
    expect(notificationsOff(pushAvailable: false, permission: PushPermission.granted), isTrue,
        reason: 'senza Firebase nella build non si sente nulla, qualunque sia il permesso');
    expect(notificationsOff(pushAvailable: true, permission: PushPermission.denied), isTrue);
    expect(notificationsOff(pushAvailable: true, permission: PushPermission.unknown), isTrue);
    expect(notificationsOff(pushAvailable: true, permission: PushPermission.granted), isFalse);
    expect(notificationsOff(pushAvailable: true, permission: null), isFalse, reason: 'ancora in lettura');
  });

  group('riquadro «Notifiche non attive»', () {
    testWidgets('Firebase non configurato: riquadro fisso, nessun pulsante', (t) async {
      await pumpRiderApp(t, userId: 'r-1');
      expect(find.byKey(const Key('notifications-off')), findsOneWidget);
      expect(find.text(notificationsOffMessage), findsOneWidget);
      expect(find.byKey(const Key('notifications-off-enable')), findsNothing);
    });

    testWidgets('permesso concesso: nessun riquadro', (t) async {
      await pumpRiderApp(t, userId: 'r-1', messaging: FakeMessaging());
      expect(find.byKey(const Key('notifications-off')), findsNothing);
    });

    testWidgets('permesso negato: riquadro con rimando alle impostazioni', (t) async {
      await pumpRiderApp(t,
          userId: 'r-1', messaging: FakeMessaging(), tokens: FakePushTokenSource()..status = PushPermission.denied);
      expect(find.textContaining(notificationsOffMessage), findsOneWidget);
      expect(find.textContaining('impostazioni del telefono'), findsOneWidget);
    });

    testWidgets('permesso da dare: «Attiva» lo chiede e il riquadro sparisce', (t) async {
      final tokens = FakePushTokenSource()..status = PushPermission.unknown;
      await pumpRiderApp(t, userId: 'r-1', messaging: FakeMessaging(), tokens: tokens);
      await t.tap(find.byKey(const Key('notifications-off-enable')));
      await t.pumpAndSettle();
      expect(tokens.permissionRequests, 1);
      expect(find.byKey(const Key('notifications-off')), findsNothing);
    });

    testWidgets('mai sulle schermate di accesso o per un account non rider', (t) async {
      await pumpRiderApp(t);
      expect(find.byKey(const Key('notifications-off')), findsNothing);
    });
  });

  group('pagina di spiegazione (una volta per telefono)', () {
    testWidgets('prima apertura con permesso da dare: compare; «Attiva le notifiche» chiede il permesso', (t) async {
      final tokens = FakePushTokenSource()..status = PushPermission.unknown;
      final app = await pumpRiderApp(t, userId: 'r-1', messaging: FakeMessaging(), tokens: tokens, promptDone: false);
      expect(app.location, '/notifications');
      expect(find.text('Vuoi sentire le nuove consegne?'), findsOneWidget);
      expect(tokens.permissionRequests, 0, reason: 'prima la spiegazione');
      await t.tap(find.byKey(const Key('notifications-prompt-enable')));
      await t.pumpAndSettle();
      expect(tokens.permissionRequests, 1);
      expect(app.store.getString(notificationPromptDoneKey), '1');
      expect(app.location, '/shift');
    });

    testWidgets('«Non ora»: nessun permesso richiesto e non si ripropone', (t) async {
      final tokens = FakePushTokenSource()..status = PushPermission.unknown;
      final store = MemoryKeyValueStore();
      final app = await pumpRiderApp(t,
          userId: 'r-1', messaging: FakeMessaging(), tokens: tokens, promptDone: false, store: store);
      await t.tap(find.byKey(const Key('notifications-prompt-later')));
      await t.pumpAndSettle();
      expect(tokens.permissionRequests, 0);
      expect(app.location, '/shift');
      // un nuovo avvio dell'app sullo stesso telefono: non si ripropone
      await t.pumpWidget(const SizedBox.shrink());
      final again = await pumpRiderApp(t, userId: 'r-1', messaging: FakeMessaging(), tokens: tokens, store: store);
      expect(again.location, '/shift');
    });

    testWidgets('permesso già concesso, o nessun Firebase: nessuna pagina', (t) async {
      final granted = await pumpRiderApp(t, userId: 'r-1', messaging: FakeMessaging(), promptDone: false);
      expect(granted.location, '/shift');
      await t.pumpWidget(const SizedBox.shrink());
      final none = await pumpRiderApp(t, userId: 'r-1', promptDone: false);
      expect(none.location, '/shift');
    });

    testWidgets('un account non rider non vede la pagina delle notifiche', (t) async {
      final tokens = FakePushTokenSource()..status = PushPermission.unknown;
      final app = await pumpRiderApp(t, userId: 'c-1', messaging: FakeMessaging(), tokens: tokens, promptDone: false);
      expect(app.location, '/not-rider');
      expect(tokens.permissionRequests, 0);
    });
  });
}

