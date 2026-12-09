import 'package:admin/push/notification_router.dart';
import 'package:admin/push/push_open.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_messaging.dart';

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  group('parseStaffPushOpen', () {
    const ok = 'aaaaaaaa-0000-0000-0000-000000000001';
    final cases = <String, (Map<String, dynamic>, String?)>{
      'new_order valido': ({'kind': 'new_order', 'order_id': ok, 'location_id': 'l1'}, ok),
      'order_unseen valido': ({'kind': 'order_unseen', 'order_id': ok}, ok),
      'tipo cliente (order_accepted)': ({'kind': 'order_accepted', 'order_id': ok}, null),
      'tipo cliente (order_status)': ({'kind': 'order_status', 'order_id': ok, 'status': 'pronto'}, null),
      'tipo sconosciuto': ({'kind': 'promo', 'order_id': ok}, null),
      'kind mancante': ({'order_id': ok}, null),
      'kind non stringa': ({'kind': 1, 'order_id': ok}, null),
      'kind con maiuscole': ({'kind': 'NEW_ORDER', 'order_id': ok}, null),
      'order_id mancante': ({'kind': 'new_order'}, null),
      'order_id vuoto': ({'kind': 'new_order', 'order_id': ''}, null),
      'order_id di soli spazi': ({'kind': 'new_order', 'order_id': '   '}, null),
      'order_id con spazi attorno: restituito ripulito': ({'kind': 'new_order', 'order_id': '  $ok\n'}, ok),
      'order_id null': ({'kind': 'new_order', 'order_id': null}, null),
      'order_id numero': ({'kind': 'new_order', 'order_id': 42}, null),
      'order_id lista': ({'kind': 'new_order', 'order_id': [ok]}, null),
      'order_id mappa annidata': ({'kind': 'new_order', 'order_id': {'id': ok}}, null),
      'kind mappa annidata': ({'kind': {'v': 'new_order'}, 'order_id': ok}, null),
      'mappa vuota': (<String, dynamic>{}, null),
    };
    cases.forEach((name, c) {
      test(name, () => expect(parseStaffPushOpen(c.$1), c.$2));
    });
  });

  group('PushOpenBinder: tap sulla notifica -> NotificationRouter', () {
    late FakeMessaging messaging;
    late NotificationRouter router;
    late List<String> opened;
    late List<String> logs;

    setUp(() {
      logs = [];
      messaging = FakeMessaging();
      router = NotificationRouter();
      opened = [];
      router.openOrderRequests.listen(opened.add);
      addTearDown(router.dispose);
    });

    test('messaggio iniziale (avvio a freddo da notifica) -> openOrder', () async {
      messaging.initialMessage = {'kind': 'new_order', 'order_id': 'o-1'};
      final binding = PushOpenBinder.bind(messaging, router, log: logs.add);
      addTearDown(binding.cancel);
      await _flush();
      expect(opened, ['o-1']);
    });

    test('tap con app in background (onMessageOpenedApp) -> openOrder; altri tipi ignorati', () async {
      final binding = PushOpenBinder.bind(messaging, router, log: logs.add);
      addTearDown(binding.cancel);
      messaging.opened.add({'kind': 'order_unseen', 'order_id': 'o-2'});
      messaging.opened.add({'kind': 'order_accepted', 'order_id': 'o-3'});
      messaging.opened.add({'kind': 'new_order', 'order_id': 7});
      await _flush();
      expect(opened, ['o-2']);
    });

    test('messaggi in primo piano (onMessage) NON aprono nulla', () async {
      final binding = PushOpenBinder.bind(messaging, router, log: logs.add);
      addTearDown(binding.cancel);
      messaging.foreground.add({'kind': 'new_order', 'order_id': 'o-9'});
      await _flush();
      expect(opened, isEmpty);
    });

    test('messaggio iniziale nullo o che lancia: nessun errore, nessuna apertura', () async {
      final b1 = PushOpenBinder.bind(messaging, router, log: logs.add);
      messaging.initialError = StateError('boom');
      final b2 = PushOpenBinder.bind(messaging, router, log: logs.add);
      await _flush();
      b1.cancel();
      b2.cancel();
      expect(opened, isEmpty);
      expect(logs.single, contains('messaggio iniziale'));
    });

    test('dopo cancel i tap non arrivano più al router', () async {
      final binding = PushOpenBinder.bind(messaging, router, log: logs.add);
      binding.cancel();
      messaging.opened.add({'kind': 'new_order', 'order_id': 'o-1'});
      await _flush();
      expect(opened, isEmpty);
    });

    test('avvio a freddo PRIMA dell\'accesso: la richiesta aspetta il primo ascoltatore', () async {
      final coldRouter = NotificationRouter();
      addTearDown(coldRouter.dispose);
      messaging.initialMessage = {'kind': 'new_order', 'order_id': 'o-cold'};
      final binding = PushOpenBinder.bind(messaging, coldRouter, log: logs.add);
      addTearDown(binding.cancel);
      await _flush();
      // ... login: la pagina Ordini si iscrive dopo
      final got = <String>[];
      coldRouter.openOrderRequests.listen(got.add);
      await _flush();
      expect(got, ['o-cold']);
    });

    test('errori sullo stream dei tap: ignorati, i tap successivi funzionano', () async {
      final binding = PushOpenBinder.bind(messaging, router, log: logs.add);
      addTearDown(binding.cancel);
      messaging.opened.addError(StateError('x'));
      messaging.opened.add({'kind': 'new_order', 'order_id': 'o-4'});
      await _flush();
      expect(opened, ['o-4']);
      expect(logs.single, contains('tap'));
    });
  });
}
