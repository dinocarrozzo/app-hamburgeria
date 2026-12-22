import 'package:material_ui/material_ui.dart';

/// Nome dell'app nel launcher e nei titoli. Neutro «Mister D»: il logo dice «Smash Burgers»
/// (decisioni §41, da confermare col titolare). Da qui si cambia in un punto solo.
const appName = 'Mister D';

/// Percorso del logo (nero #111111 con angoli arrotondati trasparenti).
const logoAsset = 'assets/brand/logo-misterd.png';

/// Proporzioni del logo (1338x567).
const logoAspectRatio = 1338 / 567;

/// Logo di Mister D Smash Burgers. `height` è l'altezza; la larghezza segue le proporzioni
/// (`BoxFit.contain`, nessuna deformazione) e si riduce se lo spazio è stretto.
class BrandWordmark extends StatelessWidget {
  const BrandWordmark({super.key, this.height = 40});

  final double height;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: appName,
      header: true,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: height),
        child: AspectRatio(
          aspectRatio: logoAspectRatio,
          child: Image.asset(logoAsset, fit: BoxFit.contain, filterQuality: FilterQuality.medium),
        ),
      ),
    );
  }
}
