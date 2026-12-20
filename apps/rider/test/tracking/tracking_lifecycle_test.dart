// Ciclo di vita della condivisione della posizione (piano Fase 3, D5): il servizio in primo piano
// (flusso del GPS finto) parte solo da un tocco e si ferma a OGNI fine. Nessuna posizione reale.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rider/core/visibility.dart';
import 'package:rider/deliveries/my_delivery_models.dart';
import 'package:rider/tracking/location_notice.dart';
import 'package:rider/tracking/position_source.dart';
import 'package:rider/tracking/tracking_controller.dart';

import '../support/delivery_fakes.dart';
import '../support/harness.dart';
import '../support/position_fakes.dart';

Future<TestApp> pumpTracking(
  WidgetTester t, {
  List<MyDelivery>? mine,
  List<String> available = const [],
  FakePositionSource? positions,
  FakeShiftRepository? shift,
  bool noticeAcked = true,
}) async {
  final repo = FakeDeliveriesRepository()
    ..mineList = mine ?? []
    ..availableList = [for (final id in available) avail(id, name: 'Cliente $id')];
  final app = await pumpRiderApp(
    t,
    userId: 'r-1',
    shift: shift ?? FakeShiftRepository(shift: shiftAt(t0)),
    deliveries: repo,
    positions: positions,
    size: const Size(412, 892),
    noticeAcked: noticeAcked,
  );
  await app.go('/deliveries');
  return app;
}

/// Una posizione «adesso» (orologio vero: i widget test non fermano DateTime.now).
Future<void> emitFresh(TestApp app, [double meters = 0]) async {
  app.positions.emit(movedFix(DateTime.now().toUtc(), meters));
  await app.tester.pump();
  await app.tester.pump();
}

