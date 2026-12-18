import 'package:customer/cart/cart_controller.dart';
import 'package:customer/cart/cart_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';
import '../support/menu_fixtures.dart';
import '../support/orders_fakes.dart';

/// Accessibilità delle schermate del Blocco D (piano §1): carrello, cassa, ordini e
/// dettaglio; aree toccabili, etichette, contrasto, testo al 200% senza errori.
void main() {
  const cart = Cart(locationId: lequileId, locationName: 'Lequile', lines: [
    CartLine(
      productId: bigBaconId,
      name: 'BigBacon Cheese',
      unitPriceCents: 900,
      quantity: 2,
      options: [CartOption(id: 'o-doppio', name: 'Doppio burger', priceCents: 400)],
      removedIngredients: [CartIngredient(id: 'i-cipolla', name: 'Cipolla rossa caramellata')],
    ),
  ]);
  final paths = ['/cart', '/checkout', '/orders', '/orders/$order1Id', '/orders/$order1Id?placed=1'];
  for (final path in paths) {
    testWidgets('$path: aree toccabili, etichette e contrasto', (t) async {
      final handle = t.ensureSemantics();
      final app = await pumpCustomerApp(t, userId: 'u-1');
      app.container.read(cartProvider.notifier).replace(cart);
      await app.go(path);
      await expectLater(t, meetsGuideline(androidTapTargetGuideline));
      await expectLater(t, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(t, meetsGuideline(textContrastGuideline));
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });

    testWidgets('$path: testo al 200% senza tagli', (t) async {
      final app = await pumpCustomerApp(t, userId: 'u-1', textScale: 2);
      app.container.read(cartProvider.notifier).replace(cart);
      await app.go(path);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('carrello: quantità e prezzi letti a voce', (t) async {
    final handle = t.ensureSemantics();
    final app = await pumpCustomerApp(t);
    app.container.read(cartProvider.notifier).replace(cart);
    await app.go('/cart');
    expect(find.bySemanticsLabel('Quantità 2'), findsOneWidget);
    expect(find.bySemanticsLabel('26 euro'), findsWidgets);
    expect(find.byTooltip('Uno in più'), findsOneWidget);
    handle.dispose();
  });
}
