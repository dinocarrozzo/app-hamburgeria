/// Importi in centesimi interi (mai `double` per i soldi).
library;

/// Centesimi da un `numeric` di Postgres (numero o stringa).
int parseCents(Object? value) {
  final num n = switch (value) {
    num v => v,
    String v => num.tryParse(v.trim()) ?? (throw FormatException('Importo non valido: $v')),
    _ => throw FormatException('Importo non valido: $value'),
  };
  return (n * 100).round();
}

/// Centesimi o null.
int? parseOptionalCents(Object? value) => value == null ? null : parseCents(value);

String _two(int n) => n.toString().padLeft(2, '0');

/// `8,50 €` (virgola decimale, nessun separatore delle migliaia); gli importi tondi senza
/// decimali: `10 €`.
String formatEuro(int cents) {
  final sign = cents < 0 ? '-' : '';
  final abs = cents.abs();
  final euros = abs ~/ 100;
  final rest = abs % 100;
  return rest == 0 ? '$sign$euros €' : '$sign$euros,${_two(rest)} €';
}

/// `+1,50 €` per le aggiunte.
String formatExtra(int cents) => '+${formatEuro(cents)}';

/// Importo da leggere ad alta voce (lettori di schermo): «8 euro e 50», «10 euro»,
/// «50 centesimi», «1 euro».
String euroSpeech(int cents) {
  final sign = cents < 0 ? 'meno ' : '';
  final abs = cents.abs();
  final euros = abs ~/ 100;
  final rest = abs % 100;
  if (euros == 0) return rest == 1 ? '${sign}1 centesimo' : '$sign$rest centesimi';
  final e = euros == 1 ? '1 euro' : '$euros euro';
  return rest == 0 ? '$sign$e' : '$sign$e e $rest';
}
