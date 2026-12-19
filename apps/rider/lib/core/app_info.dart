import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_config.dart';

/// Versione dell'app mostrata nel profilo. Va tenuta uguale a `version:` di `pubspec.yaml`
/// (un test lo controlla).
const appVersionName = '1.0.0';

/// Indirizzo a cui scrivere per i dati personali (`--dart-define=PRIVACY_CONTACT_EMAIL`), vuoto se
/// non configurato. Sovrascrivibile nei test.
final privacyContactEmailProvider = Provider<String>(
  (ref) => AppConfig.fromEnvironment.privacyContactEmail.trim(),
);

/// Collegamento `mailto:` per la richiesta sui propri dati, o null se l'indirizzo non è
/// configurato o non è un indirizzo (una sola `@`, senza spazi né a-capo). L'oggetto si codifica
/// con `Uri.encodeComponent` (niente `+` al posto degli spazi: i programmi di posta li mostrano).
Uri? privacyMailto(
  String email, {
  String subject = 'Richiesta sui miei dati (app rider)',
}) {
  final e = email.trim();
  if (!RegExp(r'^[^@\s,;<>]+@[^@\s,;<>]+\.[^@\s,;<>]+$').hasMatch(e)) {
    return null;
  }
  return Uri.parse('mailto:$e?subject=${Uri.encodeComponent(subject)}');
}
