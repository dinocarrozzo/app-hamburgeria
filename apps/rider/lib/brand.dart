import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Nome dell'app (launcher, titoli). Provvisorio, da confermare (piano, domanda aperta 1).
const appName = 'Mister D Rider';

/// Logo SEGNAPOSTO testuale: il logo definitivo non c'è ancora.
class BrandWordmark extends StatelessWidget {
  const BrandWordmark({super.key, this.size = 28, this.onDark = false});

  final double size;

  /// true se sta su uno sfondo scuro (splash).
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final main = onDark ? Colors.white : Theme.of(context).colorScheme.onSurface;
    final accent = onDark ? BrandColors.mustard : Theme.of(context).colorScheme.primary;
    return Semantics(
      label: appName,
      header: true,
      excludeSemantics: true,
      child: Text.rich(
        TextSpan(children: [
          TextSpan(
            text: 'MISTER D ',
            style: TextStyle(color: main, fontWeight: FontWeight.w900, letterSpacing: 1),
          ),
          TextSpan(
            text: 'Rider',
            style: TextStyle(color: accent, fontWeight: FontWeight.w700),
          ),
        ]),
        style: TextStyle(fontSize: size),
        textAlign: TextAlign.center,
      ),
    );
  }
}
