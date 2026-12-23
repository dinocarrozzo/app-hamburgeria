import 'package:customer/cart/add_to_cart.dart';
import 'package:customer/cart/cart_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import '../support/menu_fixtures.dart';

void tall(WidgetTester t) {
  t.view.physicalSize = const Size(800, 2400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Finder tab(String label) => find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

const _coke = ProductSelection(
    locationId: lequileId, locationName: 'Lequile', productId: cocaId, name: 'Coca Cola', unitPriceCents: 250, quantity: 2);

void main() {
  testWidgets('barra in basso: Home, Sedi, Altro (e nient\'altro)', (t) async {
    tall(t);
    await pumpCustomerApp(t);
    final bar = t.widget<NavigationBar>(find.byType(NavigationBar));
    expect([for (final d in bar.destinations) (d as NavigationDestination).label], ['Home', 'Sedi', 'Altro']);
  });

  group('Altro: tutte le funzioni esistenti restano raggiungibili', () {
    Future<TestApp> open(WidgetTester t, {String? userId}) async {
      tall(t);
      final app = await pumpCustomerApp(t, userId: userId);
      await t.tap(tab('Altro'));
      await t.pumpAndSettle();
      expect(app.location, '/altro');
      return app;
    }

    for (final e in {
      'altro-orders': '/orders',
      'altro-profile': '/profile',
      'altro-cart': '/cart',
      'altro-news': '/news',
      'altro-loyalty': '/loyalty',
      'altro-privacy': '/privacy',
      'altro-privacy-marketing': '/privacy/marketing',
      'altro-notification-status': '/notification-status',
    }.entries) {
      testWidgets('registrato: ${e.key} -> ${e.value}', (t) async {
        final app = await open(t, userId: 'u-1');
        await t.tap(find.byKey(Key(e.key)));
        await t.pumpAndSettle();
        expect(app.location, e.value);
      });
    }

    testWidgets('ospite: Accedi e Registrati; registrato: non compaiono', (t) async {
      final app = await open(t);
      expect(find.byKey(const Key('altro-login')), findsOneWidget);
      await t.tap(find.byKey(const Key('altro-signup')));
      await t.pumpAndSettle();
      expect(app.location, '/signup');
    });

    testWidgets('registrato: niente Accedi/Registrati', (t) async {
      await open(t, userId: 'u-1');
      expect(find.byKey(const Key('altro-login')), findsNothing);
      expect(find.byKey(const Key('altro-signup')), findsNothing);
    });

    testWidgets('il carrello in «Altro» dice quanti articoli ci sono', (t) async {
      final app = await open(t);
      expect(find.text('Vuoto'), findsOneWidget);
      app.container.read(cartProvider.notifier).add(_coke);
      await t.pumpAndSettle();
      expect(find.text('2 articoli'), findsOneWidget);
    });
  });

  group('ordini e profilo restano sotto «Altro»', () {
    testWidgets('dagli Ordini la scheda evidenziata è Altro e toccarla porta all\'elenco di Altro', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t, userId: 'u-1');
      await app.go('/orders');
      var bar = t.widget<NavigationBar>(find.byType(NavigationBar));
      expect(bar.selectedIndex, 2);
      await t.tap(tab('Altro'));
      await t.pumpAndSettle();
      expect(app.location, '/altro');
      await app.go('/profile');
      bar = t.widget<NavigationBar>(find.byType(NavigationBar));
      expect(bar.selectedIndex, 2);
    });

    testWidgets('dal menu la scheda evidenziata è Home', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t);
      await app.go('/menu');
      expect(t.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 0);
    });
  });

  group('tasto Indietro di Android', () {
    testWidgets('dal menu torna alla Home (non chiude l\'app)', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t);
      await t.tap(find.byKey(const Key('home-tile-menu')));
      await t.pumpAndSettle();
      expect(app.location, '/menu');
      expect(await t.binding.handlePopRoute(), isTrue);
      await t.pumpAndSettle();
      expect(app.location, '/');
    });

    testWidgets('da Sedi e da Altro torna alla Home', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t);
      for (final label in ['Sedi', 'Altro']) {
        await t.tap(tab(label));
        await t.pumpAndSettle();
        expect(await t.binding.handlePopRoute(), isTrue, reason: label);
        await t.pumpAndSettle();
        expect(app.location, '/', reason: label);
      }
    });

    testWidgets('in una pagina interna (dettaglio ordine) chiude prima quella', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t, userId: 'u-1');
      await app.go('/orders');
      await app.go('/orders/0b6f5c1e-3a2d-4c5b-9e8f-1a2b3c4d5e6f');
      expect(await t.binding.handlePopRoute(), isTrue);
      await t.pumpAndSettle();
      expect(app.location, '/orders');
    });
  });

  group('carrello fluttuante', () {
    testWidgets('mostra il numero di articoli, apre il carrello; solo sulla Home', (t) async {
      tall(t);
      final app = await pumpCustomerApp(t);
      expect(find.byTooltip('Carrello vuoto'), findsOneWidget);
      expect(find.byType(Badge), findsOneWidget);
      expect(t.widget<Badge>(find.byType(Badge)).isLabelVisible, isFalse);
      app.container.read(cartProvider.notifier).add(_coke);
      await t.pumpAndSettle();
      expect(find.byTooltip('Carrello, 2 articoli'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('cart-fab')), matching: find.text('2')), findsOneWidget);
      await t.tap(tab('Sedi'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('cart-fab')), findsNothing);
      await t.tap(tab('Home'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('cart-fab')));
      await t.pumpAndSettle();
      expect(app.location, '/cart');
    });
  });
}
