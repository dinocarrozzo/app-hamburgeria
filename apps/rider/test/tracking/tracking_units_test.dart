// Parti pure della condivisione della posizione (piano Fase 3, D3/D9).
import 'package:flutter_test/flutter_test.dart';
import 'package:rider/core/key_value_store.dart';
import 'package:rider/tracking/location_backend.dart';
import 'package:rider/tracking/location_notice.dart';
import 'package:rider/tracking/location_reporter.dart';
import 'package:rider/tracking/position_source.dart';
import 'package:rider/tracking/tracking_controller.dart';
import 'package:rider/tracking/tracking_status_card.dart';

import '../support/delivery_fakes.dart';

void main() {
  group('consegna corrente (D9)', () {
    test('nessuna in corso → nessuna', () => expect(currentDeliveryId(const [], 'x'), isNull));
    test('la prima presa, se non se n\'è scelta un\'altra', () {
      expect(currentDeliveryId([myDel('a'), myDel('b')], null), 'a');
    });
    test('quella scelta, se è ancora in corso', () {
      expect(currentDeliveryId([myDel('a'), myDel('b')], 'b'), 'b');
      expect(currentDeliveryId([myDel('a')], 'b'), 'a', reason: 'scelta non più in corso');
    });
  });

  group('errori di push_location', () {
    test('i cinque codici che fermano tutto', () {
      for (final c in ['not_in_delivery', 'not_in_shift', 'forbidden', 'order_not_found', 'not_authenticated']) {
        expect(classifyPushError(rpcError(c)), PushFailureKind.stop, reason: c);
        expect(stopReasonText(c), isNot(contains(c)));
      }
    });
    test('invalid_location scarta; rete e sconosciuto riprovano', () {
      expect(classifyPushError(rpcError('invalid_location')), PushFailureKind.drop);
      expect(classifyPushError(FakeSocketException()), PushFailureKind.transient);
      expect(classifyPushError(rpcError('boh')), PushFailureKind.transient);
    });
    test('campi facoltativi fuori dai limiti del server → null (mai invalid_location per la direzione)', () {
      expect(validHeading(-1), isNull);
      expect(validHeading(360.5), isNull);
      expect(validHeading(90), 90);
      expect(validSpeed(-1), isNull);
      expect(validSpeed(101), isNull);
      expect(validSpeed(double.nan), isNull);
      expect(validAccuracy(100001), isNull);
      expect(validAccuracy(8), 8);
    });
  });

  group('testi del riquadro', () {
    test('senza consegna', () {
      expect(describeTracking(const TrackingState()).text, 'Posizione non condivisa: nessuna consegna in corso');
    });
    test('consegna in corso ma servizio fermo: si offre di riprendere', () {
      final v = describeTracking(const TrackingState(targetId: 'a'));
      expect(v.text, 'Condivisione ferma: tocca per riprendere');
      expect(v.action, TrackingAction.resume);
    });
    test('in invio: ora dell\'ultimo invio (Roma), MAI coordinate', () {
      final v = describeTracking(TrackingState(
        targetId: 'a',
        reporter: ReporterStatus(ReporterPhase.sending, lastSentAt: t0),
      ));
      expect(v.ok, isTrue);
      expect(v.detail, 'Ultimo invio alle 19:00:00');
    });
    test('rifiuto: si consegna lo stesso; bloccato: impostazioni; spenta: accendi', () {
      expect(describeTracking(const TrackingState(targetId: 'a', declined: true)).text,
          contains('Puoi consegnare lo stesso'));
      expect(describeTracking(const TrackingState(targetId: 'a', access: LocationAccess.deniedForever)).action,
          TrackingAction.openAppSettings);
      expect(describeTracking(const TrackingState(targetId: 'a', access: LocationAccess.serviceOff)).action,
          TrackingAction.openLocationSettings);
    });
  });

  group('informativa breve', () {
    test('presa visione per utente e per versione', () async {
      final store = MemoryKeyValueStore();
      expect(locationNoticeAcked(store, 'r-1'), isFalse);
      await ackLocationNotice(store, 'r-1');
      expect(locationNoticeAcked(store, 'r-1'), isTrue);
      expect(locationNoticeAcked(store, 'r-2'), isFalse, reason: 'un altro account la rivede');
      store.values[locationNoticeKey('r-1')] = 'posizione-vecchia';
      expect(locationNoticeAcked(store, 'r-1'), isFalse, reason: 'versione nuova');
    });
    test('«Ho letto», non «Accetto»; descrive i limiti veri', () {
      final all = locationNoticePoints.join(' ');
      expect(all, isNot(contains('Accetto')));
      expect(all, contains('Solo con il turno aperto e una consegna in corso'));
      expect(all, contains('Sul telefono non viene salvata'));
      expect(locationNoticePlaceholder, contains('provvisorio'));
    });
    test('notifica fissa chiara', () {
      expect('${trackingNotice.title}: ${trackingNotice.text}',
          'Consegna in corso: La tua posizione è condivisa con il locale');
    });
  });
}
