/// Modelli della sezione «Clienti» (RPC di 0030, decisions §45). Gli importi sono in centesimi.
library;

import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../orders/order_models.dart' show OrderType;
import '../promotions/campaign_models.dart' show SegmentPreset;

int _int(Object? v) => (v as num?)?.toInt() ?? 0;
int _cents(Object? v) => (((v as num?) ?? 0) * 100).round();
int? _centsOrNull(Object? v) => v == null ? null : _cents(v);
DateTime? _time(Object? v) => v == null ? null : DateTime.parse(v as String).toUtc();

/// Segmenti riconosciuti dal pannello (una chiave nuova del server si ignora).
List<SegmentPreset> _segments(Object? v) =>
    [for (final k in (v as List? ?? const [])) ?SegmentPreset.tryParse(k)];

/// Solo il giorno: `2026-12-22`, come vuole un parametro `date` di Postgres.
String isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// `22/12/2026` nell'ora locale del dispositivo.
String formatDay(DateTime t) {
  final l = t.toLocal();
  return '${l.day.toString().padLeft(2, '0')}/${l.month.toString().padLeft(2, '0')}/${l.year}';
}

/// `oggi` / `ieri` / `12 giorni fa`.
String daysAgoText(int days) => switch (days) {
      <= 0 => 'oggi',
      1 => 'ieri',
      _ => '$days giorni fa',
    };

/// `33,3%`; `—` senza dati (nessun cliente ha ordinato).
String formatRate(double? rate) => rate == null ? '—' : '${(rate * 100).toStringAsFixed(1).replaceAll('.', ',')}%';

String formatDecimal(double? v) => v == null ? '—' : v.toStringAsFixed(2).replaceAll('.', ',');

class CustomerDashboard {
  const CustomerDashboard({
    required this.registered,
    required this.newCustomers,
    required this.consented,
    required this.ordering,
    required this.recurring,
    required this.repeatRate,
    required this.orders,
    required this.revenueCents,
    required this.avgTicketCents,
    required this.ordersPerCustomer,
    required this.pointsEarned,
    required this.pointsRedeemed,
  });

  /// Situazione di adesso.
  final int registered;
  final int consented;

  /// Nel periodo scelto.
  final int newCustomers;
  final int ordering;
  final int recurring;
  final double? repeatRate;
  final int orders;
  final int revenueCents;
  final int? avgTicketCents;
  final double? ordersPerCustomer;
  final int pointsEarned;
  final int pointsRedeemed;

  factory CustomerDashboard.fromJson(Map<String, dynamic> j) => CustomerDashboard(
        registered: _int(j['registered_customers']),
        newCustomers: _int(j['new_customers']),
        consented: _int(j['consented_customers']),
        ordering: _int(j['ordering_customers']),
        recurring: _int(j['recurring_customers']),
        repeatRate: (j['repeat_rate'] as num?)?.toDouble(),
        orders: _int(j['orders']),
        revenueCents: _cents(j['revenue']),
        avgTicketCents: _centsOrNull(j['avg_ticket']),
        ordersPerCustomer: (j['orders_per_customer'] as num?)?.toDouble(),
        pointsEarned: _int(j['points_earned']),
        pointsRedeemed: _int(j['points_redeemed']),
      );
}

enum CustomerSort {
  lastOrder('last_order', 'Ultimo ordine'),
  spent('spent', 'Spesa totale'),
  orders('orders', 'Numero di ordini'),
  registered('registered', 'Data di registrazione'),
  name('name', 'Nome');

  const CustomerSort(this.db, this.label);
  final String db;
  final String label;
}

/// Filtri dell'elenco (null = nessun filtro).
class CustomerFilter {
  const CustomerFilter({this.search = '', this.locationId, this.segment, this.consent, this.sort = CustomerSort.lastOrder});

  final String search;
  final String? locationId;
  final SegmentPreset? segment;
  final bool? consent;
  final CustomerSort sort;
}

class CustomerRow {
  const CustomerRow({
    required this.id,
    this.fullName,
    this.email,
    this.phone,
    this.ordersCount = 0,
    this.totalSpentCents = 0,
    this.daysSinceLastOrder,
    this.favoriteLocation,
    this.points = 0,
    this.consent = false,
    this.segments = const [],
  });

  final String id;
  final String? fullName;
  final String? email;
  final String? phone;
  final int ordersCount;
  final int totalSpentCents;
  final int? daysSinceLastOrder;
  final String? favoriteLocation;
  final int points;
  final bool consent;
  final List<SegmentPreset> segments;

  String get displayName => customerName(fullName, email);

  factory CustomerRow.fromJson(Map<String, dynamic> j) => CustomerRow(
        id: j['user_id'] as String,
        fullName: j['full_name'] as String?,
        email: j['email'] as String?,
        phone: j['phone'] as String?,
        ordersCount: _int(j['orders_count']),
        totalSpentCents: _cents(j['total_spent']),
        daysSinceLastOrder: (j['days_since_last_order'] as num?)?.toInt(),
        favoriteLocation: j['favorite_location'] as String?,
        points: _int(j['points']),
        consent: j['marketing_consent'] == true,
        segments: _segments(j['segments']),
      );
}