Future<void> tapKey(WidgetTester t, String key) async {
  await t.ensureVisible(find.byKey(Key(key)));
  await t.pumpAndSettle();
  await t.tap(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

Future<void> claim(WidgetTester t, String id) async {
  await tapKey(t, 'available-$id');
  await tapKey(t, 'claim-confirm');
}

Future<void> complete(WidgetTester t, String paid) async {
  await tapKey(t, 'detail-complete');
  await tapKey(t, 'complete-$paid');
  await tapKey(t, 'complete-confirm');
}

void main() {
  group('partenza solo da un tocco', () {
    testWidgets('consegna in corso all\'apertura: NON parte da sola, «tocca per riprendere»', (t) async {
      final app = await pumpTracking(t, mine: [myDel('m1')]);
      expect(app.positions.listens, 0);
      expect(find.text('Condivisione ferma: tocca per riprendere'), findsOneWidget);
      await tapKey(t, 'tracking-resume');
      expect(app.positions.active, isTrue);
      expect(app.positions.lastNotice?.title, 'Consegna in corso');
      expect(app.positions.lastNotice?.text, 'La tua posizione è condivisa con il locale');
      await emitFresh(app);
      expect(app.locations.orderIds, ['m1']);
      await t.pumpAndSettle();
      expect(find.text('Posizione condivisa con il locale'), findsOneWidget);
    });

    testWidgets('la presa (un tocco) avvia la condivisione per quella consegna', (t) async {
      final app = await pumpTracking(t, available: ['a']);
      expect(app.positions.listens, 0);
      await claim(t, 'a');
      expect(app.location, '/deliveries/a');
      expect(app.positions.active, isTrue);
      await emitFresh(app);
      expect(app.locations.orderIds, ['a']);
    });

    testWidgets('app non visibile: non parte nemmeno chiamandola (Android 14)', (t) async {
      final app = await pumpTracking(t, mine: [myDel('m1')]);
      app.container.read(appForegroundProvider.notifier).set(false);
      final ok = await app.container.read(trackingControllerProvider.notifier).beginFromUserTap();
      expect(ok, isFalse);
      expect(app.positions.listens, 0);
      expect(app.positions.checks, 0, reason: 'con l\'app nascosta non si chiede nulla al sistema');
    });

    testWidgets('app nascosta mentre si controlla il permesso: non parte', (t) async {
      final app = await pumpTracking(t, mine: [myDel('m1')]);
      app.positions.checkGate = Completer<void>();
      final pending = app.container.read(trackingControllerProvider.notifier).beginFromUserTap();
      await t.pump();
      expect(app.positions.checks, 1);
      app.container.read(appForegroundProvider.notifier).set(false);
      app.positions.checkGate!.complete();
      expect(await pending, isFalse);
      expect(app.positions.listens, 0);
    });

    testWidgets('turno chiuso con una consegna rimasta in corso: niente condivisione, niente riquadro', (t) async {
      final app = await pumpTracking(t, mine: [myDel('m1')], shift: FakeShiftRepository());
      expect(find.byKey(const Key('tracking-card')), findsNothing);
      final ok = await app.container.read(trackingControllerProvider.notifier).beginFromUserTap();
      expect(ok, isFalse);
      expect(app.positions.listens, 0);
    });
  });

  group('informativa breve e permesso', () {
    testWidgets('prima presa: informativa, «Ho letto» salvato per utente; la volta dopo non si rivede', (t) async {
      final app = await pumpTracking(t, available: ['a', 'b'], noticeAcked: false);
      await claim(t, 'a');
      expect(find.byKey(const Key('location-notice')), findsOneWidget);
      expect(app.positions.listens, 0, reason: 'prima l\'informativa');
      await tapKey(t, 'location-notice-ok');
      expect(app.store.values[locationNoticeKey('r-1')], locationNoticeVersion);
      expect(app.positions.active, isTrue);
      expect(app.location, '/deliveries/a');
      await complete(t, 'cash');
      expect(app.positions.active, isFalse);
      await claim(t, 'b');
      expect(find.byKey(const Key('location-notice')), findsNothing);
      expect(app.positions.active, isTrue);
    });

    testWidgets('«Non ora»: nessuna condivisione, avviso chiaro, si consegna lo stesso', (t) async {
      final app = await pumpTracking(t, available: ['a'], noticeAcked: false);
      await claim(t, 'a');
      await tapKey(t, 'location-notice-later');
      expect(app.positions.listens, 0);
      expect(find.text('Posizione non condivisa: il locale non vede dove sei. Puoi consegnare lo stesso.'),
          findsOneWidget);
      await complete(t, 'pos');
      expect(app.deliveries.completeCalls, [('a', 'pos')]);
      expect(app.positions.listens, 0);
    });

    testWidgets('permesso negato: spiegazione, richiesta, avviso; si consegna lo stesso', (t) async {
      final ps = FakePositionSource(access: LocationAccess.denied);
      final app = await pumpTracking(t, mine: [myDel('m1')], positions: ps);
      await tapKey(t, 'tracking-resume');
      expect(find.byKey(const Key('location-explainer')), findsOneWidget);
      await tapKey(t, 'location-explainer-ok');
      expect(ps.requests, 1);
      expect(ps.active, isFalse);
      expect(find.text('Posizione non condivisa: il locale non vede dove sei. Puoi consegnare lo stesso.'),
          findsWidgets);
      await t.tap(find.byKey(const Key('mine-m1')));
      await t.pumpAndSettle();
      await complete(t, 'cash');
      expect(app.deliveries.completeCalls, [('m1', 'cash')]);
    });

    testWidgets('permesso concesso dopo la spiegazione: parte', (t) async {
      final ps = FakePositionSource(access: LocationAccess.denied, afterRequest: LocationAccess.granted);
      await pumpTracking(t, mine: [myDel('m1')], positions: ps);
      await tapKey(t, 'tracking-resume');
      await tapKey(t, 'location-explainer-ok');
      expect(ps.active, isTrue);
    });

    testWidgets('permesso bloccato: «Apri le impostazioni»', (t) async {
      final ps = FakePositionSource(access: LocationAccess.deniedForever);
      await pumpTracking(t, mine: [myDel('m1')], positions: ps);
      await tapKey(t, 'tracking-resume');
      expect(ps.requests, 0);
      await tapKey(t, 'tracking-openAppSettings');
      expect(ps.appSettings, 1);
      expect(ps.active, isFalse);
    });

    testWidgets('posizione del telefono spenta: «Accendi la posizione»', (t) async {
      final ps = FakePositionSource(access: LocationAccess.serviceOff);
      await pumpTracking(t, mine: [myDel('m1')], positions: ps);
      await tapKey(t, 'tracking-resume');
      await tapKey(t, 'tracking-openLocationSettings');
      expect(ps.locationSettings, 1);
      expect(ps.active, isFalse);
    });

    testWidgets('solo posizione approssimata: avviso', (t) async {
      final ps = FakePositionSource(precise: false);
      await pumpTracking(t, mine: [myDel('m1')], positions: ps);
      await tapKey(t, 'tracking-resume');
      expect(find.byKey(const Key('tracking-approximate')), findsOneWidget);
    });
  });

  group('si ferma a ogni fine', () {
    Future<TestApp> sharing(WidgetTester t, {List<MyDelivery>? mine}) async {
      final app = await pumpTracking(t, mine: mine ?? [myDel('m1')]);
      await tapKey(t, 'tracking-resume');
      expect(app.positions.active, isTrue);
      return app;
    }

    testWidgets('«Consegnata»: servizio fermo subito, nessun invio dopo', (t) async {
      final app = await sharing(t);
      await t.tap(find.byKey(const Key('mine-m1')));
      await t.pumpAndSettle();
      await complete(t, 'cash');
      expect(app.positions.active, isFalse);
      await emitFresh(app);
      expect(app.locations.pushes, isEmpty);
    });

    testWidgets('«Rilascia»: servizio fermo', (t) async {
      final app = await sharing(t);
      await t.tap(find.byKey(const Key('mine-m1')));
      await t.pumpAndSettle();
      await tapKey(t, 'detail-release');
      await tapKey(t, 'release-confirm');
      expect(app.deliveries.releaseCalls, ['m1']);
      expect(app.positions.active, isFalse);
    });

    testWidgets('«Rilascia» riuscito ma la rilettura delle consegne fallisce: servizio fermo subito (m-1)', (t) async {
      final app = await sharing(t);
      await t.tap(find.byKey(const Key('mine-m1')));
      await t.pumpAndSettle();
      // Da qui in poi ogni rilettura fallisce: l'elenco locale dice ancora «m1 in corso».
      app.deliveries.mineError = FakeSocketException();
      await tapKey(t, 'detail-release');
      await tapKey(t, 'release-confirm');
      expect(app.deliveries.releaseCalls, ['m1']);
      expect(app.positions.active, isFalse, reason: 'markEnded ferma la condivisione senza aspettare la rilettura');
      await emitFresh(app);
      expect(app.locations.pushes, isEmpty);
    });

    testWidgets('annullata dal locale (rilettura): servizio fermo', (t) async {
      final app = await sharing(t);
      app.deliveries.mineList = [myDel('m1', status: DeliveryStatus.annullato, phone: null, notes: null)];
      await t.pump(const Duration(seconds: 13));
      await t.pumpAndSettle();
      expect(app.positions.active, isFalse);
    });

    testWidgets('turno chiuso dal locale: servizio fermo', (t) async {
      final app = await sharing(t);
      app.shift.shift = null;
      await t.pump(const Duration(seconds: 31));
      await t.pumpAndSettle();
      expect(app.positions.active, isFalse);
    });

    testWidgets('il server dice not_in_delivery: servizio fermo e consegne rilette', (t) async {
      final app = await sharing(t);
      app.locations.error = rpcError('not_in_delivery');
      final before = app.deliveries.mineCalls;
      await emitFresh(app);
      await t.pumpAndSettle();
      expect(app.positions.active, isFalse);
      expect(app.deliveries.mineCalls, greaterThan(before));
      expect(find.text('La consegna non è più in corso: condivisione fermata'), findsOneWidget);
    });

    testWidgets('uscita: servizio fermo PRIMA di signOut', (t) async {
      final app = await sharing(t);
      // Il locale ha già chiuso la consegna sul server (l'app non l'ha ancora riletta): si può uscire.
      app.deliveries.mineList.clear();
      app.auth.signOutGate = Completer<void>();
      await app.go('/profile');
      await tapSignOut(t);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('exit-anyway'))); // il turno è aperto: «Esci lo stesso»
      for (var i = 0; i < 50 && !app.auth.log.entries.contains('signOut'); i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(app.auth.log.entries, contains('signOut'));
      expect(app.positions.active, isFalse, reason: 'fermo prima che signOut finisca');
      app.auth.signOutGate!.complete();
      await t.pumpAndSettle();
      expect(app.positions.active, isFalse);
    });

    testWidgets('cambio di utente: servizio fermo', (t) async {
      final app = await sharing(t);
      app.auth.emitRaw('c-1');
      await t.pumpAndSettle();
      expect(app.positions.active, isFalse);
    });

    testWidgets('cambio di utente verso un altro rider (stessi dati): servizio fermo, riparte solo da un tocco', (t) async {
      final app = await sharing(t);
      app.auth.emitRaw('r-2');
      await t.pumpAndSettle();
      expect(app.positions.active, isFalse);
      expect(app.positions.listens, 1);
    });

    testWidgets('il sistema chiude il servizio: «tocca per riprendere» e si riprende con un tocco', (t) async {
      final app = await sharing(t);
      await app.positions.end();
      await t.pumpAndSettle();
      expect(find.text('Condivisione ferma: tocca per riprendere'), findsOneWidget);
      await tapKey(t, 'tracking-resume');
      expect(app.positions.active, isTrue);
      expect(app.positions.listens, 2);
    });
  });

  group('più consegne (giro)', () {
    testWidgets('solo la corrente; «Segna come prossima» sposta l\'invio; a fine consegna passa all\'altra', (t) async {
      final app = await pumpTracking(t, mine: [myDel('m1'), myDel('m2', name: 'Anna Verdi')]);
      expect(find.byKey(const Key('next-m1')), findsOneWidget);
      await tapKey(t, 'tracking-resume');
      await emitFresh(app);
      expect(app.locations.orderIds, ['m1']);

      await tapKey(t, 'mine-m2');
      expect(find.byKey(const Key('detail-not-next')), findsOneWidget);
      await tapKey(t, 'detail-make-next');
      expect(find.byKey(const Key('tracking-card')), findsOneWidget);
      await emitFresh(app, 1);
      expect(app.locations.orderIds, ['m1', 'm2']);

      await complete(t, 'pos');
      expect(app.positions.active, isTrue, reason: 'resta acceso per la consegna che rimane');
      expect(app.positions.listens, 1);
      await emitFresh(app, 2);
      expect(app.locations.orderIds, ['m1', 'm2', 'm1']);
      expect(app.locations.orderIds.where((id) => id == 'm2'), hasLength(1));
    });
  });

  group('privacy sul telefono', () {
    testWidgets('nessuna posizione nell\'archivio del telefono né nei log', (t) async {
      final logs = <String>[];
      final old = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) => logs.add(m ?? '');
      addTearDown(() => debugPrint = old);
      final app = await pumpTracking(t, available: ['a'], noticeAcked: false);
      await claim(t, 'a');
      await tapKey(t, 'location-notice-ok');
      app.locations.error = FakeSocketException();
      await emitFresh(app);
      app.locations.error = rpcError('not_in_delivery');
      await emitFresh(app, 500);
      await t.pumpAndSettle();
      final everything = [...app.store.values.keys, ...app.store.values.values, ...logs];
      for (final s in everything) {
        expect(s, isNot(contains('40.30')), reason: s);
        expect(s, isNot(contains('18.13')), reason: s);
        expect(s, isNot(contains('Cliente a')), reason: s);
        expect(s, isNot(contains('333 1234567')), reason: s);
      }
    });
  });
}
