import 'package:customer/push/push_token_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import '../support/harness.dart';

const promptTitle = 'Vuoi sapere quando il tuo ordine è pronto?';

Future<void> login(TestApp app) async {
  await app.go('/login');
  await app.auth.signIn(email: 'mario@posta.it', password: 'password1');
  await app.tester.pumpAndSettle();
}

void main() {
  group('Permesso di notifica (E2)', () {
    testWidgets('mai all\'avvio a freddo, anche con permesso da decidere', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.unknown;
      final app = await pumpCustomerApp(tester, userId: 'u-1', tokens: tokens);
      expect(find.text(promptTitle), findsNothing);
      expect(app.tokens.permissionRequests, 0);
    });

    testWidgets('dopo l\'accesso: spiegazione, poi «Attiva le notifiche» chiede il permesso', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.unknown;
      final app = await pumpCustomerApp(tester, tokens: tokens);
      expect(app.tokens.permissionRequests, 0);
      await login(app);
      expect(find.text(promptTitle), findsOneWidget);
      expect(app.tokens.permissionRequests, 0, reason: 'prima la spiegazione, poi il dialogo di sistema');
      await tester.tap(find.text('Attiva le notifiche'));
      await tester.pumpAndSettle();
      expect(app.tokens.permissionRequests, 1);
      expect(find.text(promptTitle), findsNothing);
    });

    testWidgets('«Non ora»: nessuna richiesta e non si ripropone al prossimo accesso', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.denied;
      final app = await pumpCustomerApp(tester, tokens: tokens);
      await login(app);
      expect(find.text(promptTitle), findsOneWidget);
      await tester.tap(find.text('Non ora'));
      await tester.pumpAndSettle();
      expect(find.text(promptTitle), findsNothing);
      expect(app.tokens.permissionRequests, 0);
      app.auth.emitRaw(null);
      app.auth.userId = null;
      await tester.pumpAndSettle();
      await login(app);
      expect(find.text(promptTitle), findsNothing);
    });

    testWidgets('permesso già concesso o push non disponibili: nessuna pagina', (tester) async {
      final app = await pumpCustomerApp(tester);
      await login(app);
      expect(find.text(promptTitle), findsNothing);
      final tokens = FakePushTokenSource()..status = PushPermission.notApplicable;
      final app2 = await pumpCustomerApp(tester, tokens: tokens);
      await login(app2);
      expect(find.text(promptTitle), findsNothing);
    });

    testWidgets('dopo la registrazione con il codice: la pagina compare', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.unknown;
      final app = await pumpCustomerApp(tester, tokens: tokens);
      await app.go('/signup');
      await app.auth.verifySignupCode(email: 'mario@posta.it', code: '123456');
      await tester.pumpAndSettle();
      expect(find.text(promptTitle), findsOneWidget);
    });
  });

  group('Notifiche nel profilo', () {
    testWidgets('attive', (tester) async {
      final app = await pumpCustomerApp(tester, userId: 'u-1');
      await app.go('/profile');
      expect(find.text('Notifiche attive'), findsOneWidget);
    });

    testWidgets('disattivate: «Apri impostazioni» apre le impostazioni del telefono', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.denied..requestResult = PushPermission.denied;
      final app = await pumpCustomerApp(tester, userId: 'u-1', tokens: tokens);
      await app.go('/profile');
      expect(find.text('Notifiche disattivate'), findsOneWidget);
      await tester.ensureVisible(find.text('Apri impostazioni'));
      await tester.tap(find.text('Apri impostazioni'));
      await tester.pumpAndSettle();
      expect(app.settings.opened, 1);
    });

    testWidgets('da decidere: «Attiva le notifiche» dal profilo chiede il permesso', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.unknown;
      final app = await pumpCustomerApp(tester, userId: 'u-1', tokens: tokens);
      await app.go('/profile');
      await tester.ensureVisible(find.byKey(const Key('notifications-enable')));
      await tester.tap(find.byKey(const Key('notifications-enable')));
      await tester.pumpAndSettle();
      expect(app.tokens.permissionRequests, 1);
      expect(find.text('Notifiche attive'), findsOneWidget);
    });

    testWidgets('non disponibili su questo dispositivo (web)', (tester) async {
      final tokens = FakePushTokenSource()..status = PushPermission.notApplicable;
      final app = await pumpCustomerApp(tester, userId: 'u-1', tokens: tokens);
      await app.go('/profile');
      expect(find.text('Notifiche non disponibili su questo dispositivo'), findsOneWidget);
    });
  });
}
