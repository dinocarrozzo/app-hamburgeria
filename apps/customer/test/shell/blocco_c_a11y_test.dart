import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';
import '../support/menu_fixtures.dart';

/// Accessibilità delle schermate del Blocco C (piano §1): aree toccabili, etichette,
/// contrasto, testo al 200% senza errori di impaginazione.
void main() {
  final paths = [
    '/',
    '/menu?location=$lequileId',
    '/menu?location=$lecceId',
    '/product/$bigBaconId?location=$lequileId',
    '/product/$paninoId?location=$lequileId',
    '/product/$classicId?location=$lecceId',
    '/news?location=$lequileId',
    '/news/$newsId',
    '/promo/$promoId',
    '/loyalty',
  ];
  for (final signedIn in [false, true]) {
    final who = signedIn ? 'registrato' : 'ospite';
    for (final path in paths) {
      testWidgets('$who $path: aree toccabili, etichette e contrasto', (t) async {
        final handle = t.ensureSemantics();
        final app = await pumpCustomerApp(t, userId: signedIn ? 'u-1' : null);
        await app.go(path);
        await expectLater(t, meetsGuideline(androidTapTargetGuideline));
        await expectLater(t, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(t, meetsGuideline(textContrastGuideline));
        await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
        handle.dispose();
      });

      testWidgets('$who $path: testo al 200% senza tagli', (t) async {
        final app = await pumpCustomerApp(t, userId: signedIn ? 'u-1' : null, textScale: 2);
        await app.go(path);
        expect(t.takeException(), isNull);
      });
    }
  }
}
