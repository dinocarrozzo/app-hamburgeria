import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../menu/menu_models.dart';
import 'location_brand.dart';

/// Scheda grande di una sede (scelta della sede e scheda «Sedi»): logo, nome in grande e
/// una riga che dice a parole se lì si ordina o si consulta soltanto, per non sbagliare.
/// Tutta la scheda si tocca (area ben oltre i 48 dp).
class LocationChoiceCard extends StatelessWidget {
  const LocationChoiceCard({
    super.key,
    required this.location,
    required this.onTap,
    this.selected = false,
    this.height,
  });

  final Location location;
  final VoidCallback onTap;

  /// Sede già scelta: mostra «SEDE SCELTA».
  final bool selected;

  /// Altezza fissa; null = si adatta (proporzioni 4:3).
  final double? height;

  static String taglineFor(Location l) =>
      l.ordersSupported ? 'Menu e ordini' : 'Solo consultazione del menu';

  @override
  Widget build(BuildContext context) {
    final brand = LocationBrand.of(location);
    final name = location.name.toUpperCase();
    final tagline = taglineFor(location);
    final theme = Theme.of(context);
    final card = Semantics(
      button: true,
      selected: selected,
      excludeSemantics: true,
      label: '${location.name}. $tagline${selected ? '. Sede scelta' : ''}',
      hint: 'Tocca per scegliere questa sede',
      onTap: onTap,
      child: Material(
        color: BrandColors.black,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: BorderSide(color: brand.accent, width: selected ? 5 : 3),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            child: LayoutBuilder(
              builder: (context, box) => Column(
                children: [
                  Expanded(child: Center(child: LocationLogo(brand: brand))),
                  const SizedBox(height: 8),
                  // Nome e riga descrittiva: se il testo di sistema è molto grande si rimpiccioliscono
                  // (sono già scritte grandi) invece di sbordare o togliere spazio al logo.
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: box.maxHeight * 0.55, maxWidth: box.maxWidth),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(width: 40, height: 3, color: brand.accent),
                              const SizedBox(width: 12),
                              Text(
                                name,
                                maxLines: 1,
                                style: theme.textTheme.headlineMedium?.copyWith(
                                  color: brand.accent,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 4,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Container(width: 40, height: 3, color: brand.accent),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            selected ? '$tagline · SEDE SCELTA' : tagline,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(color: BrandColors.whiteDim),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return height != null
        ? SizedBox(height: height, child: card)
        : AspectRatio(aspectRatio: 4 / 3, child: card);
  }
}

/// Le sedi nell'ordine delle schede: prima quella dove si ordina (Lequile), poi le altre.
List<Location> orderedForChoice(List<Location> locations) {
  final list = [...locations];
  list.sort((a, b) {
    if (a.ordersSupported != b.ordersSupported) return a.ordersSupported ? -1 : 1;
    return a.name.compareTo(b.name);
  });
  return list;
}
