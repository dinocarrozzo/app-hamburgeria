import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rider/push/foreground_alarm.dart';
import 'package:rider/push/messaging_facade.dart';
import 'package:rider/push/push_open.dart';

import '../support/delivery_fakes.dart' show FakeShiftRepository, shiftAt, t0;
import '../support/fakes.dart';
import '../support/harness.dart';

const _order = '3f2b8c1e-5d4a-4e7b-9a10-1c2d3e4f5a6b';

void main() {
  group('parseRiderPush: dati del messaggio', () {
    test('i quattro tipi dei rider', () {
      for (final (wire, kind) in [
        ('delivery_available', RiderPushKind.available),
        ('delivery_waiting', RiderPushKind.waiting),
        ('delivery_cancelled', RiderPushKind.cancelled),
        ('delivery_released', RiderPushKind.released),
      ]) {
        final p = parseRiderPush({'kind': wire, 'order_id': _order})!;
        expect(p.kind, kind);
        expect(p.orderId, _order);
      }
      expect(RiderPushKind.available.alarm, isTrue);
      expect(RiderPushKind.waiting.alarm, isTrue);
      expect(RiderPushKind.cancelled.alarm, isFalse);
      expect(RiderPushKind.released.alarm, isFalse);
    });

    test('tipo sconosciuto, dello staff o dei clienti -> nulla', () {
      for (final kind in ['new_order', 'order_unseen', 'order_status', 'rider_near', 'campaign_promotion', 'boh', '', null, 42]) {
        expect(parseRiderPush({'kind': kind, 'order_id': _order}), isNull, reason: '$kind');
      }
      expect(parseRiderPush({}), isNull);
    });

    test("order_id non valido -> nulla (mai un allarme per un id inventato)", () {
      for (final id in ['', 'abc', '../../x', _order.substring(1), '$_order-x', null, 7, "'; drop table orders;--"]) {
        expect(parseRiderPush({'kind': 'delivery_available', 'order_id': id}), isNull, reason: '$id');
      }
      expect(parseRiderPush({'kind': 'delivery_available', 'order_id': ' ${_order.toUpperCase()} '})!.orderId, _order);
    });
  });

  group('routeForRiderPush', () {
    test('allarmi -> elenco; annullo e riassegnazione -> elenco con avviso', () {
      expect(routeForRiderPush({'kind': 'delivery_available', 'order_id': _order}), '/deliveries');
      expect(routeForRiderPush({'kind': 'delivery_waiting', 'order_id': _order}), '/deliveries');
      expect(routeForRiderPush({'kind': 'delivery_cancelled', 'order_id': _order}),
          '/deliveries?notice=cancelled&order=$_order');
      expect(routeForRiderPush({'kind': 'delivery_released', 'order_id': _order}),
          '/deliveries?notice=released&order=$_order');
    });

    test('tutto il resto -> pagina iniziale', () {
      expect(routeForRiderPush({'kind': 'new_order', 'order_id': _order}), '/');
      expect(routeForRiderPush({}), '/');
    });
  });

  group('tocchi e messaggi nella app', () {
    testWidgets('tocco con l\'app aperta: va all\'elenco', (t) async {
      final m = FakeMessaging();
      final app = await pumpRiderApp(t, userId: 'r-1', messaging: m);
      expect(app.location, '/shift');
      m.opened.add({'kind': 'delivery_available', 'order_id': _order});
      await t.pumpAndSettle();
      expect(app.location, '/deliveries');
    });

    testWidgets('tocco su annullo: elenco con avviso sulla consegna', (t) async {
      final m = FakeMessaging();
      final app = await pumpRiderApp(t, userId: 'r-1', messaging: m);
      m.opened.add({'kind': 'delivery_cancelled', 'order_id': _order});
      await t.pumpAndSettle();
      expect(app.location, '/deliveries?notice=cancelled&order=$_order');
    });

    testWidgets('app chiusa: il messaggio che l\'ha avviata si apre dopo lo splash', (t) async {
      final m = FakeMessaging(initial: {'kind': 'delivery_waiting', 'order_id': _order});
      final app = await pumpRiderApp(t, userId: 'r-1', messaging: m);
      expect(app.location, '/deliveries');
      expect(m.initialReads, 1);
    });

    testWidgets('app chiusa e nessuna sessione: accesso, poi la destinazione', (t) async {
      final m = FakeMessaging(initial: {'kind': 'delivery_available', 'order_id': _order});
      final app = await pumpRiderApp(t, messaging: m);
      expect(app.location, '/login?next=%2Fdeliveries');
    });

    testWidgets('tipo sconosciuto o dati non validi: nessuna navigazione', (t) async {
      final m = FakeMessaging();
      final app = await pumpRiderApp(t, userId: 'r-1', messaging: m);
      m.opened.add({'kind': 'new_order', 'order_id': _order});
      m.opened.add({'kind': 'delivery_available', 'order_id': 'non-un-uuid'});
      await t.pumpAndSettle();
      expect(app.location, '/shift');
    });

    testWidgets('app aperta, avviso di nuova consegna: parte l\'allarme interno, non quello di sistema', (t) async {
      final m = FakeMessaging();
      final app = await pumpRiderApp(t, userId: 'r-1', messaging: m, shift: FakeShiftRepository(shift: shiftAt(t0)));
      m.foreground.add(const PushMessage(
          data: {'kind': 'delivery_available', 'order_id': _order}, title: 'Nuova consegna', body: 'x'));
      await t.pump();
      await t.pump();
      expect(find.byKey(const Key('alarm-banner')), findsOneWidget);
      expect(find.text('Nuova consegna disponibile'), findsOneWidget);
      expect(app.player.starts, 1);
      expect(app.container.read(foregroundAlarmProvider).orderIds, {_order});
      expect(app.container.read(riderPushSignalProvider)!.push.kind, RiderPushKind.available);
      await t.tap(find.byKey(const Key('alarm-silence')));
      await t.pump();
      expect(find.byKey(const Key('alarm-banner')), findsNothing);
      expect(app.player.playing, isFalse);
    });

    testWidgets('«Vedi» ferma il suono e apre l\'elenco', (t) async {
      final m = FakeMessaging();
      final app = await pumpRiderApp(t, userId: 'r-1', messaging: m, shift: FakeShiftRepository(shift: shiftAt(t0)));
      m.foreground.add(const PushMessage(data: {'kind': 'delivery_waiting', 'order_id': _order}));
      await t.pump();
      await t.pump();
      await t.tap(find.byKey(const Key('alarm-see')));
      await t.pumpAndSettle();
      expect(app.location, '/deliveries');
      expect(app.player.playing, isFalse);
      expect(find.byKey(const Key('alarm-banner')), findsNothing);
    });

    testWidgets('annullo o riassegnazione con l\'app aperta: l\'allarme di quella consegna finisce e compare l\'avviso', (t) async {
      final m = FakeMessaging();
      final app = await pumpRiderApp(t, userId: 'r-1', messaging: m, shift: FakeShiftRepository(shift: shiftAt(t0)));
      m.foreground.add(const PushMessage(data: {'kind': 'delivery_available', 'order_id': _order}));
      await t.pump();
      expect(app.player.playing, isTrue);
      m.foreground.add(const PushMessage(
          data: {'kind': 'delivery_cancelled', 'order_id': _order}, title: 'Consegna annullata', body: 'Non portarla'));
      await t.pump();
      await t.pump();
      expect(app.player.playing, isFalse);
      expect(find.byKey(const Key('alarm-banner')), findsNothing);
      expect(find.byKey(const Key('push-banner')), findsOneWidget);
      expect(find.text('Consegna annullata'), findsOneWidget);
    });

    testWidgets('turno chiuso: l\'allarme in primo piano non suona (m-6), con turno aperto sì', (t) async {
      final m = FakeMessaging();
      final shift = FakeShiftRepository();
      final app = await pumpRiderApp(t, userId: 'r-1', messaging: m, shift: shift);
      m.foreground.add(const PushMessage(data: {'kind': 'delivery_available', 'order_id': _order}));
      await t.pump();
      await t.pump();
      expect(app.player.starts, 0);
      expect(find.byKey(const Key('alarm-banner')), findsNothing);
    });

    testWidgets('messaggi di altri tipi in primo piano: nessun suono', (t) async {
      final m = FakeMessaging();
      final app = await pumpRiderApp(t, userId: 'r-1', messaging: m);
      m.foreground.add(const PushMessage(data: {'kind': 'new_order', 'order_id': _order}));
      m.foreground.add(const PushMessage(data: {'kind': 'delivery_available', 'order_id': 'x'}));
      await t.pump();
      expect(app.player.starts, 0);
      expect(find.byKey(const Key('alarm-banner')), findsNothing);
    });

    testWidgets('un account non rider non fa mai suonare l\'allarme', (t) async {
      final m = FakeMessaging();
      final app = await pumpRiderApp(t, userId: 'c-1', messaging: m);
      m.foreground.add(const PushMessage(data: {'kind': 'delivery_available', 'order_id': _order}));
      await t.pump();
      expect(app.player.starts, 0);
      expect(find.byKey(const Key('alarm-banner')), findsNothing);
    });

    testWidgets('l\'allarme interno finisce da solo dopo la durata massima', (t) async {
      final m = FakeMessaging();
      final app = await pumpRiderApp(t, userId: 'r-1', messaging: m, shift: FakeShiftRepository(shift: shiftAt(t0)), alarmMax: const Duration(seconds: 45));
      m.foreground.add(const PushMessage(data: {'kind': 'delivery_available', 'order_id': _order}));
      await t.pump();
      await t.pump();
      await t.pump(const Duration(seconds: 44));
      expect(find.byKey(const Key('alarm-banner')), findsOneWidget);
      await t.pump(const Duration(seconds: 2));
      expect(find.byKey(const Key('alarm-banner')), findsNothing);
      expect(app.player.playing, isFalse);
    });
  });
}
