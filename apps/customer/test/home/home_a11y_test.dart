import 'package:customer/home/home_tiles.dart';
import 'package:customer/home/location_brand.dart';
import 'package:customer/menu/menu_providers.dart';
import 'package:customer/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import '../support/menu_fixtures.dart';

/// Telefono piccolo: 360 x 640 dp.
void phone(WidgetTester t) {
  t.view.physicalSize = const Size(360, 640);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  test('tessere e schede: contrasto AA (≥ 4,5:1) fra sfondo e scritta', () {
    for (final s in HomeTileStyle.all) {
      expect(contrastRatio(s.background, s.foreground), greaterThanOrEqualTo(4.5), reason: '${s.background}');
    }
    for (final b in [LocationBrand.lequile, LocationBrand.lecce]) {
      expect(contrastRatio(b.accent, b.onAccent), greaterThanOrEqualTo(4.5));
      expect(contrastRatio(BrandColors.black, b.accent), greaterThanOrEqualTo(4.5), reason: 'nome sede su nero');
    }
    expect(contrastRatio(BrandColors.white, BrandColors.black), greaterThanOrEqualTo(4.5), reason: 'fascia tavolo (nero su bianco)');
    expect(contrastRatio(BrandColors.orange, BrandColors.white), greaterThan(2.5), reason: 'solo icona decorativa');
  });

  final repoWithPhone = FakeMenuRepository(locations: [
    copyLocation(lecce, phone: '0832 111111'),
    copyLocation(lequile, phone: '+39 0832 123456'),
  ]);

  for (final textScale in [1.0, 2.0]) {
    for (final entry in {'Lequile': lequileId, 'Lecce': lecceId}.entries) {
      testWidgets('home ${entry.key} a 360 dp, testo ×$textScale: nessun overflow, tessere toccabili ed etichettate', (t) async {
        phone(t);
        final handle = t.ensureSemantics();
        final app = await pumpCustomerApp(t,
            menu: repoWithPhone, textScale: textScale, store: MemoryKeyValueStoreWith({lastLocationKey: entry.value}));
        expect(t.takeException(), isNull);
        expect(app.location, '/');
        // si scorre fino in fondo: nessun errore di layout in nessun punto
        await t.drag(find.byType(ListView).first, const Offset(0, -1500));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        await expectLater(t, meetsGuideline(androidTapTargetGuideline));
        await expectLater(t, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(t, meetsGuideline(textContrastGuideline));
        handle.dispose();
      });
    }
  }

  testWidgets('home: le tessere hanno etichette per i lettori di schermo e sono pulsanti', (t) async {
    phone(t);
    final handle = t.ensureSemantics();
    await pumpCustomerApp(t, menu: repoWithPhone);
    for (final label in [
      'Special: i panini speciali',
      'Menù completo, con i panini fai da te',
      'Prenota un tavolo a Lequile',
    ]) {
      expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
    }
    await t.drag(find.byType(ListView).first, const Offset(0, -600));
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel('Dolci'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Fidelity card')), findsOneWidget);
    handle.dispose();
  });

  for (final textScale in [1.0, 2.0]) {
    testWidgets('scelta della sede a 360 dp, testo ×$textScale: nessun overflow, schede etichettate e toccabili', (t) async {
      phone(t);
      final handle = t.ensureSemantics();
      final app = await pumpCustomerApp(t, textScale: textScale, store: MemoryKeyValueStoreWith({}));
      expect(app.location, '/sede');
      expect(t.takeException(), isNull);
      expect(find.bySemanticsLabel('Lequile. Menu e ordini'), findsOneWidget);
      expect(find.bySemanticsLabel('Lecce. Solo consultazione del menu'), findsOneWidget);
      await expectLater(t, meetsGuideline(androidTapTargetGuideline));
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(t, meetsGuideline(textContrastGuideline));
      handle.dispose();
    });
  }
}
