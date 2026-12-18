import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import '../support/orders_fakes.dart';
import '../support/tracking_fakes.dart';

Finder key(String k) => find.byKey(Key(k));

/// App con un ordine `in_consegna` (o [status]) aperto sul dettaglio.
Future<TestApp> openDelivery(
  WidgetTester tester, {
  String status = 'in_consegna',
  String type = 'delivery',
  FakeTrackingRepository? tracking,
  String tileUrl = '',
  String tileAttribution = '',
  FakeTileProvider? tiles,
}) async {
  final orders = FakeOrdersRepository()..rows = [orderRow(status: status, type: type, promised: '2026-12-16T20:30:00+00:00')];
  final app = await pumpCustomerApp(tester,
      userId: 'u-1',
      orders: orders,
      tracking: tracking,
      tileUrl: tileUrl,
      tileAttribution: tileAttribution,
      tiles: tiles);
  await app.go('/orders/$order1Id');
  return app;
}

void main() {
  group('Tracciamento nel dettaglio (E1)', () {
    testWidgets('senza configurazione della mappa: riquadro testuale, nessuna tessera richiesta', (tester) async {
      final tracking = FakeTrackingRepository()..row = trackingRow(rider: riderRow(recordedAt: '2026-12-16T19:59:10Z'));
      final app = await openDelivery(tester, tracking: tracking);
      expect(tracking.calls, [order1Id]);
      expect(find.byType(FlutterMap), findsNothing);
      expect(app.tiles.requested, isEmpty);
      expect(find.text('Il rider è in viaggio verso di te'), findsOneWidget);
      expect(find.text('Ultimo aggiornamento alle 20:59'), findsOneWidget);
    });

    testWidgets('server pubblico di OpenStreetMap configurato: nessuna mappa, nessuna tessera', (tester) async {
      final tracking = FakeTrackingRepository()..row = trackingRow(rider: riderRow());
      final app = await openDelivery(tester,
          tracking: tracking, tileUrl: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png');
      expect(find.byType(FlutterMap), findsNothing);
      expect(app.tiles.requested, isEmpty);
      expect(find.text('Il rider è in viaggio verso di te'), findsOneWidget);
    });

    testWidgets('con configurazione valida: mappa con rider, destinazione e attribuzione cliccabile', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final tracking = FakeTrackingRepository()..row = trackingRow(rider: riderRow(recordedAt: '2026-12-16T19:59:10Z'));
      final app = await openDelivery(tester, tracking: tracking, tileUrl: validTileUrl, tileAttribution: '© MapTiler');
      expect(find.byType(FlutterMap), findsOneWidget);
      expect(app.tiles.requested, isNotEmpty);
      expect(key('tracking-rider'), findsOneWidget);
      expect(key('tracking-dest'), findsOneWidget);
      expect(find.text('Ultimo aggiornamento alle 20:59'), findsOneWidget);
      final attribution = key('map-attribution-link');
      await tester.ensureVisible(attribution);
      expect(find.textContaining('© OpenStreetMap contributors'), findsOneWidget);
      expect(find.textContaining('© MapTiler'), findsOneWidget);
      expect(tester.getSemantics(attribution), isSemantics(isLink: true, hasTapAction: true));
      await tester.tap(attribution);
      await tester.pump();
      expect(app.opener.opened.single.toString(), 'https://www.openstreetmap.org/copyright');
    });

    testWidgets('tessere che non si caricano (3 errori): ripiego al riquadro testuale', (tester) async {
      final tracking = FakeTrackingRepository()..row = trackingRow(rider: riderRow());
      await openDelivery(tester, tracking: tracking, tileUrl: validTileUrl, tiles: FakeTileProvider(broken: true));
      await tester.pumpAndSettle();
      expect(find.byType(FlutterMap), findsNothing);
      expect(find.text('Il rider è in viaggio verso di te'), findsOneWidget);
    });

    testWidgets('posizione nascosta dal server: testi dei motivi, nessun marker del rider', (tester) async {
      final tracking = FakeTrackingRepository()..row = trackingRow(reason: 'other_delivery_first');
      await openDelivery(tester, tracking: tracking, tileUrl: validTileUrl);
      expect(find.text("Il rider ha un'altra consegna prima della tua"), findsOneWidget);
      expect(key('tracking-rider'), findsNothing);
      expect(key('tracking-dest'), findsOneWidget, reason: 'solo la destinazione');

      tracking.row = trackingRow(reason: 'none', dest: null);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Il rider è partito: la posizione apparirà a breve'), findsOneWidget);
      expect(find.byType(FlutterMap), findsNothing, reason: 'nessun punto da mostrare');

      tracking.row = trackingRow(reason: 'stale');
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Posizione non aggiornata'), findsOneWidget);
    });

    testWidgets('posizione vecchia di oltre 2 minuti: «non aggiornata da N minuti»', (tester) async {
      final tracking = FakeTrackingRepository()..row = trackingRow(rider: riderRow(recordedAt: '2026-12-16T19:55:00Z'));
      await openDelivery(tester, tracking: tracking);
      expect(find.text('Posizione non aggiornata da 5 minuti'), findsOneWidget);
    });

    testWidgets('polling ogni 5 s; fermo con la schermata nascosta, riparte al ritorno', (tester) async {
      final tracking = FakeTrackingRepository()..row = trackingRow(rider: riderRow());
      final app = await openDelivery(tester, tracking: tracking);
      expect(tracking.calls, hasLength(1));
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(tracking.calls, hasLength(2));
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(tracking.calls, hasLength(3));

      // Altra sezione della barra in basso: il dettaglio resta in vita ma non è visibile.
      await app.go('/menu');
      final hidden = tracking.calls.length;
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(tracking.calls, hasLength(hidden));

      await app.go('/orders/$order1Id');
      expect(tracking.calls.length, greaterThan(hidden), reason: 'al ritorno si rilegge subito');
      final back = tracking.calls.length;
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(tracking.calls.length, back + 1);
    });

    testWidgets('app in background: polling fermo', (tester) async {
      final tracking = FakeTrackingRepository()..row = trackingRow(rider: riderRow());
      await openDelivery(tester, tracking: tracking);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      final before = tracking.calls.length;
      await tester.pump(const Duration(seconds: 30));
      expect(tracking.calls, hasLength(before));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tracking.calls.length, before + 1);
    });

    testWidgets('lo stato cambia nel dettaglio (consegnato): il tracciamento si ferma', (tester) async {
      final tracking = FakeTrackingRepository()..row = trackingRow(rider: riderRow());
      final app = await openDelivery(tester, tracking: tracking);
      app.orders.rows.first['status'] = 'completato';
      // Il tracciamento continua a dare una posizione: conta lo stato letto dal dettaglio.
      app.orders.changesController.add(null);
      await tester.pumpAndSettle();
      expect(find.text('Completato'), findsWidgets);
      final after = tracking.calls.length;
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(tracking.calls, hasLength(after));
      expect(find.text('Il rider è in viaggio verso di te'), findsNothing);
    });

    testWidgets('prima della consegna e per l\'asporto: nessuna lettura della posizione', (tester) async {
      final tracking = FakeTrackingRepository();
      await openDelivery(tester, status: 'pronto', tracking: tracking);
      await tester.pump(const Duration(seconds: 15));
      expect(tracking.calls, isEmpty);
    });

    testWidgets('errore di lettura: avviso semplice, nessun testo del server', (tester) async {
      final tracking = FakeTrackingRepository()..error = rpcError('boom interno');
      await openDelivery(tester, tracking: tracking);
      expect(find.textContaining('boom'), findsNothing);
      expect(find.text('Non riusciamo a leggere la posizione del rider'), findsOneWidget);
    });
  });
}
