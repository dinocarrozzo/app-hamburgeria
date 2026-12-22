import 'package:material_ui/material_ui.dart';

import '../brand.dart';
import '../theme.dart';
import '../menu/menu_models.dart';

/// Marchio di una sede: Lequile usa «Mister D BigBurgers», Lecce «Smash Burgers»
/// (decisions §43). Si riconosce dal nome della sede; una sede sconosciuta usa il logo
/// principale, così la schermata non resta mai senza immagine.
class LocationBrand {
  const LocationBrand({
    required this.asset,
    required this.aspectRatio,
    required this.accent,
    required this.onAccent,
    required this.logoLabel,
  });

  final String asset;

  /// Larghezza / altezza del file del logo.
  final double aspectRatio;

  /// Colore pieno della sede (cornice e fascia del nome).
  final Color accent;
  final Color onAccent;
  final String logoLabel;

  static const lequile = LocationBrand(
    asset: logoAsset,
    aspectRatio: logoAspectRatio,
    accent: BrandColors.yellow,
    onAccent: BrandColors.black,
    logoLabel: 'Logo Mister D BigBurgers',
  );

  static const lecce = LocationBrand(
    asset: logoSmashAsset,
    aspectRatio: logoSmashAspectRatio,
    accent: BrandColors.orange,
    onAccent: BrandColors.black,
    logoLabel: 'Logo Smash Burgers',
  );

  static LocationBrand of(Location l) {
    final n = l.name.toLowerCase();
    return n.contains('lecce') && !n.contains('lequile') ? lecce : lequile;
  }
}

/// Il logo di una sede, senza deformazioni (`BoxFit.contain`); decorativo per i lettori di
/// schermo (il nome della sede è già scritto accanto).
class LocationLogo extends StatelessWidget {
  const LocationLogo({super.key, required this.brand, this.height});

  final LocationBrand brand;
  final double? height;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Image.asset(
          brand.asset,
          height: height,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
        ),
      );
}
