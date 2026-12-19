import '../core/money.dart';

/// Una consegna libera, come la restituisce `available_deliveries()` (migrazione 0024).
/// **Nessun telefono, nota, email, coordinata o distanza**: prima della presa il modello non
/// ha nemmeno i campi (un test lo prova sul tipo).
class AvailableDelivery {
  const AvailableDelivery({
    required this.id,
    required this.customerName,
    required this.address,
    required this.itemsCount,
    required this.totalCents,
    this.requestedTime,
    this.promisedTime,
    this.readyAt,
  });

  final String id;
  final String customerName;
  final String address;
  final int itemsCount;
  final int totalCents;
  final DateTime? requestedTime;
  final DateTime? promisedTime;

  /// Da quando la consegna è pronta (null per gli ordini precedenti alla migrazione 0024).
  final DateTime? readyAt;

  /// Orario da mostrare: quello promesso dal locale, altrimenti quello richiesto, altrimenti
  /// «prima possibile».
  DateTime? get dueAt => promisedTime ?? requestedTime;

  factory AvailableDelivery.fromRow(Map<String, dynamic> row) => AvailableDelivery(
    id: row['id'] as String,
    customerName: ((row['customer_name'] as String?) ?? '').trim(),
    address: ((row['address'] as String?) ?? '').trim(),
    itemsCount: (row['items_count'] as num?)?.toInt() ?? 0,
    totalCents: parseCents(row['total']),
    requestedTime: _time(row['requested_time']),
    promisedTime: _time(row['promised_time']),
    readyAt: _time(row['ready_at']),
  );
}

DateTime? _time(Object? v) => v is String ? DateTime.parse(v).toUtc() : null;
