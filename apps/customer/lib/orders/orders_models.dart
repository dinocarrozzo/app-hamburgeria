/// Ordini del cliente come li restituiscono `my_orders` / `my_order` (0019). Nessun
/// `rider_id`: solo `rider_assigned`. Importi in centesimi.
library;

import '../core/money.dart';

enum OrderStatus {
  nuovo,
  accettato,
  inPreparazione,
  pronto,
  inConsegna,
  completato,
  annullato,
  sconosciuto;

  static OrderStatus parse(Object? value) => switch (value) {
        'nuovo' => nuovo,
        'accettato' => accettato,
        'in_preparazione' => inPreparazione,
        'pronto' => pronto,
        'in_consegna' => inConsegna,
        'completato' => completato,
        'annullato' => annullato,
        _ => sconosciuto,
      };

  /// Ordine ancora in corso (da seguire).
  bool get isOpen => this != completato && this != annullato;
}

class OrderAddon {
  const OrderAddon({required this.name, this.priceCents = 0});

  final String name;
  final int priceCents;
}

class OrderItem {
  const OrderItem({
    required this.productName,
    required this.quantity,
    required this.unitPriceCents,
    this.addons = const [],
    this.removedIngredients = const [],
    this.isReward = false,
  });

  final String productName;
  final int quantity;
  final int unitPriceCents;
  final List<OrderAddon> addons;
  final List<String> removedIngredients;
  final bool isReward;

  int get totalCents => (unitPriceCents + addons.fold<int>(0, (s, a) => s + a.priceCents)) * quantity;

  factory OrderItem.fromJson(Map<String, dynamic> json) => OrderItem(
        productName: json['product_name'] as String? ?? '',
        quantity: (json['quantity'] as num?)?.toInt() ?? 1,
        unitPriceCents: parseOptionalCents(json['unit_price']) ?? 0,
        addons: [
          for (final a in (json['addons'] as List? ?? const []))
            if (a is Map)
              OrderAddon(name: a['name'] as String? ?? '', priceCents: parseOptionalCents(a['price']) ?? 0),
        ],
        removedIngredients: [
          for (final r in (json['removed_ingredients'] as List? ?? const []))
            if (r is String) r,
        ],
        isReward: json['is_reward'] as bool? ?? false,
      );
}

class CustomerOrder {
  const CustomerOrder({
    required this.id,
    required this.locationName,
    required this.isDelivery,
    required this.status,
    required this.asap,
    required this.createdAt,
    required this.createdAtRaw,
    this.requestedTime,
    this.promisedTime,
    this.opensAt,
    this.subtotalCents = 0,
    this.deliveryFeeCents = 0,
    this.totalCents = 0,
    this.address,
    this.addressNotes,
    this.note,
    this.phone,
    this.items = const [],
  });

  final String id;
  final String locationName;
  final bool isDelivery;
  final OrderStatus status;
  final bool asap;
  final DateTime createdAt;

  /// `created_at` così come è arrivato (microsecondi): cursore di `my_orders` (0019).
  final String createdAtRaw;
  final DateTime? requestedTime;
  final DateTime? promisedTime;

  /// Ordine inviato a sede chiusa: la prima apertura (0032); null = inviato a sede aperta.
  final DateTime? opensAt;

  /// Ancora da confermare e la sede non ha ancora aperto.
  bool waitingForOpening(DateTime now) =>
      status == OrderStatus.nuovo && opensAt != null && now.isBefore(opensAt!);

  final int subtotalCents;
  final int deliveryFeeCents;
  final int totalCents;
  final String? address;
  final String? addressNotes;
  final String? note;
  final String? phone;
  final List<OrderItem> items;

  static DateTime? _time(Object? v) => v is String ? DateTime.parse(v).toUtc() : null;

  factory CustomerOrder.fromJson(Map<String, dynamic> json) => CustomerOrder(
        id: json['id'] as String,
        locationName: json['location_name'] as String? ?? '',
        isDelivery: json['type'] == 'delivery',
        status: OrderStatus.parse(json['status']),
        asap: json['time_mode'] == 'asap',
        createdAt: DateTime.parse(json['created_at'] as String).toUtc(),
        createdAtRaw: json['created_at'] as String,
        requestedTime: _time(json['requested_time']),
        promisedTime: _time(json['promised_time']),
        opensAt: _time(json['opens_at']),
        subtotalCents: parseOptionalCents(json['subtotal']) ?? 0,
        deliveryFeeCents: parseOptionalCents(json['delivery_fee']) ?? 0,
        totalCents: parseOptionalCents(json['total']) ?? 0,
        address: json['address'] as String?,
        addressNotes: json['address_notes'] as String?,
        note: json['note'] as String?,
        phone: json['phone'] as String?,
        items: [
          for (final i in (json['items'] as List? ?? const []))
            if (i is Map) OrderItem.fromJson(Map<String, dynamic>.from(i)),
        ],
      );
}

/// Una pagina di `my_orders` e il cursore per la successiva (null = finita).
class OrdersPageData {
  const OrdersPageData(this.orders, {this.hasMore = false});

  final List<CustomerOrder> orders;
  final bool hasMore;
}
