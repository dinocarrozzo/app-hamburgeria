import '../core/money.dart';

/// Stato di una delle mie consegne (`orders.status` come lo restituisce `my_deliveries()`).
enum DeliveryStatus {
  inConsegna('in_consegna'),
  completato('completato'),
  annullato('annullato'),

  /// Qualsiasi altro valore (non dovrebbe accadere): trattato come concluso, senza dati personali.
  other('');

  const DeliveryStatus(this.wire);

  final String wire;

  static DeliveryStatus parse(Object? v) {
    for (final s in values) {
      if (s.wire.isNotEmpty && s.wire == v) return s;
    }
    return other;
  }
}

/// Riga dell'ordine (`items` di `my_deliveries()`): solo i nomi, mai prezzi unitari.
class DeliveryItem {
  const DeliveryItem({
    required this.productName,
    required this.quantity,
    this.addons = const [],
    this.removedIngredients = const [],
    this.isReward = false,
  });

  final String productName;
  final int quantity;
  final List<String> addons;
  final List<String> removedIngredients;
  final bool isReward;

  factory DeliveryItem.fromJson(Map<String, dynamic> j) => DeliveryItem(
    productName: (j['product_name'] as String?) ?? '',
    quantity: (j['quantity'] as num?)?.toInt() ?? 1,
    addons: _names(j['addons']),
    removedIngredients: _names(j['removed_ingredients']),
    isReward: j['is_reward'] == true,
  );
}

List<String> _names(Object? v) {
  if (v is! List) return const [];
  return [
    for (final e in v)
      if (e is String && e.trim().isNotEmpty)
        e.trim()
      else if (e is Map && e['name'] is String)
        (e['name'] as String).trim(),
  ];
}

/// Una mia consegna (`my_deliveries()`, migrazione 0024). Telefono, note dell'indirizzo e
/// coordinate sono NULLI se la consegna non è `in_consegna`: il server non li dà e l'app
/// non li mostra (anche se un giorno arrivassero, [phone], [addressNotes] e le coordinate
/// non vengono letti per le consegne concluse).
class MyDelivery {
  const MyDelivery({
    required this.id,
    required this.status,
    required this.customerName,
    required this.address,
    required this.totalCents,
    this.phone,
    this.addressNotes,
    this.destLat,
    this.destLng,
    this.requestedTime,
    this.promisedTime,
    this.claimedAt,
    this.deliveredAt,
    this.paidWith,
    this.items = const [],
  });

  final String id;
  final DeliveryStatus status;
  final String customerName;
  final String address;
  final int totalCents;
  final String? phone;
  final String? addressNotes;
  final double? destLat;
  final double? destLng;
  final DateTime? requestedTime;
  final DateTime? promisedTime;
  final DateTime? claimedAt;
  final DateTime? deliveredAt;

  /// `cash`, `pos` o null.
  final String? paidWith;
  final List<DeliveryItem> items;

  bool get inProgress => status == DeliveryStatus.inConsegna;

  DateTime? get dueAt => promisedTime ?? requestedTime;

  factory MyDelivery.fromRow(Map<String, dynamic> row) {
    final status = DeliveryStatus.parse(row['status']);
    final live = status == DeliveryStatus.inConsegna;
    String? clean(Object? v) {
      final s = (v as String?)?.trim();
      return s == null || s.isEmpty ? null : s;
    }

    return MyDelivery(
      id: row['id'] as String,
      status: status,
      customerName: ((row['customer_name'] as String?) ?? '').trim(),
      address: ((row['address'] as String?) ?? '').trim(),
      totalCents: parseCents(row['total']),
      // Difesa in più: i dati di contatto si tengono solo per la consegna in corso.
      phone: live ? clean(row['phone']) : null,
      addressNotes: live ? clean(row['address_notes']) : null,
      destLat: live ? (row['dest_lat'] as num?)?.toDouble() : null,
      destLng: live ? (row['dest_lng'] as num?)?.toDouble() : null,
      requestedTime: _time(row['requested_time']),
      promisedTime: _time(row['promised_time']),
      claimedAt: _time(row['claimed_at']),
      deliveredAt: _time(row['delivered_at']),
      paidWith: row['paid_with'] as String?,
      items: [
        for (final i in (row['items'] as List? ?? const []))
          if (i is Map) DeliveryItem.fromJson(Map<String, dynamic>.from(i)),
      ],
    );
  }
}

DateTime? _time(Object? v) => v is String ? DateTime.parse(v).toUtc() : null;
