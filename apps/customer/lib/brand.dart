import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Nome dell'app (store, launcher, titoli). Da qui si cambia in un punto solo.
const appName = 'Mister D BigBurgers';

/// Logo SEGNAPOSTO testuale: il logo definitivo non c'è ancora. Per sostituirlo basta
/// cambiare il corpo di questo widget (es. con un `Image.asset`), lasciando la `Semantics`.
class BrandWordmark extends StatelessWidget {
  const BrandWordmark({super.key, this.size = 28, this.onDark = false});

  final double size;

  /// true se sta su uno sfondo scuro (barra carbone, splash).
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
            text: 'BigBurgers',
            style: TextStyle(color: accent, fontWeight: FontWeight.w700),
          ),
        ]),
        style: TextStyle(fontSize: size),
        textAlign: TextAlign.center,
      ),
    );
  }
}
