/// Modello delle zone di consegna (tabella `delivery_zones`, migrazione 0021) e validazione.
library;

import '../menu/menu_models.dart' show centsToJson, formatPriceInput, parsePrice;

/// Importo `numeric` letto dal server (numero o testo) in centesimi.
int _toCents(Object? v) {
  final n = switch (v) {
    num x => x,
    String s => num.tryParse(s.trim()),
    _ => null,
  };
  if (n == null) throw FormatException('Importo non valido: $v');
  return (n * 100).round();
}

class ZoneItem {
  const ZoneItem({
    this.id,
    required this.locationId,
    required this.name,
    required this.feeCents,
    required this.minOrderCents,
    this.sortOrder = 0,
    this.active = true,
    this.isFallback = false,
  });

  final String? id;
  final String locationId;
  final String name;
  final int feeCents;
  final int minOrderCents;
  final int sortOrder;
  final bool active;

  /// La zona «fuori zona» della sede (una sola, scelta alla creazione).
  final bool isFallback;

  factory ZoneItem.fromJson(Map<String, dynamic> json) => ZoneItem(
        id: json['id'] as String?,
        locationId: json['location_id'] as String,
        name: json['name'] as String,
        feeCents: _toCents(json['fee']),
        minOrderCents: _toCents(json['min_order']),
        sortOrder: (json['sort_order'] as num?)?.toInt() ?? 0,
        active: json['active'] as bool? ?? true,
        isFallback: json['is_fallback'] as bool? ?? false,
      );

  /// Riga da inserire (senza id).
  Map<String, dynamic> toRow() => {
        'location_id': locationId,
        'name': name.trim(),
        'fee': centsToJson(feeCents),
        'min_order': centsToJson(minOrderCents),
        'sort_order': sortOrder,
        'active': active,
        'is_fallback': isFallback,
      };

  /// Campi modificabili di una zona esistente: mai la sede né «fuori zona».
  Map<String, dynamic> toUpdate() => {
        'name': name.trim(),
        'fee': centsToJson(feeCents),
        'min_order': centsToJson(minOrderCents),
        'sort_order': sortOrder,
        'active': active,
      };

  ZoneItem copyWith({String? name, int? feeCents, int? minOrderCents, int? sortOrder, bool? active}) =>
      ZoneItem(
        id: id,
        locationId: locationId,
        name: name ?? this.name,
        feeCents: feeCents ?? this.feeCents,
        minOrderCents: minOrderCents ?? this.minOrderCents,
        sortOrder: sortOrder ?? this.sortOrder,
        active: active ?? this.active,
        isFallback: isFallback,
      );
}

String? zoneNameError(String input) {
  final n = input.trim().runes.length;
  if (n == 0) return 'Obbligatorio';
  if (n > 60) return 'Massimo 60 caratteri';
  return null;
}

String? zoneMoneyError(String input) => parsePrice(input) == null ? 'Importo non valido' : null;

String? zoneOrderError(String input) =>
    RegExp(r'^\d{1,6}$').hasMatch(input.trim()) ? null : 'Numero intero';

/// Centesimi per i campi di testo («2,50»).
String zoneMoneyInput(int cents) => formatPriceInput(cents);

String formatZoneMoney(int cents) => '${formatPriceInput(cents)} €';

/// Importo già validato con [zoneMoneyError] in centesimi.
int parseZoneCents(String input) => parsePrice(input)!;
