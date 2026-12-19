/// Collegamenti verso le app del telefono (piano D2): nessuna mappa dentro l'app.
library;

bool _validCoord(double? lat, double? lng) {
  if (lat == null || lng == null) return false;
  if (!lat.isFinite || !lng.isFinite) return false;
  if (lat < -90 || lat > 90 || lng < -180 || lng > 180) return false;
  if (lat == 0 && lng == 0) return false; // (0,0) = «posizione non nota»
  return true;
}

/// Collegamento di Google Maps per la guida verso la destinazione. Host e schema fissi; la
/// destinazione sono le coordinate se valide (e diverse da (0,0)), altrimenti l'indirizzo.
/// Il testo dell'indirizzo passa da `Uri` (mai concatenato): `& # ? % + spazio a-capo` vengono
/// codificati. Né coordinate né indirizzo -> null (nessun collegamento).
Uri? mapsDirectionsUri({double? lat, double? lng, String? address}) {
  final String destination;
  if (_validCoord(lat, lng)) {
    destination = '$lat,$lng';
  } else {
    final a = address?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
    if (a.isEmpty) return null;
    destination = a;
  }
  return Uri.https('www.google.com', '/maps/dir/', {'api': '1', 'destination': destination, 'travelmode': 'driving'});
}

/// Numeri di telefono per il collegamento `tel:`.
abstract final class PhoneLink {
  /// Tiene le cifre e un `+` iniziale. Se resta qualcosa di diverso da spazi, trattini,
  /// punti e parentesi (lettere, `;`, `,`, `#`, `*`, ...) o meno di 5 cifre -> null: nessun
  /// numero scritto nel collegamento.
  static String? sanitize(String? raw) {
    if (raw == null) return null;
    final t = raw.trim();
    if (t.isEmpty) return null;
    if (RegExp(r'[^0-9+\s().\-]').hasMatch(t)) return null;
    final plus = t.startsWith('+');
    final digits = t.replaceAll(RegExp(r'[^0-9]'), '');
    if (t.replaceFirst('+', '').contains('+')) return null; // `+` solo all'inizio
    if (digits.length < 5 || digits.length > 18) return null;
    return plus ? '+$digits' : digits;
  }

  /// `tel:` pronto, o null se il numero non è valido.
  static Uri? uri(String? raw) {
    final n = sanitize(raw);
    return n == null ? null : Uri(scheme: 'tel', path: n);
  }
}
