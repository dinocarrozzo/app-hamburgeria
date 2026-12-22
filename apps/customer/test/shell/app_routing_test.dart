import 'package:customer/auth/login_page.dart';
import 'package:customer/home/home_page.dart';
import 'package:customer/orders/orders_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import '../support/harness.dart';

const orderId = '0b6f5c1e-3a2d-4c5b-9e8f-1a2b3c4d5e6f';

Future<void> signInFromLoginPage(TestApp app) async {
  final t = app.tester;
  await t.enterText(find.byKey(const Key('login-email')), 'mario@posta.it');
  await t.enterText(find.byKey(const Key('login-password')), 'segreta123');
  await t.tap(find.byKey(const Key('login-submit')));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('splash -> home da ospite, con banner di registrazione e barra in basso', (t) async {
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final app = await pumpCustomerApp(t);
    expect(app.location, '/');
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byKey(const Key('register-banner')), findsOneWidget);
    for (final label in ['Home', 'Sedi', 'Altro']) {
      expect(find.text(label), findsWidgets);
    }
  });

  testWidgets('registrato: niente banner di registrazione', (t) async {
    final app = await pumpCustomerApp(t, userId: 'u-1');
    expect(app.location, '/');
    expect(find.byKey(const Key('register-banner')), findsNothing);
  });

  testWidgets('ospite che tocca Ordini -> accesso, e dopo l\'accesso torna agli ordini', (t) async {
    final app = await pumpCustomerApp(t);
    await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Altro')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('altro-orders')));
    await t.pumpAndSettle();
    expect(find.byType(LoginPage), findsOneWidget);
    expect(app.location, '/login?next=%2Forders');
    await signInFromLoginPage(app);
    expect(app.location, '/orders');
    expect(find.byType(OrdersPage), findsOneWidget);
  });

  testWidgets('schermate riservate: ospite -> accesso con next; registrato -> entra', (t) async {
    final app = await pumpCustomerApp(t);
    for (final path in ['/checkout', '/orders/$orderId', '/profile/delete']) {
      await app.go(path);
      expect(find.byType(LoginPage), findsOneWidget, reason: path);
      expect(app.location, '/login?next=${Uri.encodeComponent(path)}');
    }
    await signInFromLoginPage(app);
    expect(app.location, '/profile/delete');
    expect(find.text('Elimina account'), findsOneWidget);
    await app.go('/checkout');
    expect(app.location, '/checkout');
    expect(find.text('Conferma ordine'), findsOneWidget);
  });

  testWidgets('accesso dal checkout: ritorno a next', (t) async {
    final app = await pumpCustomerApp(t);
    await app.go('/checkout');
    await signInFromLoginPage(app);
    expect(app.location, '/checkout');
  });

  testWidgets('registrato su /login o /signup -> home o next', (t) async {
    final app = await pumpCustomerApp(t, userId: 'u-1');
    await app.go('/login');
    expect(app.location, '/');
    await app.go('/signup?next=%2Forders');
    expect(app.location, '/orders');
    await app.go('/login?next=https%3A%2F%2Fevil.example');
    expect(app.location, '/');
  });

  testWidgets('uscita: la sessione finita da fuori riporta le schermate riservate all\'accesso',
      (t) async {
    final app = await pumpCustomerApp(t, userId: 'u-1');
    await app.go('/orders');
    expect(find.byType(OrdersPage), findsOneWidget);
    app.auth.emitRaw(null);
    await t.pumpAndSettle();
    expect(find.byType(LoginPage), findsOneWidget);
  });

  testWidgets('percorso sconosciuto -> pagina non trovata con ritorno alla home', (t) async {
    final app = await pumpCustomerApp(t);
    await app.go('/boh');
    expect(find.text('Questa pagina non esiste.'), findsOneWidget);
    await t.tap(find.text('Torna alla home'));
    await t.pumpAndSettle();
    expect(app.location, '/');
  });

  group('collegamenti hamburgeria://', () {
    testWidgets("collegamento d'avvio aperto dopo lo splash", (t) async {
      final app = await pumpCustomerApp(t,
          links: FakeLinkSource(initial: 'hamburgeria://promo/$orderId'));
      expect(app.location, '/promo/$orderId');
      expect(find.text('Promozione'), findsOneWidget);
    });

    testWidgets("collegamento d'avvio non valido -> home", (t) async {
      final app = await pumpCustomerApp(t,
          links: FakeLinkSource(initial: 'hamburgeria://profile/delete'));
      expect(app.location, '/');
    });

    testWidgets('collegamento ad app aperta: valido, non valido, ordine rifiutato', (t) async {
      final app = await pumpCustomerApp(t);
      app.links.controller.add('hamburgeria://menu?location=$orderId');
      await t.pumpAndSettle();
      expect(app.location, '/menu?location=$orderId');
      app.links.controller.add('hamburgeria://PROMO/$orderId');
      await t.pumpAndSettle();
      expect(app.location, '/');
      await app.go('/menu');
      app.links.controller.add('hamburgeria://orders/$orderId');
      await t.pumpAndSettle();
      expect(app.location, '/', reason: 'orders/<uuid> non si apre da un link esterno');
    });
  });

  testWidgets('pulsante del carrello: apre il carrello', (t) async {
    final app = await pumpCustomerApp(t);
    expect(find.byTooltip('Carrello vuoto'), findsOneWidget);
    await t.tap(find.byKey(const Key('cart-fab')));
    await t.pumpAndSettle();
    expect(app.location, '/cart');
  });
}
