import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Informativa sulle promozioni inclusa nell'app (`assets/legal/informativa_marketing.md`,
/// testo DA CONFERMARE). La prima riga è `versione: <id>`: è la versione che l'app manda a
/// `set_marketing_consent`, cioè quella del testo che il cliente ha davvero visto (piano D8).
class MarketingPolicy {
  const MarketingPolicy({required this.version, required this.text});

  final String version;
  final String text;
}

const marketingPolicyAsset = 'assets/legal/informativa_marketing.md';

final _versionLine = RegExp(r'^versione:\s*([A-Za-z0-9._-]{1,100})\s*$');

/// Legge la versione dalla prima riga; senza una versione ben formata lancia (meglio non
/// offrire il consenso che registrarlo con una versione inventata).
MarketingPolicy parseMarketingPolicy(String raw) {
  final lines = raw.replaceAll('\r\n', '\n').split('\n');
  final match = lines.isEmpty ? null : _versionLine.firstMatch(lines.first.trim());
  if (match == null) throw const FormatException('versione dell\'informativa mancante');
  return MarketingPolicy(version: match.group(1)!, text: lines.skip(1).join('\n').trim());
}

/// Testo grezzo dell'informativa (sovrascrivibile nei test).
final marketingPolicyTextProvider = FutureProvider<String>(
  // senza la cache del bundle: il testo è piccolo e si legge di rado
  (ref) => rootBundle.loadString(marketingPolicyAsset, cache: false),
);

final marketingPolicyProvider = FutureProvider<MarketingPolicy>(
  (ref) async => parseMarketingPolicy(await ref.watch(marketingPolicyTextProvider.future)),
  retry: (_, _) => null,
);

/// La scelta sulle promozioni è già stata proposta su questo telefono (con le notifiche, alla
/// prima richiesta): non si chiede più all'avvio, resta nella riga in fondo al profilo.
const marketingAskedKey = 'marketing_asked_v1';

/// Consenso scelto ma non ancora registrato sul server: `1` = scelto da ospite (vale per il
/// primo accesso), altrimenti l'id dell'utente che lo ha scelto. Si toglie a registrazione
/// fatta (`set_marketing_consent`).
const marketingWantedKey = 'marketing_wanted_v1';
