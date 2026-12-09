/// Modello delle novità (tabella `news`) e validazione dei campi.
library;

class NewsItem {
  const NewsItem({
    this.id,
    required this.title,
    required this.body,
    this.imageUrl,
    this.locationId,
    this.publishedAt,
  });

  final String? id;
  final String title;
  final String body;
  final String? imageUrl;

  /// `null` = tutte le sedi.
  final String? locationId;
  /// `null` solo in una novità da inserire con "Pubblica subito": la data la mette il database
  /// (default now()). Le novità lette dal server hanno sempre una data.
  final DateTime? publishedAt;

  factory NewsItem.fromJson(Map<String, dynamic> json) => NewsItem(
        id: json['id'] as String?,
        title: json['title'] as String,
        body: json['body'] as String,
        imageUrl: json['image_url'] as String?,
        locationId: json['location_id'] as String?,
        publishedAt: DateTime.parse(json['published_at'] as String),
      );

  /// Riga da scrivere (senza id). `published_at`, se presente, è SEMPRE un istante UTC ("…Z"),
  /// qualunque sia il fuso del dispositivo; se [publishedAt] è null la chiave manca.
  Map<String, dynamic> toRow() => {
        'title': title.trim(),
        'body': body.trim(),
        'image_url': (imageUrl?.trim().isEmpty ?? true) ? null : imageUrl!.trim(),
        'location_id': locationId,
        if (publishedAt != null) 'published_at': publishedAt!.toUtc().toIso8601String(),
      };

  /// Programmata: la pubblicazione è nel futuro rispetto a [now].
  bool isScheduled(DateTime now) => publishedAt?.isAfter(now) ?? false;
}

String? newsTitleError(String input) {
  final n = input.trim().runes.length;
  if (n == 0) return 'Obbligatorio';
  if (n > 200) return 'Massimo 200 caratteri';
  return null;
}

String? newsBodyError(String input) {
  final n = input.trim().runes.length;
  if (n == 0) return 'Obbligatorio';
  if (n > 5000) return 'Massimo 5000 caratteri';
  return null;
}

/// Facoltativo: vuoto va bene; altrimenti deve iniziare con http:// o https:// e non
/// contenere spazi.
String? newsImageError(String input) {
  final t = input.trim();
  if (t.isEmpty) return null;
  return RegExp(r'^https?://[^\s]+$', caseSensitive: false).hasMatch(t)
      ? null
      : 'Indirizzo http(s) non valido';
}

/// Etichetta della sede: "Tutte le sedi", il nome, o "Sede sconosciuta" se l'id non è
/// nell'elenco (sede cancellata o non visibile).
String newsLocationLabel(String? locationId, Map<String, String> namesById) {
  if (locationId == null) return 'Tutte le sedi';
  return namesById[locationId] ?? 'Sede sconosciuta';
}

String _two(int n) => n.toString().padLeft(2, '0');

/// `dd/MM/yyyy HH:mm` nell'ora locale del dispositivo.
String formatNewsDate(DateTime t) {
  final l = t.toLocal();
  return '${_two(l.day)}/${_two(l.month)}/${l.year} ${_two(l.hour)}:${_two(l.minute)}';
}
