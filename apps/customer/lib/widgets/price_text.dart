import 'package:material_ui/material_ui.dart';

import '../core/money.dart';

/// Prezzo con l'etichetta per i lettori di schermo («8 euro e 50»).
class PriceText extends StatelessWidget {
  const PriceText(this.cents, {super.key, this.style, this.prefix = ''});

  final int cents;
  final TextStyle? style;

  /// Testo prima del prezzo, letto anche a voce (es. «Totale indicativo »).
  final String prefix;

  @override
  Widget build(BuildContext context) => Text(
        '$prefix${formatEuro(cents)}',
        style: style,
        semanticsLabel: '$prefix${euroSpeech(cents)}',
      );
}
