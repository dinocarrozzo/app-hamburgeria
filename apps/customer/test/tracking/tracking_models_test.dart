import 'dart:io';

import 'package:customer/core/rome_time.dart';
import 'package:customer/orders/orders_models.dart';
import 'package:customer/tracking/map_config.dart';
import 'package:customer/tracking/tracking_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/tracking_fakes.dart';

void main() {
  group('Tracking.fromJson (my_order_tracking, 0019 + §20.1)', () {
    test('posizione visibile: reason null, rider e destinazione', () {
      final t = Tracking.fromJson(trackingRow(rider: riderRow(recordedAt: '2026-12-16T19:58:30+00:00')));
      expect(t.status, OrderStatus.inConsegna);
      expect(t.reason, isNull);
      expect(t.rider!.lat, 40.31);
      expect(t.rider!.lng, 18.12);
      expect(t.rider!.recordedAt, DateTime.utc(2026, 12, 16, 19, 58, 30));
      expect(t.dest!.lat, 40.3);
      expect(t.dest!.lng, 18.13);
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
      expect(t.rider, isNull);
    });

    test('reason null ma posizione assente o rovinata -> none', () {
      expect(Tracking.fromJson(trackingRow()).reason, TrackingReason.none);
      final bad = Tracking.fromJson(trackingRow(rider: {'lat': 'x', 'lng': 18, 'recorded_at': '2026-12-16T19:58:30Z'}));
      expect((bad.rider, bad.reason), (null, TrackingReason.none));
      final out = Tracking.fromJson(trackingRow(rider: {'lat': 140, 'lng': 18, 'recorded_at': '2026-12-16T19:58:30Z'}));
      expect(out.rider, isNull);
      final noTime = Tracking.fromJson(trackingRow(rider: {'lat': 40, 'lng': 18}));
      expect(noTime.rider, isNull);
    });

    test('destinazione assente o incompleta -> null', () {
      expect(Tracking.fromJson(trackingRow(dest: null)).dest, isNull);
      expect(Tracking.fromJson(trackingRow(dest: {'lat': 40.3})).dest, isNull);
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

  group('parseMapTileConfig (copiato dall\'admin)', () {
    test('valida: https con {z} {x} {y}', () {
      final c = parseMapTileConfig(' $validTileUrl ', ' © MapTiler ');
      expect((c.urlTemplate, c.providerAttribution, c.problem), (validTileUrl, '© MapTiler', null));
    });
    test('mancante -> nessuna mappa (mai il server pubblico OSM come predefinito)', () {
      expect(parseMapTileConfig('', '').problem, MapConfigProblem.missing);
      expect(parseMapTileConfig('', '').urlTemplate, isNull);
    });
    test('non valida: http, segnaposto mancanti', () {
      expect(parseMapTileConfig('http://t.example.com/{z}/{x}/{y}.png', '').problem, MapConfigProblem.invalid);
      expect(parseMapTileConfig('https://t.example.com/{z}/{x}.png', '').problem, MapConfigProblem.invalid);
    });
    test('server pubblico di OpenStreetMap rifiutato (uso commerciale)', () {
      for (final u in [
        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
        'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',
        'https://a.TILE.OpenStreetMap.org/{z}/{x}/{y}.png',
        'https://tile.openstreetmap.org./{z}/{x}/{y}.png',
        'https://tile.openstreetmap.org:443/{z}/{x}/{y}.png',
        'https://tile.osm.org/{z}/{x}/{y}.png',
        'https://osm.org/{z}/{x}/{y}.png',
        'https://tile.openstreetmap.de/{z}/{x}/{y}.png',
        'https://{s}.tile.openstreetmap.fr/osmfr/{z}/{x}/{y}.png',
      ]) {
        final c = parseMapTileConfig(u, '');
        expect((c.problem, c.urlTemplate), (MapConfigProblem.publicOsm, null), reason: u);
      }
    });
    test('autorità ambigue rifiutate: credenziali, caratteri codificati, host vuoto', () {
      for (final u in [
        'https://x@tile.openstreetmap.org/{z}/{x}/{y}.png',
        'https://tile%2eopenstreetmap.org/{z}/{x}/{y}.png',
        'https://:443/{z}/{x}/{y}.png',
        'https://./{z}/{x}/{y}.png',
      ]) {
        expect(parseMapTileConfig(u, '').problem, MapConfigProblem.invalid, reason: u);
      }
    });
    test('fornitori legittimi accettati', () {
      for (final u in [
        'https://api.maptiler.com/maps/streets/{z}/{x}/{y}.png?key=abc',
        'https://{s}.tiles.example.com:8443/{z}/{x}/{y}.png',
        'https://openstreetmapper.example.com/{z}/{x}/{y}.png',
      ]) {
        expect(parseMapTileConfig(u, '').problem, isNull, reason: u);
      }
    });
  });
}
