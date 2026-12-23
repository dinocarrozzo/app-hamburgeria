import 'package:customer/push/notification_device.dart';
import 'package:customer/push/push_setup.dart';
import 'package:customer/push/push_token_source.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../support/fakes.dart';
import '../support/harness.dart';
import '../support/push_fakes.dart';

Finder key(String k) => find.byKey(Key(k));

Future<TestApp> open(WidgetTester t,
    {String? userId = 'u-1',
    FakePushTokenSource? tokens,
    FakeNotificationDevice? device,
    PushSetupController Function()? setup}) async {
  t.view.physicalSize = const Size(800, 2400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final app = await pumpCustomerApp(t, userId: userId, tokens: tokens, device: device, pushSetup: setup);
  await app.go('/notification-status');
  return app;
}

void main() {
  testWidgets('tutto a posto: nessuna riga rossa, solo 6 caratteri del token', (t) async {
    await open(t, tokens: FakePushTokenSource(token: 'abcdef-RESTO-SEGRETO'));
    expect(find.byIcon(Icons.cancel), findsNothing);
    expect(find.text('Letto: abcdef…'), findsOneWidget);
    expect(find.textContaining('SEGRETO'), findsNothing);
    expect(find.textContaining('Riuscita alle'), findsOneWidget);
    expect(find.text('Presenti e attivi'), findsOneWidget);
  });

  testWidgets('ospite: accesso in rosso, «Accedi», nessuna prova', (t) async {
    final app = await open(t, userId: null);
    expect(find.textContaining('Non eseguito'), findsOneWidget);
    expect(find.text('Nessun tentativo concluso'), findsOneWidget);
    expect(key('status-test'), findsNothing);
    await t.tap(key('status-login'));
    await t.pumpAndSettle();
    expect(app.location, '/login');
  });

  testWidgets('token non letto: codice; «Riprova» registra', (t) async {
    final tokens = FakePushTokenSource()
      ..tokenError = PlatformException(code: 'x', message: 'java.io.IOException: AUTHENTICATION_FAILED');
    final app = await open(t, tokens: tokens);
    expect(find.text('Non letto (codice: AUTHENTICATION_FAILED)'), findsOneWidget);
    expect(find.textContaining('codice del telefono non letto, codice: AUTHENTICATION_FAILED'), findsOneWidget);
    tokens.tokenError = null;
    await t.tap(key('status-retry'));
    await t.pumpAndSettle();
    expect(app.push.rows['tok-1'], 'u-1');
    expect(find.text('Telefono registrato.'), findsOneWidget);
    expect(find.byIcon(Icons.cancel), findsNothing);
  });

  testWidgets('Firebase non avviato: codice; «Riprova» lo riavvia e registra il token', (t) async {
    final tokens = FakePushTokenSource();
    final app = await open(t,
        setup: () => PushSetupController(
            initial: const PushSetup.disabled(error: 'timeout'), init: () async => PushSetup(tokens, FakeMessaging())));
    expect(find.text('Non avviato (codice: timeout)'), findsOneWidget);
    await t.tap(key('status-retry'));
    await t.pumpAndSettle();
    expect(find.text('Avviato'), findsOneWidget);
    expect(app.push.rows['tok-1'], 'u-1');
  });

  testWidgets('permesso: da chiedere -> «Attiva»; bloccato -> impostazioni', (t) async {
    final tokens = FakePushTokenSource()..status = PushPermission.unknown;
    final app = await open(t, tokens: tokens);
    await t.tap(key('status-enable'));
    await t.pumpAndSettle();
    expect(app.tokens.permissionRequests, 1);
    expect(find.text('Concesso'), findsOneWidget);
    tokens.status = PushPermission.permanentlyDenied;
    await t.tap(key('status-retry'));
    await t.pumpAndSettle();
    expect(key('status-enable'), findsNothing);
    await t.tap(key('status-settings'));
    await t.pumpAndSettle();
    expect(app.settings.opened, 1);
  });

  testWidgets('canali mancanti o spenti', (t) async {
    await open(t,
        device: FakeNotificationDevice()
          ..value = const DeviceNotificationStatus(sdk: 34, channels: {'orders': false, 'info': true}));
    expect(find.text('Mancano: Promozioni. Spenti nelle impostazioni: Ordini'), findsOneWidget);
  });

  testWidgets('notifica di prova: inviata, troppo presto, funzione non installata', (t) async {
    final app = await open(t);
    await t.tap(key('status-test'));
    await t.pumpAndSettle();
    expect(app.push.tests, 1);
    expect(find.textContaining('Prova in partenza'), findsOneWidget);
    app.push.testError = const PostgrestException(message: 'too_many_requests', code: 'P0001');
    await t.tap(key('status-test'));
    await t.pumpAndSettle();
    expect(find.textContaining('Aspetta un minuto'), findsOneWidget);
    app.push.testError = const PostgrestException(message: 'Could not find the function', code: 'PGRST202');
    await t.tap(key('status-test'));
    await t.pumpAndSettle();
    expect(find.text('La notifica di prova non è ancora disponibile.'), findsOneWidget);
  });

  test('stato dei canali: risposta non valida -> null', () {
    expect(DeviceNotificationStatus.tryParse({'sdk': 34, 'channels': {'orders': true}})!.channels, {'orders': true});
    for (final bad in [null, 3, <String, Object>{}, {'sdk': 'x', 'channels': <String, bool>{}}]) {
      expect(DeviceNotificationStatus.tryParse(bad), isNull);
    }
  });
}
