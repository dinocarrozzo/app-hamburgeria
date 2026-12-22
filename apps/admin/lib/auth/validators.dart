/// Validazione dei moduli di recupero e cambio password (messaggi italiani; null = valido).
library;

final _email = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

/// Rimuove spazi (anche Unicode e di larghezza zero) all'inizio e alla fine.
String cleanText(String value) =>
    value.replaceAll(RegExp(r'^[\s\u200B\u200C\u200D\uFEFF]+|[\s\u200B\u200C\u200D\uFEFF]+$'), '');

String? validateEmail(String? value) {
  final v = cleanText(value ?? '');
  if (v.isEmpty) return "Inserisci l'email";
  if (v.length > 254 || !_email.hasMatch(v)) return 'Email non valida';
  return null;
}

String? validateNewPassword(String? value) {
  final v = value ?? '';
  if (v.isEmpty) return 'Inserisci la password';
  if (v.length < 8) return 'La password deve avere almeno 8 caratteri';
  return null;
}

String? validateCode(String? value) {
  final v = (value ?? '').trim();
  if (!RegExp(r'^[0-9]{6}$').hasMatch(v)) return 'Il codice ha 6 cifre';
  return null;
}
