import 'package:admin/riders/rider_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

void main() {
  group('RiderShift.fromJson', () {
    test('aperto e chiuso; orari in UTC', () {
      final open = RiderShift.fromJson({
        'id': 's1', 'rider_id': 'r1', 'location_id': 'l1',
        'started_at': '2026-12-10T17:00:00+00:00', 'ended_at': null,
      });
      expect((open.id, open.riderId, open.locationId, open.isOpen), ('s1', 'r1', 'l1', true));
      expect(open.startedAt, DateTime.utc(2026, 12, 10, 17));
      final closed = RiderShift.fromJson({
        'id': 's2', 'rider_id': null, 'location_id': 'l1',
        'started_at': '2026-12-10T17:00:00+00:00', 'ended_at': '2026-12-10T22:00:00+00:00',
      });
      expect((closed.isOpen, closed.riderId), (false, null));
    });
  });

  group('ActiveDelivery.fromJson', () {
    test('importo in centesimi, coordinate facoltative', () {
      final d = ActiveDelivery.fromJson({
        'id': 'o1', 'location_id': 'l1', 'customer_name': 'Mario', 'address': 'Via Roma 1',
        'rider_id': 'r1', 'rider_shift_id': 's1', 'rider_claimed_at': '2026-12-10T18:00:00Z',
        'total': '12.50', 'dest_lat': 40.3, 'dest_lng': 18.1,
      });
      expect((d.orderId, d.totalCents, d.destLat, d.destLng, d.riderShiftId), ('o1', 1250, 40.3, 18.1, 's1'));
      final n = ActiveDelivery.fromJson({
        'id': 'o2', 'location_id': 'l1', 'customer_name': null, 'address': null, 'rider_id': null,
        'rider_shift_id': null, 'rider_claimed_at': null, 'total': 9, 'dest_lat': null, 'dest_lng': null,
      });
      expect((n.hasDestination, n.riderId, n.position), (false, null, null));
    });

    test('withPosition aggiunge la posizione del rider', () {
      final d = ActiveDelivery.fromJson({
        'id': 'o1', 'location_id': 'l1', 'total': 1, 'dest_lat': null, 'dest_lng': null,
      }).withPosition(RiderPosition.fromJson({
        'order_id': 'o1', 'lat': 40.1, 'lng': 18.2, 'recorded_at': '2026-12-10T18:05:00Z', 'accuracy_m': 12.5,
      }));
      expect((d.position!.lat, d.position!.lng, d.position!.accuracyM), (40.1, 18.2, 12.5));
      expect(d.position!.recordedAt, DateTime.utc(2026, 12, 10, 18, 5));
    });
  });

  group('report', () {
    test('righe: stato, pagamento, durata, importo', () {
      final r = ShiftReportRow.fromJson({
        'order_id': 'o1', 'status': 'completato', 'customer_name': 'Mario', 'address': 'Via Roma',
        'claimed_at': '2026-12-10T18:00:00Z', 'delivered_at': '2026-12-10T18:25:00Z',
        'duration_seconds': 1500, 'total': 12.5, 'paid_with': 'pos',
      });
      expect((r.status, r.paidWith, r.durationSeconds, r.totalCents), (ReportRowStatus.delivered, PaidWith.pos, 1500, 1250));
      expect(paymentLabel(r), 'POS');
      final c = ShiftReportRow.fromJson({
        'order_id': 'o2', 'status': 'annullato', 'customer_name': null, 'address': null,
        'claimed_at': '2026-12-10T18:00:00Z', 'delivered_at': null, 'duration_seconds': null,
        'total': '3.00', 'paid_with': null,
      });
      expect((c.status, paymentLabel(c)), (ReportRowStatus.cancelled, ''));
      final u = ShiftReportRow.fromJson({
        'order_id': 'o3', 'status': 'completato', 'total': 1, 'paid_with': null,
        'claimed_at': null, 'delivered_at': null, 'duration_seconds': null,
      });
      expect(paymentLabel(u), 'Non indicato');
      expect(ReportRowStatus.fromDb('in_consegna'), ReportRowStatus.inProgress);
      expect(() => ReportRowStatus.fromDb('pronto'), throwsFormatException);
    });

    test('riepilogo dal jsonb', () {
      final s = ShiftReportSummary.fromJson({
        'shift_id': 's1', 'started_at': '2026-12-10T17:00:00+00:00', 'ended_at': null, 'partial': true,
        'deliveries': 3, 'avg_duration_seconds': null, 'cash_total': 10.5, 'pos_total': '0.00',
        'unspecified_total': 2, 'cancelled': 1, 'in_progress': 2,
      });
      expect((s.partial, s.deliveries, s.avgDurationSeconds, s.cashCents, s.posCents, s.unspecifiedCents, s.cancelled, s.inProgress),
          (true, 3, null, 1050, 0, 200, 1, 2));
    });
  });

  group('etichette', () {
    test('rider: nome dal profilo, altrimenti codice breve, oppure eliminato', () {
      expect(riderLabel('r1234567-x', {'r1234567-x': ' Luca '}), 'Luca');
      expect(riderLabel('abcdef123456', {}), 'Rider abcdef');
      expect(riderLabel('abcdef123456', {'abcdef123456': '  '}), 'Rider abcdef');
      expect(riderLabel(null, {}), 'Rider eliminato');
    });

    test('durata', () {
      expect(durationLabel(null), '—');
      expect(durationLabel(59), '0 min');
      expect(durationLabel(1530), '25 min');
      expect(durationLabel(3900), '1 h 05 min');
    });
  });

  group('describeRiderError', () {
    PostgrestException e(String m) => PostgrestException(message: m, code: 'P0001');
    test('codici noti in italiano, il resto generico', () {
      expect(describeRiderError(e('delivery_in_progress')),
          'Il rider ha una consegna in corso: rilasciala prima di chiudere il turno');
      expect(describeRiderError(e('no_open_shift')), 'Il turno è già chiuso');
      expect(describeRiderError(e('invalid_transition')), 'La consegna non è più in corso: aggiorna l\'elenco');
      expect(describeRiderError(e('forbidden')), 'Operazione non consentita');
      expect(describeRiderError(e('order_not_found')), 'Consegna non trovata');
      expect(describeRiderError(e('shift_not_found')), 'Turno non trovato');
      expect(describeRiderError(e('not_authenticated')), 'Sessione scaduta: accedi di nuovo');
      expect(describeRiderError(e('boom: SQL grezzo')), 'Operazione non riuscita. Riprova.');
      expect(describeRiderError(StateError('x')), 'Operazione non riuscita. Riprova.');
    });
  });

  group('googleMapsUrl', () {
    test('coordinate se ci sono, altrimenti indirizzo codificato', () {
      expect(googleMapsUrl(lat: 40.3, lng: 18.12).toString(),
          'https://www.google.com/maps/search/?api=1&query=40.3%2C18.12');
      expect(googleMapsUrl(address: 'Via Roma 1, Lequile').toString(),
          'https://www.google.com/maps/search/?api=1&query=Via+Roma+1%2C+Lequile');
      expect(googleMapsUrl(), isNull);
      expect(googleMapsUrl(address: '  '), isNull);
    });
  });
}
