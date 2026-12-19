// Adattato da apps/customer/lib/theme.dart (piano Fase 3, D14): carbone e arancio come l'app
// clienti, pulsanti alti almeno 56 dp (mani occupate, guida), tema chiaro e scuro (di notte).
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Palette provvisoria «da burger» (da confermare con il logo): carbone e arancio caldo.
abstract final class BrandColors {
  static const orange = Color(0xFFE8711A);
  static const mustard = Color(0xFFFFB300);
  static const charcoal = Color(0xFF1E1B18);

  /// Arancio scuro per i pulsanti sul chiaro (testo bianco con contrasto AA).
  static const orangeDeep = Color(0xFFA34700);
}

ThemeData buildAppTheme({Brightness brightness = Brightness.light}) {
  final dark = brightness == Brightness.dark;
  final base = ColorScheme.fromSeed(seedColor: BrandColors.orange, brightness: brightness);
  final scheme = dark
      ? base.copyWith(
          primary: BrandColors.mustard,
          onPrimary: BrandColors.charcoal,
          surface: const Color(0xFF16130F),
          onSurface: const Color(0xFFF3EEE9),
        )
      : base.copyWith(
          primary: BrandColors.orangeDeep,
          onPrimary: Colors.white,
          secondary: BrandColors.charcoal,
          onSecondary: Colors.white,
        );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? scheme.surface : BrandColors.charcoal,
      foregroundColor: dark ? scheme.onSurface : Colors.white,
      centerTitle: false,
    ),
    inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
    // Pulsanti primari alti almeno 56 dp (D14).
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(64, minButtonHeight)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(64, minButtonHeight)),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
  );
}

/// Altezza minima dei pulsanti (D14).
const minButtonHeight = 56.0;

/// Rapporto di contrasto WCAG fra due colori opachi (1..21).
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}
