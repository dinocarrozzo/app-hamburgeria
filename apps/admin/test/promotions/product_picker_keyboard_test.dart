import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/promotions/campaigns_repository.dart';
import 'package:admin/promotions/product_picker.dart';

void main() {
  testWidgets('con la tastiera aperta l\'elenco dei prodotti resta sopra la tastiera', (tester) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 450); // tastiera
    addTearDown(tester.view.reset);
    final products = [
      for (var i = 0; i < 30; i++) ProductOption(id: 'p$i', name: 'Panino $i', category: 'Special'),
    ];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.only(top: 380),
          child: ProductPicker(products: products, selectedId: null, onChanged: (_) {}),
        ),
      ),
    ));
    await tester.tap(find.byKey(const ValueKey('link-target')));
    await tester.enterText(find.byKey(const ValueKey('link-target')), 'panino');
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1)); // attese per portare il campo in alto
    final first = find.textContaining('Panino 0 ');
    expect(first, findsOneWidget);
    final bottom = tester.getBottomLeft(first).dy;
    expect(bottom, lessThan(1000 - 450), reason: 'l\'elenco non deve finire sotto la tastiera');
    final field = tester.getTopLeft(find.byKey(const ValueKey('link-target'))).dy;
    expect(tester.getTopLeft(first).dy, lessThan(field), reason: 'con poco spazio l\'elenco si apre verso l\'alto');
  });
}
