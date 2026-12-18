/// Validazione dei moduli di accesso e registrazione (messaggi italiani; null = valido).
library;

final _email = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
final _phone = RegExp(r'^\+?[0-9 ]{6,20}$');

/// Rimuove spazi (anche Unicode e di larghezza zero) all'inizio e alla fine.
String cleanText(String value) =>
    value.replaceAll(RegExp(r'^[\s\u200B\u200C\u200D\uFEFF]+|[\s\u200B\u200C\u200D\uFEFF]+$'), '');

String? validateEmail(String? value) {
  final v = cleanText(value ?? '');
  if (v.isEmpty) return "Inserisci l'email";
  if (v.length > 254 || !_email.hasMatch(v)) return 'Email non valida';
  return null;
}

String? validatePassword(String? value) {
  final v = value ?? '';
  if (v.isEmpty) return 'Inserisci la password';
  if (v.length < 8) return 'La password deve avere almeno 8 caratteri';
  return null;
}

/// Solo presenza (accesso): la regola degli 8 caratteri vale per le password nuove.
String? validatePasswordPresent(String? value) =>
    (value == null || value.isEmpty) ? 'Inserisci la password' : null;

String? validateFullName(String? value) {
  final v = cleanText(value ?? '');
  if (v.isEmpty) return 'Inserisci nome e cognome';
  if (v.runes.length > 100) return 'Massimo 100 caratteri';
  return null;
}

/// Come `place_order`: al massimo 30 caratteri; qui `^\+?[0-9 ]{6,20}$` con almeno 6 cifre.
String? validatePhone(String? value) {
  final v = cleanText(value ?? '');
  if (v.isEmpty) return 'Inserisci il numero di telefono';
  final digits = v.replaceAll(RegExp(r'[^0-9]'), '').length;
  if (v.length > 30 || !_phone.hasMatch(v) || digits < 6) {
    return 'Numero non valido: solo cifre, spazi e il + iniziale';
  }
  return null;
}

String? validateCode(String? value) {
  final v = (value ?? '').trim();
  if (!RegExp(r'^[0-9]{6}$').hasMatch(v)) return 'Il codice ha 6 cifre';
  return null;
}
