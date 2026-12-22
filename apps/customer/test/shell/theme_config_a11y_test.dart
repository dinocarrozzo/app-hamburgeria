import 'package:customer/app.dart';
import 'package:customer/brand.dart';
import 'package:customer/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';

void main() {
  group('tema scuro: contrasto AA (4,5:1) delle coppie usate', () {
    test('coppie del ColorScheme e dei componenti', () {
      final theme = buildAppTheme();
      final s = theme.colorScheme;
      expect(s.brightness, Brightness.dark);
      final pairs = {
        'primary': (s.primary, s.onPrimary),
        'secondary (CTA)': (s.secondary, s.onSecondary),
        'surface': (s.surface, s.onSurface),
        'surface testo secondario': (s.surface, s.onSurfaceVariant),
        'card': (s.surfaceContainerLow, s.onSurface),
        'card testo secondario': (s.surfaceContainerLow, s.onSurfaceVariant),
        'contenitore alto': (s.surfaceContainerHigh, s.onSurface),
        'primaryContainer': (s.primaryContainer, s.onPrimaryContainer),
        'secondaryContainer': (s.secondaryContainer, s.onSecondaryContainer),
        'errorContainer': (s.errorContainer, s.onErrorContainer),
        'errore su sfondo': (s.surface, s.error),
        'errore su card': (s.surfaceContainerLow, s.error),
        'error (pulsante)': (s.error, s.onError),
        'appBar': (theme.appBarTheme.backgroundColor!, theme.appBarTheme.foregroundColor!),
        'giallo su nero': (s.surface, s.primary),
        'giallo su card': (s.surfaceContainerLow, s.primary),
        'arancio su nero': (s.surface, s.secondary),
        'arancio su card': (s.surfaceContainerLow, s.secondary),
        'successo su nero': (s.surface, AppColors.success),
        'snackbar': (theme.snackBarTheme.backgroundColor!, theme.snackBarTheme.contentTextStyle!.color!),
      };
      pairs.forEach((name, p) {
        expect(contrastRatio(p.$1, p.$2), greaterThanOrEqualTo(4.5), reason: name);
      });
    });

    test('palette del logo: sfondo nero con giallo e bianco', () {
      expect(contrastRatio(BrandColors.black, BrandColors.yellow), greaterThanOrEqualTo(4.5));
      expect(contrastRatio(BrandColors.black, BrandColors.white), greaterThanOrEqualTo(4.5));
    });
  });

  testWidgets('il logo è un\'immagine con etichetta accessibile, non deformata', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: const Scaffold(body: Center(child: BrandWordmark(height: 100))),
    ));
    expect(appName, 'Mister D BigBurgers');
    expect(find.bySemanticsLabel(appName), findsOneWidget);
    final img = t.widget<Image>(find.byType(Image));
    expect(img.fit, BoxFit.contain);
    final size = t.getSize(find.byType(AspectRatio));
    expect(size.width / size.height, closeTo(logoAspectRatio, 0.01));
  });

  testWidgets('barra compatta: hamburger e nome, un solo elemento accessibile', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: const Scaffold(body: Center(child: BrandBarTitle())),
    ));
    expect(find.bySemanticsLabel(appName), findsOneWidget);
    final size = t.getSize(find.byType(AspectRatio));
    expect(size.width / size.height, closeTo(logoBurgerAspectRatio, 0.01));
    expect(t.takeException(), isNull);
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
    for (final path in ['/', '/sede', '/sedi', '/altro', '/login', '/signup', '/profile']) {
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
