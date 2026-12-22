import 'package:material_ui/material_ui.dart';

/// Nome dell'app nel launcher e nei titoli (confermato dal logo ufficiale, decisioni §41). Da qui si cambia in un punto solo.
const appName = 'Mister D BigBurgers';

/// Logo ufficiale «Mister D BigBurgers»: PNG trasparente, disegno circolare con bordo scuro.
const logoAsset = 'assets/brand/logo-misterd.png';

/// Solo l'hamburger del logo, per la barra compatta.
const logoBurgerAsset = 'assets/brand/logo-burger.png';

/// Logo «Smash Burgers» della sede di Lecce (decisions §43): PNG con fondo nero a angoli arrotondati.
const logoSmashAsset = 'assets/brand/logo-smash.png';
const logoSmashAspectRatio = 1338 / 567;

/// Proporzioni del logo (1077x1122) e dell'hamburger ritagliato.
const logoAspectRatio = 1077 / 1122;
const logoBurgerAspectRatio = 485 / 365;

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

/// Titolo compatto per le barre (altezza limitata): hamburger del logo + nome in testo,
/// perché il logo intero in 56 dp sarebbe illeggibile.
class BrandBarTitle extends StatelessWidget {
  const BrandBarTitle({super.key, this.height = 36});

  final double height;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: appName,
      header: true,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: height,
            child: AspectRatio(
              aspectRatio: logoBurgerAspectRatio,
              child: Image.asset(logoBurgerAsset, fit: BoxFit.contain, filterQuality: FilterQuality.medium),
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              'MISTER D BIGBURGERS',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.5,
                    color: Theme.of(context).colorScheme.primary,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}
