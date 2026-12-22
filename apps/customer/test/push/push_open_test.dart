import 'package:customer/push/messaging_facade.dart';
import 'package:customer/push/push_open.dart';
import 'package:customer/push/push_token_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import '../support/harness.dart';
import '../support/orders_fakes.dart';
import '../support/push_fakes.dart';

const promoId = 'cccccccc-0000-4000-8000-000000000001';
const productId = 'bbbbbbbb-0000-4000-8000-000000000001';

void main() {
  group('routeForPush (tipi di push_templates.ts)', () {
    test('tipi d\'ordine e rider vicino -> dettaglio ordine', () {
      for (final kind in ['order_received', 'order_accepted', 'order_time_changed', 'order_status', 'rider_near']) {
        expect(routeForPush({'kind': kind, 'order_id': order1Id}), '/orders/$order1Id', reason: kind);
      }
    });

    test('ordine senza id valido -> home', () {
      expect(routeForPush({'kind': 'order_status'}), '/');
      expect(routeForPush({'kind': 'order_status', 'order_id': 'non-uuid'}), '/');
      expect(routeForPush({'kind': 'order_status', 'order_id': order1Id.toUpperCase()}), '/');
      expect(routeForPush({'kind': 'order_status', 'order_id': 42}), '/');
    });

    test('campagna: collegamento valido, altrimenti la promozione, altrimenti home', () {
      expect(
          routeForPush({'kind': 'campaign_promotion', 'campaign_id': promoId, 'deep_link': 'hamburgeria://product/$productId'}),
          '/product/$productId');
      expect(routeForPush({'kind': 'campaign_info', 'campaign_id': promoId, 'deep_link': 'hamburgeria://menu'}), '/menu');
      expect(routeForPush({'kind': 'campaign_promotion', 'campaign_id': promoId, 'deep_link': 'https://evil.example'}),
          '/promo/$promoId');
      expect(routeForPush({'kind': 'campaign_promotion', 'campaign_id': promoId}), '/promo/$promoId');
      expect(routeForPush({'kind': 'campaign_promotion', 'campaign_id': 'x', 'deep_link': 'javascript:alert(1)'}), '/');
    });

    test('tipi sconosciuti o dello staff, dati strani -> home', () {
      expect(routeForPush({'kind': 'new_order', 'order_id': order1Id}), '/');
      expect(routeForPush({'kind': 'delivery_available', 'order_id': order1Id}), '/');
      expect(routeForPush({}), '/');
      expect(routeForPush({'kind': 7}), '/');
    });

    test('orderIdForRefresh: solo i tipi d\'ordine del cliente', () {
      expect(orderIdForRefresh({'kind': 'order_status', 'order_id': order1Id}), order1Id);
      expect(orderIdForRefresh({'kind': 'rider_near', 'order_id': order1Id}), order1Id);
      expect(orderIdForRefresh({'kind': 'campaign_info', 'order_id': order1Id}), isNull);
      expect(orderIdForRefresh({'kind': 'order_status', 'order_id': 'x'}), isNull);
    });
  });

  group('Apertura da notifica', () {
    testWidgets('tocco ad app chiusa: conservato fino alla fine dello splash, poi il dettaglio', (tester) async {
      final messaging = FakeMessaging(initial: {'kind': 'order_status', 'order_id': order1Id, 'status': 'pronto'});
      final app = await pumpCustomerApp(tester, userId: 'u-1', messaging: messaging);
      expect(messaging.initialReads, 1);
      expect(app.location, '/orders/$order1Id');
      expect(find.byKey(const Key('order-status')), findsOneWidget);
    });

    testWidgets('tocco ad app chiusa senza accesso: schermata di accesso con ritorno all\'ordine', (tester) async {
      final messaging = FakeMessaging(initial: {'kind': 'rider_near', 'order_id': order1Id});
      final app = await pumpCustomerApp(tester, messaging: messaging);
      expect(app.location, '/login?next=%2Forders%2F$order1Id');
    });

    testWidgets('ordine di un altro utente: «Ordine non trovato»', (tester) async {
      final orders = FakeOrdersRepository()..rows = [];
      final messaging = FakeMessaging(initial: {'kind': 'order_status', 'order_id': order1Id});
      await pumpCustomerApp(tester, userId: 'u-1', messaging: messaging, orders: orders);
      expect(find.text('Ordine non trovato'), findsOneWidget);
    });

    testWidgets('tocco con l\'app aperta: si naviga subito; non valido -> home', (tester) async {
      final messaging = FakeMessaging();
      final app = await pumpCustomerApp(tester, userId: 'u-1', messaging: messaging);
      await app.go('/menu');
      messaging.opened.add({'kind': 'campaign_promotion', 'campaign_id': promoId});
      await tester.pumpAndSettle();
      expect(app.location, '/promo/$promoId');
      messaging.opened.add({'kind': 'qualcosa'});
      await tester.pumpAndSettle();
      expect(app.location, '/');
    });

    testWidgets('senza push (web, Firebase assente): nessun errore', (tester) async {
      final app = await pumpCustomerApp(tester, userId: 'u-1');
      expect(app.location, '/');
    });
  });

  group('Notifica con l\'app aperta (banner interno, D17)', () {
    testWidgets('banner con titolo e testo; «Apri» porta alla destinazione', (tester) async {
      final messaging = FakeMessaging();
      final app = await pumpCustomerApp(tester, userId: 'u-1', messaging: messaging);
      messaging.foreground.add(PushMessage(
        data: const {'kind': 'order_accepted', 'order_id': order1Id},
        title: 'Ordine accettato',
        body: 'Sarà pronto alle 21:30',
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Ordine accettato'), findsOneWidget);
      expect(find.text('Sarà pronto alle 21:30'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.widgetWithText(SnackBarAction, 'Apri'));
      await tester.pumpAndSettle();
      expect(app.location, '/orders/$order1Id');
    });

    testWidgets('un tipo d\'ordine aggiorna subito il dettaglio aperto', (tester) async {
      final messaging = FakeMessaging();
      final app = await pumpCustomerApp(tester, userId: 'u-1', messaging: messaging);
      await app.go('/orders/$order1Id');
      final before = app.orders.detailCalls.length;
      app.orders.rows.first['status'] = 'accettato';
      messaging.foreground.add(const PushMessage(data: {'kind': 'order_accepted', 'order_id': order1Id}, title: 'Ordine accettato'));
      await tester.pumpAndSettle();
      expect(app.orders.detailCalls.length, before + 1);
      expect(find.text('Accettato, in lavorazione'), findsOneWidget);
    });

    testWidgets('un tipo d\'ordine in primo piano rilegge l\'elenco degli ordini', (tester) async {
      final messaging = FakeMessaging();
      final app = await pumpCustomerApp(tester, userId: 'u-1', messaging: messaging);
      await app.go('/orders');
      final before = app.orders.listCalls.length;
      expect(before, greaterThan(0));
      messaging.foreground.add(const PushMessage(data: {'kind': 'order_status', 'order_id': order1Id}, title: 'Ordine pronto'));
      await tester.pumpAndSettle();
      expect(app.orders.listCalls.length, before + 1);
    });

    testWidgets('promozione in primo piano: banner, nessuna rilettura degli ordini', (tester) async {
      final messaging = FakeMessaging();
      final app = await pumpCustomerApp(tester, userId: 'u-1', messaging: messaging);
      await app.go('/orders/$order1Id');
      final before = app.orders.detailCalls.length;
      messaging.foreground.add(const PushMessage(data: {'kind': 'campaign_promotion', 'campaign_id': promoId}, title: 'Sconto', body: 'Oggi -20%'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Sconto'), findsOneWidget);
      expect(app.orders.detailCalls.length, before);
    });

    testWidgets('messaggio senza titolo: testo generico, mai vuoto', (tester) async {
      final messaging = FakeMessaging();
      await pumpCustomerApp(tester, userId: 'u-1', messaging: messaging);
      messaging.foreground.add(const PushMessage(data: {'kind': 'order_status', 'order_id': order1Id}));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Novità sul tuo ordine'), findsOneWidget);
    });
  });

  group('Registrazione per il cliente (copia del Blocco B, ricontrollata)', () {
    testWidgets('app = customer e piattaforma del telefono', (tester) async {
      final app = await pumpCustomerApp(tester, userId: 'u-1', tokens: FakePushTokenSource(platform: 'ios'));
      expect(app.push.registered.single, (token: 'tok-1', platform: 'ios', app: 'customer'));
      expect(app.tokens.status, PushPermission.granted);
    });
  });
}
