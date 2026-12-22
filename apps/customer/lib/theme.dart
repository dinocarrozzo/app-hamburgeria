import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Palette del brand Mister D Smash Burgers (dal logo): sfondi nero e grigio scuro,
/// scritte giallo, arancio e bianco. Cambiare qui i colori basta a ritingere l'app:
/// nei widget si usa `Theme.of(context).colorScheme` o `AppColors`, mai colori fissi.
abstract final class BrandColors {
  /// Giallo del logo ufficiale (campionato) (primario: accenti, pulsanti principali).
  static const yellow = Color(0xFFF8C000);

  /// Arancio (secondario / CTA).
  static const orange = Color(0xFFF87000);

  /// Nero dello sfondo (come il logo).
  static const black = Color(0xFF111111);

  /// Grigio scuro delle superfici (card, barre).
  static const grayDark = Color(0xFF1E1E1E);

  /// Grigio scuro più chiaro (contenitori, campi, elementi sollevati).
  static const gray = Color(0xFF2A2A2A);

  /// Bianco del testo principale.
  static const white = Color(0xFFFFFFFF);

  /// Bianco attenuato per il testo secondario.
  static const whiteDim = Color(0xFFC9C9C9);

  /// Rosso chiaro leggibile su sfondo scuro (errori).
  static const error = Color(0xFFFF8A80);
  static const errorContainer = Color(0xFF5C1A14);
  static const onErrorContainer = Color(0xFFFFDAD6);

  /// Compatibilità con il codice precedente.
  static const mustard = yellow;
  static const charcoal = black;
}

/// Colori semantici extra non presenti in `ColorScheme`.
abstract final class AppColors {
  /// Verde leggibile su sfondo scuro (esiti positivi).
  static const success = Color(0xFF7BD88F);
}

/// Tema unico, scuro (il brand è scuro): non segue la modalità chiara del telefono.
ThemeData buildAppTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: BrandColors.yellow,
    onPrimary: BrandColors.black,
    primaryContainer: Color(0xFF4A3410),
    onPrimaryContainer: Color(0xFFFFE2B0),
    secondary: BrandColors.orange,
    onSecondary: BrandColors.black,
    secondaryContainer: Color(0xFF5A2B0C),
    onSecondaryContainer: Color(0xFFFFDCC6),
    tertiary: BrandColors.white,
    onTertiary: BrandColors.black,
    error: BrandColors.error,
    onError: BrandColors.black,
    errorContainer: BrandColors.errorContainer,
    onErrorContainer: BrandColors.onErrorContainer,
    surface: BrandColors.black,
    onSurface: BrandColors.white,
    onSurfaceVariant: BrandColors.whiteDim,
    surfaceContainerLowest: BrandColors.black,
    surfaceContainerLow: BrandColors.grayDark,
    surfaceContainer: BrandColors.grayDark,
    surfaceContainerHigh: BrandColors.gray,
    surfaceContainerHighest: Color(0xFF353535),
    outline: Color(0xFF8E8E8E),
    outlineVariant: Color(0xFF3D3D3D),
    inverseSurface: BrandColors.white,
    onInverseSurface: BrandColors.black,
    inversePrimary: Color(0xFF8A5600),
    shadow: Colors.black,
    scrim: Colors.black,
    surfaceTint: BrandColors.yellow,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: BrandColors.black,
    canvasColor: BrandColors.black,
    appBarTheme: const AppBarTheme(
      backgroundColor: BrandColors.black,
      foregroundColor: BrandColors.white,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
    ),
    cardTheme: const CardThemeData(
      color: BrandColors.grayDark,
      surfaceTintColor: Colors.transparent,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: BrandColors.gray,
      surfaceTintColor: Colors.transparent,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: BrandColors.grayDark,
      surfaceTintColor: Colors.transparent,
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: BrandColors.grayDark,
      surfaceTintColor: Colors.transparent,
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: BrandColors.white,
      contentTextStyle: TextStyle(color: BrandColors.black),
    ),
    dividerTheme: const DividerThemeData(color: Color(0xFF3D3D3D)),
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
