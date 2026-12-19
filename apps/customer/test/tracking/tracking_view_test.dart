import 'package:customer/tracking/tracking_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
}) async {
  final orders = FakeOrdersRepository()..rows = [orderRow(status: status, type: type, promised: '2026-12-16T20:30:00+00:00')];
  final app = await pumpCustomerApp(tester,
      userId: 'u-1',
      orders: orders,
      tracking: tracking);
  await app.go('/orders/$order1Id');
  return app;
}

void main() {
  group('Tracciamento nel dettaglio (E1)', () {
    testWidgets('riquadro testuale con l\'ora dell\'ultimo aggiornamento: nessuna mappa, nessuna coordinata', (tester) async {
      final tracking = FakeTrackingRepository()..row = trackingRow(rider: riderRow(recordedAt: '2026-12-16T19:59:10Z'));
      await openDelivery(tester, tracking: tracking);
      expect(tracking.calls, [order1Id]);
      expect(find.text('Il rider è in viaggio verso di te'), findsOneWidget);
      expect(find.text('Ultimo aggiornamento alle 20:59'), findsOneWidget);
      expect(find.byKey(const Key('tracking-view')), findsOneWidget);
      // Nessuna mappa, nessun segnaposto, nessuna coordinata o distanza a schermo.
      expect(find.byKey(const Key('tracking-rider')), findsNothing);
      expect(find.byKey(const Key('tracking-dest')), findsNothing);
      expect(find.byKey(const Key('map-attribution-link')), findsNothing);
      expect(find.textContaining('40.3'), findsNothing);
      expect(find.textContaining('18.1'), findsNothing);
      expect(find.textContaining(RegExp(r'\d+(,\d+)? ?(km|m)\b')), findsNothing, reason: 'nessuna distanza');
      expect(find.textContaining('OpenStreetMap'), findsNothing);
    });

    testWidgets('posizione nascosta dal server: testi dei motivi, nessun marker del rider', (tester) async {
      final tracking = FakeTrackingRepository()..row = trackingRow(reason: 'other_delivery_first');
      await openDelivery(tester, tracking: tracking);
      expect(find.text("Il rider ha un'altra consegna prima della tua"), findsOneWidget);
      expect(find.textContaining('Ultimo aggiornamento'), findsNothing, reason: 'con un altro ordine in corso nessun dato di posizione');

      tracking.row = trackingRow(reason: 'none', dest: null);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Il rider è partito: la posizione apparirà a breve'), findsOneWidget);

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

    testWidgets('polling (override di prova: 5 s); fermo con la schermata nascosta, riparte al ritorno', (tester) async {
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

    testWidgets('l\'intervallo predefinito è 15 s (senza mappa basta l\'ora dell\'ultimo aggiornamento)', (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(trackingPollIntervalProvider), const Duration(seconds: 15));
    });

    testWidgets('errore di lettura: avviso semplice, nessun testo del server', (tester) async {
      final tracking = FakeTrackingRepository()..error = rpcError('boom interno');
      await openDelivery(tester, tracking: tracking);
      expect(find.textContaining('boom'), findsNothing);
      expect(find.text('Non riusciamo a leggere la posizione del rider'), findsOneWidget);
    });
  });
}
