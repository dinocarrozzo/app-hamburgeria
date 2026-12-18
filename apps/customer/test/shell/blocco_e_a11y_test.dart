import 'package:customer/push/push_token_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import '../support/harness.dart';
import '../support/orders_fakes.dart';
import '../support/tracking_fakes.dart';

/// Accessibilità delle schermate del Blocco E (piano §1): tracciamento (con e senza mappa),
/// pagina delle notifiche, scelta delle promozioni, profilo, modifica ed eliminazione;
/// aree toccabili, etichette, contrasto, testo al 200% senza errori.
void main() {
  Future<TestApp> open(WidgetTester t, String path, {double textScale = 1, String tileUrl = ''}) async {
    final orders = FakeOrdersRepository()..rows = [orderRow(status: 'in_consegna')];
    final tracking = FakeTrackingRepository()..row = trackingRow(rider: riderRow());
    final tokens = FakePushTokenSource()..status = PushPermission.denied;
    final app = await pumpCustomerApp(t,
        userId: 'u-1', orders: orders, tracking: tracking, tileUrl: tileUrl, tokens: tokens, textScale: textScale);
    if (path == 'consent') {
      await app.go('/profile');
      await t.ensureVisible(find.byKey(const Key('consent-open')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('consent-open')));
      await t.pumpAndSettle();
    } else {
      await app.go(path);
    }
    return app;
  }

  final cases = <(String, String)>[
    ('/orders/$order1Id', ''),
    ('/orders/$order1Id', validTileUrl),
    ('/notifications', ''),
    ('/profile', ''),
    ('/profile/edit', ''),
    ('/profile/delete', ''),
    ('/privacy/marketing', ''),
    ('consent', ''),
  ];
  for (final (path, tiles) in cases) {
    final name = '$path${tiles.isEmpty ? '' : ' (mappa)'}';
    testWidgets('$name: aree toccabili, etichette e contrasto', (t) async {
      final handle = t.ensureSemantics();
      await open(t, path, tileUrl: tiles);
      await expectLater(t, meetsGuideline(androidTapTargetGuideline));
      await expectLater(t, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(t, meetsGuideline(textContrastGuideline));
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });

    testWidgets('$name: testo al 200% senza tagli', (t) async {
      await open(t, path, textScale: 2, tileUrl: tiles);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('tracciamento: lo stato del rider è annunciato (live region)', (t) async {
    final handle = t.ensureSemantics();
    await open(t, '/orders/$order1Id');
    final node = t.getSemantics(find.byKey(const Key('tracking-title')));
    expect(node.flagsCollection.isLiveRegion, isTrue);
    handle.dispose();
  });
}
