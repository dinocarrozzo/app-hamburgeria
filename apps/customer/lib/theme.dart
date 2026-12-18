import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Palette provvisoria «da burger» (da confermare con il logo): carbone e arancio caldo.
/// Cambiare qui i colori basta a ritingere l'app.
abstract final class BrandColors {
  /// Arancio caldo (seme della palette).
  static const orange = Color(0xFFE8711A);

  /// Giallo caldo per gli accenti.
  static const mustard = Color(0xFFFFB300);

  /// Carbone: barre e superfici scure.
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
    // Tipografia Material 3 predefinita (Roboto / San Francisco): leggibile e scalabile con
    // le impostazioni di sistema; nessun font scaricato.
    inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(64, 48)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48)),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
  );
}

/// Rapporto di contrasto WCAG fra due colori opachi (1..21).
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}
