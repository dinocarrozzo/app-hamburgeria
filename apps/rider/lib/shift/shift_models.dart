/// Turno aperto del rider (riga di `rider_shifts`). La sede è quella del profilo all'apertura
/// (`start_shift()` non ha argomenti: il rider ha una sola sede, decisions §33).
class Shift {
  const Shift({required this.id, required this.locationId, required this.startedAt});

  final String id;
  final String locationId;
  final DateTime startedAt;

  factory Shift.fromRow(Map<String, dynamic> row) => Shift(
    id: row['id'] as String,
    locationId: row['location_id'] as String,
    startedAt: DateTime.parse(row['started_at'] as String).toUtc(),
  );
}
