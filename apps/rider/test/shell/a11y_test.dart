import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rider/app.dart';
import 'package:rider/theme.dart';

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
          'errorContainer (avviso notifiche spente)': (s.errorContainer, s.onErrorContainer),
          'error su surface': (s.surface, s.error),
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

    test('pulsanti alti almeno 56 dp (D14)', () {
      final t = buildAppTheme();
      expect(t.filledButtonTheme.style!.minimumSize!.resolve({})!.height, greaterThanOrEqualTo(56));
      expect(t.outlinedButtonTheme.style!.minimumSize!.resolve({})!.height, greaterThanOrEqualTo(56));
    });
  });

  testWidgets('widget di sistema in italiano (app e pagina di configurazione)', (t) async {
    await pumpRiderApp(t);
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
  });

  group('accessibilità', () {
    // (percorso, utente: null = non entrato, r-1 = rider, c-1 = altro ruolo)
    final cases = <(String, String?)>[
      ('/login', null),
      ('/reset', null),
      ('/shift', 'r-1'),
      ('/deliveries', 'r-1'),
      ('/profile', 'r-1'),
      ('/not-rider', 'c-1'),
    ];
    for (final (path, user) in cases) {
      testWidgets('$path: aree toccabili, contrasto, etichette', (t) async {
        final handle = t.ensureSemantics();
        final app = await pumpRiderApp(t, userId: user);
        if (user == null || user == 'r-1') await app.go(path);
        await expectLater(t, meetsGuideline(androidTapTargetGuideline));
        await expectLater(t, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(t, meetsGuideline(textContrastGuideline));
        await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
        handle.dispose();
      });

      testWidgets('$path: testo al 200% senza tagli', (t) async {
        final app = await pumpRiderApp(t, userId: user, textScale: 2);
        if (user == null || user == 'r-1') await app.go(path);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets("avviso «notifiche non attive» leggibile al 200%", (t) async {
      final app = await pumpRiderApp(t, userId: 'r-1', textScale: 2);
      await app.go('/shift');
      expect(t.takeException(), isNull);
    });
  });
}