String customerName(String? fullName, String? email) {
  final n = fullName?.trim() ?? '';
  if (n.isNotEmpty) return n;
  return email ?? 'Senza nome';
}

class CustomerPage {
  const CustomerPage({required this.total, required this.rows});

  final int total;
  final List<CustomerRow> rows;

  factory CustomerPage.fromJson(Map<String, dynamic> j) => CustomerPage(
        total: _int(j['total']),
        rows: [for (final r in j['rows'] as List) CustomerRow.fromJson(Map<String, dynamic>.from(r as Map))],
      );
}

/// Prodotto o categoria con il numero di pezzi ordinati.
typedef TopItem = ({String name, int quantity});

List<TopItem> _top(Object? v) =>
    [for (final e in (v as List? ?? const [])) (name: (e as Map)['name'] as String, quantity: _int(e['quantity']))];

class CustomerDetail {
  const CustomerDetail({
    required this.id,
    this.fullName,
    this.email,
    this.phone,
    this.registeredAt,
    this.ordersCount = 0,
    this.totalSpentCents = 0,
    this.avgTicketCents,
    this.firstOrderAt,
    this.lastOrderAt,
    this.daysSinceLastOrder,
    this.pickupCount = 0,
    this.deliveryCount = 0,
    this.favoriteType,
    this.favoriteLocation,
    this.points = 0,
    this.consent = false,
    this.consentAt,
    this.segments = const [],
    this.topProducts = const [],
    this.topCategories = const [],
  });

  final String id;
  final String? fullName;
  final String? email;
  final String? phone;
  final DateTime? registeredAt;
  final int ordersCount;
  final int totalSpentCents;
  final int? avgTicketCents;
  final DateTime? firstOrderAt;
  final DateTime? lastOrderAt;
  final int? daysSinceLastOrder;
  final int pickupCount;
  final int deliveryCount;
  final OrderType? favoriteType;
  final String? favoriteLocation;
  final int points;
  final bool consent;

  /// Con consenso: quando l'ha dato; senza: quando l'ha ritirato (null = mai ritirato).
  final DateTime? consentAt;
  final List<SegmentPreset> segments;
  final List<TopItem> topProducts;
  final List<TopItem> topCategories;

  String get displayName => customerName(fullName, email);

  factory CustomerDetail.fromJson(Map<String, dynamic> j) => CustomerDetail(
        id: j['user_id'] as String,
        fullName: j['full_name'] as String?,
        email: j['email'] as String?,
        phone: j['phone'] as String?,
        registeredAt: _time(j['registered_at']),
        ordersCount: _int(j['orders_count']),
        totalSpentCents: _cents(j['total_spent']),
        avgTicketCents: _centsOrNull(j['avg_ticket']),
        firstOrderAt: _time(j['first_order_at']),
        lastOrderAt: _time(j['last_order_at']),
        daysSinceLastOrder: (j['days_since_last_order'] as num?)?.toInt(),
        pickupCount: _int(j['pickup_count']),
        deliveryCount: _int(j['delivery_count']),
        favoriteType: switch (j['favorite_type']) {
          'delivery' => OrderType.delivery,
          'pickup' => OrderType.pickup,
          _ => null,
        },
        favoriteLocation: j['favorite_location'] as String?,
        points: _int(j['points']),
        consent: j['marketing_consent'] == true,
        consentAt: _time(j['marketing_consent_at']),
        segments: _segments(j['segments']),
        topProducts: _top(j['top_products']),
        topCategories: _top(j['top_categories']),
      );
}

/// Numerosità di un segmento, con la regola scritta dal server a partire dalle sue costanti.
class SegmentCount {
  const SegmentCount({required this.preset, required this.rule, required this.total, required this.consented});

  final SegmentPreset preset;
  final String rule;
  final int total;
  final int consented;

  /// Le chiavi che questo pannello non conosce si saltano.
  static List<SegmentCount> listFromJson(Object? json) => [
        for (final e in (json as List? ?? const []))
          if (SegmentPreset.tryParse((e as Map)['key']) case final p?)
            SegmentCount(
                preset: p, rule: e['rule'] as String, total: _int(e['total']), consented: _int(e['consented'])),
      ];
}

const _customerErrors = {
  'not_authenticated': 'Sessione scaduta: accedi di nuovo',
  'forbidden': 'Operazione non consentita',
  'invalid_period': 'Periodo non valido: controlla le date',
  'location_not_found': 'Sede non trovata: aggiorna la pagina',
  'customer_not_found': 'Cliente non trovato: potrebbe aver eliminato l\'account',
  'invalid_request': 'Ricerca non valida',
};

/// Messaggi italiani; mai testo grezzo del server.
String describeCustomerError(Object error) {
  const generic = 'Impossibile caricare i dati. Riprova.';
  if (error is! PostgrestException) return generic;
  if (error.code == '42501') return 'Operazione non consentita';
  return _customerErrors[error.message.trim()] ?? generic;
}
