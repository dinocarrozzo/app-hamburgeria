/// Modelli degli ordini letti da PostgREST (`orders` con `order_items` incorporati).
library;

enum OrderStatus {
  nuovo('nuovo'),
  accettato('accettato'),
  inPreparazione('in_preparazione'),
  pronto('pronto'),
  inConsegna('in_consegna'),
  completato('completato'),
  annullato('annullato');

  const OrderStatus(this.db);

  /// Valore dell'enum `order_status` nel database.
  final String db;

  bool get isFinal => this == completato || this == annullato;

  static OrderStatus fromDb(Object? value) => values.firstWhere(
        (s) => s.db == value,
        orElse: () => throw FormatException('Stato ordine sconosciuto: $value'),
      );
}

enum OrderType {
  delivery,
  pickup;

  static OrderType fromDb(Object? value) => values.firstWhere(
        (t) => t.name == value,
        orElse: () => throw FormatException('Tipo ordine sconosciuto: $value'),
      );
}

enum TimeMode {
  scheduled,
  asap;

  static TimeMode fromDb(Object? value) => values.firstWhere(
        (t) => t.name == value,
        orElse: () => throw FormatException('Modalità oraria sconosciuta: $value'),
      );
}

/// Importo `numeric` (numero o stringa) in centesimi.
int parseCents(Object? value) {
  final num n = switch (value) {
    num v => v,
    String v => num.tryParse(v.trim()) ?? (throw FormatException('Importo non valido: $v')),
    _ => throw FormatException('Importo non valido: $value'),
  };
  return (n * 100).round();
}

int _parseInt(Object? value) => switch (value) {
      int v => v,
      num v => v.toInt(),
      String v => int.tryParse(v.trim()) ?? (throw FormatException('Intero non valido: $v')),
      _ => throw FormatException('Intero non valido: $value'),
    };

DateTime? _parseTime(Object? value) =>
    value == null ? null : DateTime.parse(value as String).toUtc();

/// Testo facoltativo: null, vuoto o solo spazi diventano null (mai etichette vuote).
String? _optionalText(Object? value) {
  if (value is! String) return null;
  final t = value.trim();
  return t.isEmpty ? null : t;
}

class OrderAddon {
  const OrderAddon({required this.name, required this.priceCents});

  final String name;
  final int priceCents;

  factory OrderAddon.fromJson(Map<String, dynamic> json) => OrderAddon(
        name: json['name'] as String,
        priceCents: json['price'] == null ? 0 : parseCents(json['price']),
      );
}

class OrderItem {
  const OrderItem({
    required this.productName,
    required this.quantity,
    required this.unitPriceCents,
    this.addons = const [],
    this.removedIngredients = const [],
    this.isReward = false,
    required this.position,
  });

  final String productName;
  final int quantity;
  final int unitPriceCents;
  final List<OrderAddon> addons;
  final List<String> removedIngredients;
  final bool isReward;
  final int position;

  factory OrderItem.fromJson(Map<String, dynamic> json) => OrderItem(
        productName: json['product_name'] as String,
        quantity: _parseInt(json['quantity']),
        unitPriceCents: parseCents(json['unit_price']),
        addons: [
          for (final a in (json['addons'] as List? ?? const []))
            OrderAddon.fromJson(Map<String, dynamic>.from(a as Map)),
        ],
        removedIngredients: [
          for (final r in (json['removed_ingredients'] as List? ?? const [])) r.toString(),
        ],
        isReward: json['is_reward'] == true,
        position: _parseInt(json['position']),
      );
}

class Order {
  const Order({
    required this.id,
    required this.locationId,
    required this.type,
    required this.timeMode,
    this.requestedTime,
    this.promisedTime,
    this.opensAt,
    required this.status,
    required this.subtotalCents,
    required this.deliveryFeeCents,
    required this.totalCents,
    this.phone,
    this.email,
    this.address,
    this.note,
    required this.createdAt,
    this.items = const [],
  });

  final String id;
  final String locationId;
  final OrderType type;
  final TimeMode timeMode;

  /// Istanti in UTC (si convertono in ora locale solo per la visualizzazione).
  final DateTime? requestedTime;
  final DateTime? promisedTime;

  /// Ordine inviato a sede chiusa («prenotato fuori orario», 0032): la prima apertura calcolata
  /// all'invio; null = inviato a sede aperta.
  final DateTime? opensAt;
  final OrderStatus status;
  final int subtotalCents;
  final int deliveryFeeCents;
  final int totalCents;
  final String? phone;
  final String? email;
  final String? address;
  final String? note;
  final DateTime createdAt;

  /// Sempre in ordine di `position`.
  final List<OrderItem> items;

  factory Order.fromJson(Map<String, dynamic> json) {
    final items = [
      for (final i in (json['order_items'] as List? ?? const []))
        OrderItem.fromJson(Map<String, dynamic>.from(i as Map)),
    ]..sort((a, b) => a.position.compareTo(b.position));
    return Order(
      id: json['id'] as String,
      locationId: json['location_id'] as String,
      type: OrderType.fromDb(json['type']),
      timeMode: TimeMode.fromDb(json['time_mode']),
      requestedTime: _parseTime(json['requested_time']),
      promisedTime: _parseTime(json['promised_time']),
      opensAt: _parseTime(json['opens_at']),
      status: OrderStatus.fromDb(json['status']),
      subtotalCents: parseCents(json['subtotal']),
      deliveryFeeCents: parseCents(json['delivery_fee']),
      totalCents: parseCents(json['total']),
      phone: _optionalText(json['phone']),
      email: _optionalText(json['email']),
      address: _optionalText(json['address']),
      note: _optionalText(json['note']),
      createdAt: _parseTime(json['created_at'])!,
      items: List.unmodifiable(items),
    );
  }

  bool get placedOutsideHours => opensAt != null;

  /// Ancora da accettare e la sede non ha ancora aperto: nessun avviso sonoro (il server avvisa
  /// all'apertura).
  bool waitingForOpening(DateTime now) =>
      status == OrderStatus.nuovo && opensAt != null && now.isBefore(opensAt!);

  Order copyWith({OrderStatus? status, DateTime? promisedTime}) => Order(
        id: id,
        locationId: locationId,
        type: type,
        timeMode: timeMode,
        requestedTime: requestedTime,
        promisedTime: promisedTime ?? this.promisedTime,
        opensAt: opensAt,
        status: status ?? this.status,
        subtotalCents: subtotalCents,
        deliveryFeeCents: deliveryFeeCents,
        totalCents: totalCents,
        phone: phone,
        email: email,
        address: address,
        note: note,
        createdAt: createdAt,
        items: items,
      );
}

class LocationInfo {
  const LocationInfo({
    required this.id,
    required this.name,
    required this.ordersEnabled,
    required this.ordersSupported,
  });

  final String id;
  final String name;

  /// Interruttore dello staff ("Ordini aperti").
  final bool ordersEnabled;

  /// La sede prende ordini in assoluto (solo admin/SQL).
  final bool ordersSupported;

  factory LocationInfo.fromJson(Map<String, dynamic> json) => LocationInfo(
        id: json['id'] as String,
        name: json['name'] as String,
        ordersEnabled: json['orders_enabled'] == true,
        ordersSupported: json['orders_supported'] == true,
      );

  LocationInfo copyWith({bool? ordersEnabled}) => LocationInfo(
        id: id,
        name: name,
        ordersEnabled: ordersEnabled ?? this.ordersEnabled,
        ordersSupported: ordersSupported,
      );
}
