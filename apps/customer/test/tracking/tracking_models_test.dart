import 'dart:io';

import 'package:customer/core/rome_time.dart';
import 'package:customer/orders/orders_models.dart';
import 'package:customer/tracking/tracking_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/tracking_fakes.dart';

void main() {
  group('Tracking.fromJson (my_order_tracking, 0019 + §20.1)', () {
    test('posizione visibile: reason null e ora dell\'ultimo aggiornamento (niente coordinate)', () {
      final t = Tracking.fromJson(trackingRow(rider: riderRow(recordedAt: '2026-12-16T19:58:30+00:00')));
      expect(t.status, OrderStatus.inConsegna);
      expect(t.reason, isNull);
      expect(t.lastUpdate, DateTime.utc(2026, 12, 16, 19, 58, 30));
      expect(t.promisedTime, DateTime.utc(2026, 12, 16, 20, 30));
    });

    test('ogni reason del server', () {
      expect(Tracking.fromJson(trackingRow(reason: 'other_delivery_first')).reason, TrackingReason.otherDeliveryFirst);
      expect(Tracking.fromJson(trackingRow(reason: 'stale')).reason, TrackingReason.stale);
      expect(Tracking.fromJson(trackingRow(reason: 'none')).reason, TrackingReason.none);
      expect(Tracking.fromJson(trackingRow(reason: 'motivo_nuovo')).reason, TrackingReason.none,
          reason: 'codice sconosciuto = nessuna posizione');
    });

    test('con un reason la posizione non si usa mai (difesa)', () {
      final t = Tracking.fromJson(trackingRow(reason: 'other_delivery_first', rider: riderRow()));
      expect(t.lastUpdate, isNull);
      expect(trackingNotice(t, DateTime.utc(2026, 12, 16, 20)).detail, isNot(contains('aggiornamento')));
    });

    test('reason null ma posizione assente o rovinata -> none', () {
      expect(Tracking.fromJson(trackingRow()).reason, TrackingReason.none);
      final bad = Tracking.fromJson(trackingRow(rider: {'lat': 'x', 'lng': 18, 'recorded_at': 'non-una-data'}));
      expect((bad.lastUpdate, bad.reason), (null, TrackingReason.none));
      final noTime = Tracking.fromJson(trackingRow(rider: {'lat': 40, 'lng': 18}));
      expect((noTime.lastUpdate, noTime.reason), (null, TrackingReason.none));
    });

    test('il modello non ha nessun campo rider_id (anche se arrivasse)', () {
      final row = trackingRow(rider: riderRow())..['rider_id'] = 'r-segreto';
      (row['rider'] as Map)['rider_id'] = 'r-segreto';
      Tracking.fromJson(row);
      // Il modello non legge mai il campo: nessun 'rider_id' nel codice del tracciamento.
      for (final f in ['lib/tracking/tracking_models.dart', 'lib/tracking/tracking_repository.dart',
          'lib/tracking/tracking_view.dart']) {
        expect(File(f).readAsStringSync().contains("'rider_id'"), isFalse, reason: f);
      }
    });
  });

  group('trackingNotice', () {
    final now = romeWallClock(2026, 12, 16, 21, 0);

    test('altra consegna prima', () {
      final n = trackingNotice(Tracking.fromJson(trackingRow(reason: 'other_delivery_first')), now);
      expect(n.title, "Il rider ha un'altra consegna prima della tua");
    });

    test('posizione vecchia dal server', () {
      expect(trackingNotice(Tracking.fromJson(trackingRow(reason: 'stale')), now).title, 'Posizione non aggiornata');
    });

    test('nessuna posizione ancora', () {
      expect(trackingNotice(Tracking.fromJson(trackingRow(reason: 'none')), now).title,
          'Il rider è partito: la posizione apparirà a breve');
    });

    test('posizione recente: ora dell\'ultimo aggiornamento in ora di Roma', () {
      final t = Tracking.fromJson(trackingRow(rider: riderRow(recordedAt: '2026-12-16T19:59:10Z')));
      final n = trackingNotice(t, now);
      expect(n.title, 'Il rider è in viaggio verso di te');
      expect(n.detail, 'Ultimo aggiornamento alle 20:59');
    });

    test('posizione oltre 2 minuti: «non aggiornata da N minuti»', () {
      final t = Tracking.fromJson(trackingRow(rider: riderRow(recordedAt: '2026-12-16T19:56:30Z')));
      expect(trackingNotice(t, now).detail, 'Posizione non aggiornata da 3 minuti');
      final t2 = Tracking.fromJson(trackingRow(rider: riderRow(recordedAt: '2026-12-16T19:58:00Z')));
      expect(trackingNotice(t2, now).detail, 'Ultimo aggiornamento alle 20:58', reason: 'esattamente 2 minuti: ancora recente');
      final t3 = Tracking.fromJson(trackingRow(rider: riderRow(recordedAt: '2026-12-16T19:57:59Z')));
      expect(trackingNotice(t3, now).detail, 'Posizione non aggiornata da 2 minuti');
    });

  });

  group('nessuna mappa e nessuna coordinata (decisions §30)', () {
    String read(String path) => File(path).readAsStringSync();

    test('i sorgenti del tracciamento non hanno coordinate né mappe', () {
      final coordinates = RegExp(r"\b(lat|lng|latitude|longitude|dest|LatLng|TrackPoint|RiderFix)\b");
      final maps = RegExp(r'flutter_map|latlong2|FlutterMap|TileLayer|MAP_TILE|map_config|openstreetmap', caseSensitive: false);
      for (final f in Directory('lib/tracking').listSync().whereType<File>()) {
        final text = f.readAsStringSync().split('\n').where((l) => !l.trimLeft().startsWith('//')).join('\n');
        expect(coordinates.hasMatch(text), isFalse, reason: '${f.path}: coordinate nel tracciamento');
        expect(maps.hasMatch(text), isFalse, reason: '${f.path}: codice di mappa');
      }
    });

    test('nessuna dipendenza né file di mappa nell\'app', () {
      final pubspec = read('pubspec.yaml');
      expect(pubspec.contains('flutter_map'), isFalse);
      expect(pubspec.contains('latlong2'), isFalse);
      expect(File('lib/tracking/map_config.dart').existsSync(), isFalse);
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        final text = f.readAsStringSync();
        expect(text.contains('flutter_map'), isFalse, reason: f.path);
        expect(text.contains('latlong2'), isFalse, reason: f.path);
        expect(text.contains('MAP_TILE'), isFalse, reason: f.path);
      }
    });

    test('anche se il server mandasse coordinate, il modello non le tiene', () {
      final t = Tracking.fromJson(trackingRow(rider: legacyRiderRow(recordedAt: '2026-12-16T19:58:30+00:00')));
      expect(t.reason, isNull);
      expect(t.lastUpdate, DateTime.utc(2026, 12, 16, 19, 58, 30));
      expect(t.toString().contains('40.3'), isFalse);
      expect(t.toString().contains('18.12'), isFalse);
    });
  });
}
