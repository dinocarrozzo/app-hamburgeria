import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Colori pieni di una tessera della home (palette del logo). Ogni coppia sfondo/scritta
/// ha un contrasto WCAG AA (≥ 4,5:1), verificato da test.
class HomeTileStyle {
  const HomeTileStyle(this.background, this.foreground);

  final Color background;
  final Color foreground;

  static const special = HomeTileStyle(BrandColors.yellow, BrandColors.black);
  static const menu = HomeTileStyle(BrandColors.orange, BrandColors.black);
  static const dolci = HomeTileStyle(BrandColors.gray, BrandColors.yellow);
  static const fidelity = HomeTileStyle(BrandColors.yellow, BrandColors.black);
  static const all = [special, menu, dolci, fidelity];
}

/// Tessera grande della home: icona, scritta bold in maiuscolo, colore pieno, angoli
/// arrotondati; tutta l'area si tocca. [label] si riduce da sola se il testo di sistema è molto grande.
class HomeTile extends StatelessWidget {
  const HomeTile({
    super.key,
    required this.label,
    required this.icon,
    required this.style,
    required this.onTap,
    this.subtitle,
    this.semanticLabel,
  });

  final String label;
  final IconData icon;
  final HomeTileStyle style;
  final VoidCallback onTap;
  final String? subtitle;

  /// Frase per i lettori di schermo (se diversa dalla scritta).
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = style.foreground;
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: semanticLabel ?? (subtitle == null ? label : '$label. $subtitle'),
      onTap: onTap,
      child: Material(
        color: style.background,
        borderRadius: BorderRadius.circular(28),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 156),
            child: Stack(
              children: [
                // Icona gigante sullo sfondo: solo decorazione.
                Positioned(
                  right: -18,
                  bottom: -18,
                  child: ExcludeSemantics(child: Icon(icon, size: 120, color: fg.withValues(alpha: 0.12))),
                ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ExcludeSemantics(child: Icon(icon, size: 56, color: fg)),
                        const SizedBox(height: 8),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            label,
                            maxLines: 2,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.headlineMedium?.copyWith(
                              color: fg,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1,
                              height: 1.05,
                            ),
                          ),
                        ),
                        if (subtitle != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            subtitle!,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(color: fg, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
