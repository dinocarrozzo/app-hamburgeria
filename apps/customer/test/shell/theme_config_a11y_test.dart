import 'package:customer/app.dart';
import 'package:customer/brand.dart';
import 'package:customer/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';

void main() {
  group('tema: contrasto AA (4,5:1) delle coppie usate', () {
    for (final b in Brightness.values) {
      test(b.name, () {
        final theme = buildAppTheme(brightness: b);
        final s = theme.colorScheme;
        final pairs = {
          'primary': (s.primary, s.onPrimary),
          'surface': (s.surface, s.onSurface),
          'primaryContainer': (s.primaryContainer, s.onPrimaryContainer),
          'secondaryContainer': (s.secondaryContainer, s.onSecondaryContainer),
          'errorContainer': (s.errorContainer, s.onErrorContainer),
          'appBar': (theme.appBarTheme.backgroundColor!, theme.appBarTheme.foregroundColor!),
          'primary su surface': (s.surface, s.primary),
        };
        pairs.forEach((name, p) {
          expect(contrastRatio(p.$1, p.$2), greaterThanOrEqualTo(4.5), reason: '$name ${b.name}');
        });
      });
    }

    test('logo segnaposto su carbone leggibile', () {
      expect(contrastRatio(BrandColors.charcoal, BrandColors.mustard), greaterThanOrEqualTo(4.5));
      expect(contrastRatio(BrandColors.charcoal, Colors.white), greaterThanOrEqualTo(4.5));
    });
  });

  testWidgets('widget di sistema in italiano (app e pagina di configurazione)', (t) async {
    await pumpCustomerApp(t);
    final ctx = t.element(find.byType(Scaffold).first);
    expect(Localizations.localeOf(ctx), const Locale('it'));
    expect(MaterialLocalizations.of(ctx).cancelButtonLabel, 'Annulla');
    await t.pumpWidget(const ConfigErrorApp(missing: ['SUPABASE_URL']));
    final ctx2 = t.element(find.byType(Scaffold).first);
    expect(MaterialLocalizations.of(ctx2).cancelButtonLabel, 'Annulla');
  });

  testWidgets('ConfigErrorApp: messaggio semplice e impostazioni mancanti', (t) async {
    await t.pumpWidget(const ConfigErrorApp(missing: ['SUPABASE_URL', 'SUPABASE_ANON_KEY']));
    expect(find.text("L'app non è configurata"), findsOneWidget);
    expect(find.textContaining('SUPABASE_URL e SUPABASE_ANON_KEY'), findsOneWidget);
    expect(find.bySemanticsLabel(appName), findsOneWidget);
  });

  group('accessibilità', () {
    for (final path in ['/', '/login', '/signup', '/profile']) {
      testWidgets('$path: aree toccabili e contrasto', (t) async {
        final handle = t.ensureSemantics();
        final app = await pumpCustomerApp(t);
        await app.go(path);
        await expectLater(t, meetsGuideline(androidTapTargetGuideline));
        await expectLater(t, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(t, meetsGuideline(textContrastGuideline));
        await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
        handle.dispose();
      });

      testWidgets('$path: testo al 200% senza tagli', (t) async {
        final app = await pumpCustomerApp(t, textScale: 2);
        await app.go(path);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('verifica e recupero al 200%', (t) async {
      final app = await pumpCustomerApp(t, textScale: 2);
      await app.go('/verify?sent=1');
      expect(t.takeException(), isNull);
      await app.go('/reset');
      expect(t.takeException(), isNull);
      await t.pump(const Duration(seconds: 61));
    });
  });
}
