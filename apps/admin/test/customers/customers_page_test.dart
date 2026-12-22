import 'dart:async';

import 'package:admin/customers/customer_list_view.dart';
import 'package:admin/customers/customer_models.dart';
import 'package:admin/orders/order_models.dart' show OrderType;
import 'package:admin/promotions/campaign_models.dart' show SegmentPreset;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../news/news_fakes.dart' show FakePickers;
import '../support/fakes.dart';
import 'customers_fakes.dart';

Future<void> openList(WidgetTester tester) => tapAndSettle(tester, find.text('Elenco clienti'));

void main() {
  for (final p in [staffProfile, customerProfile, riderProfile]) {
    testWidgets('profilo ${p.role.name}: "Non autorizzato", nessuna lettura', (tester) async {
      final repo = await pumpCustomers(tester, profile: p);
      expect(find.text('Non autorizzato'), findsOneWidget);
      expect(find.text('Clienti'), findsNothing);
      expect(repo.reads, 0);
    });
  }

  group('cruscotto', () {
    testWidgets('si apre sugli ultimi 30 giorni (oggi compreso) con tutti gli indicatori', (tester) async {
      final repo = await pumpCustomers(tester);
      expect(repo.dashboardCalls, [(DateTime(2026, 11, 23), DateTime(2026, 12, 22), null)]);
      for (final (id, value) in [
        ('registered', '210'),
        ('consented', '80'),
        ('new', '12'),
        ('ordering', '60'),
        ('recurring', '20'),
        ('repeat-rate', '33,3%'),
        ('orders', '95'),
        ('avg-ticket', '€19,01'),
        ('orders-per-customer', '1,58'),
        ('points-earned', '1700'),
        ('points-redeemed', '300'),
      ]) {
        expect(inKey('stat-$id', value), findsOneWidget, reason: id);
      }
      expect(repo.listCalls, isEmpty, reason: 'le altre schede si leggono solo se aperte');
    });

    testWidgets('90 giorni e sede rileggono con i parametri scelti', (tester) async {
      final repo = await pumpCustomers(tester);
      await tapAndSettle(tester, key('period-days90'));
      await choose(tester, 'dashboard-location', 'Lecce');
      expect(repo.dashboardCalls.skip(1), [
        (DateTime(2026, 9, 24), DateTime(2026, 12, 22), null),
        (DateTime(2026, 9, 24), DateTime(2026, 12, 22), 'loc-2'),
      ]);
    });

    testWidgets('personalizzato: scelta delle date, mai un periodo rovesciato', (tester) async {
      final pickers = FakePickers(date: DateTime(2026, 12, 1));
      final repo = await pumpCustomers(tester, pickers: pickers);
      await tapAndSettle(tester, key('period-custom'));
      expect(repo.dashboardCalls, hasLength(1));
      await tapAndSettle(tester, key('period-from'));
      expect(repo.dashboardCalls.last, (DateTime(2026, 12, 1), DateTime(2026, 12, 22), null));
      pickers.date = DateTime(2026, 11, 10);
      await tapAndSettle(tester, key('period-to'));
      expect(repo.dashboardCalls.last, (DateTime(2026, 11, 10), DateTime(2026, 11, 10), null));
      expect(pickers.lastDateArgs!.last, DateTime(2026, 12, 22), reason: 'niente date future');
    });

    testWidgets('senza ordini: trattini, non zeri inventati', (tester) async {
      await pumpCustomers(tester, repo: FakeCustomersRepository()..dashboardResult = emptyDashboard);
      for (final id in ['repeat-rate', 'avg-ticket', 'orders-per-customer']) {
        expect(inKey('stat-$id', '—'), findsOneWidget, reason: id);
      }
    });

    testWidgets('errore: messaggio italiano, mai testo grezzo, e «Riprova»', (tester) async {
      final repo = FakeCustomersRepository()..error = StateError('segreto');
      await pumpCustomers(tester, repo: repo);
      expect(find.text('Impossibile caricare i dati. Riprova.'), findsOneWidget);
      repo.error = null;
      await tapAndSettle(tester, find.text('Riprova'));
      expect(inKey('stat-registered', '210'), findsOneWidget);
    });

    testWidgets('sedi non leggibili: la pagina funziona lo stesso', (tester) async {
      await pumpCustomers(tester, repo: FakeCustomersRepository()..locationsError = StateError('x'));
      expect(inKey('stat-registered', '210'), findsOneWidget);
    });

    testWidgets('tablet in verticale: nessun trabocco', (tester) async {
      await pumpCustomers(tester, size: const Size(620, 900));
      await openList(tester);
      await tapAndSettle(tester, find.text('Segmenti'));
      expect(tester.takeException(), isNull);
    });
  });

  group('elenco', () {
    testWidgets('righe con contatti, numeri, segmenti; senza nome si usa l\'email', (tester) async {
      final repo = await pumpCustomers(tester);
      await openList(tester);
      final (f, limit, offset) = repo.listCalls.single;
      expect((f.search, f.locationId, f.segment, f.consent, f.sort, limit, offset),
          ('', null, null, null, CustomerSort.lastOrder, 50, 0));
      expect(inKey('customer-c1', 'anna@x.it · 3331112222'), findsOneWidget);
      expect(inKey('customer-c1', '3 ordini · €62,00 · ultimo 5 giorni fa · Lequile · 40 punti'), findsOneWidget);
      expect(inKey('customer-c1', 'Grandi clienti'), findsOneWidget);
      expect(inKey('customer-c2', 'bruno@x.it'), findsOneWidget);
      expect(inKey('customer-c2', '0 ordini · 0 punti'), findsOneWidget);
      expect(find.text('1–2 di 2'), findsOneWidget);
    });

    testWidgets('la ricerca aspetta la fine della digitazione, poi una sola lettura', (tester) async {
      final repo = await pumpCustomers(tester);
      await openList(tester);
      await tester.enterText(key('customer-search'), 'an');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(key('customer-search'), ' anna ');
      await tester.pump(searchDelay);
      await tester.pumpAndSettle();
      expect([for (final c in repo.listCalls) c.$1.search], ['', 'anna']);
    });

    testWidgets('filtri e ordinamento passano al server e ripartono dalla prima pagina', (tester) async {
      final repo = FakeCustomersRepository()..page = const CustomerPage(total: 120, rows: [anna, senzaNome]);
      await pumpCustomers(tester, repo: repo);
      await openList(tester);
      await tapAndSettle(tester, key('customers-next'));
      expect(repo.listCalls.last.$3, 50);
      await choose(tester, 'customer-segment', 'Persi');
      expect(repo.listCalls.last.$3, 0);
      await choose(tester, 'customer-consent', 'Con consenso');
      await choose(tester, 'customer-location', 'Lequile');
      await choose(tester, 'customer-sort', 'Ordina per: Spesa totale');
      final f = repo.listCalls.last.$1;
      expect((f.segment, f.consent, f.locationId, f.sort), (SegmentPreset.persi, true, 'loc-1', CustomerSort.spent));
    });

    testWidgets('pagine: indietro spento all\'inizio, avanti spento alla fine', (tester) async {
      await pumpCustomers(tester);
      await openList(tester);
      for (final k in ['customers-prev', 'customers-next']) {
        expect(tester.widget<IconButton>(key(k)).onPressed, isNull, reason: k);
      }
    });

    testWidgets('una risposta vecchia non copre quella nuova', (tester) async {
      final slow = Completer<CustomerPage>();
      final repo = FakeCustomersRepository()..listGates.add(slow);
      await pumpCustomers(tester, repo: repo);
      await tester.tap(find.text('Elenco clienti'));
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.enterText(key('customer-search'), 'bruno');
      repo.page = const CustomerPage(total: 1, rows: [senzaNome]);
      await tester.pump(searchDelay);
      await tester.pumpAndSettle();
      slow.complete(const CustomerPage(total: 1, rows: [anna]));
      await tester.pumpAndSettle();
      expect(key('customer-c2'), findsOneWidget);
      expect(key('customer-c1'), findsNothing);
    });

    testWidgets('nessun risultato', (tester) async {
      await pumpCustomers(tester, repo: FakeCustomersRepository()..page = const CustomerPage(total: 0, rows: []));
      await openList(tester);
      expect(find.text('Nessun cliente trovato'), findsOneWidget);
    });
  });

  group('scheda', () {
    Future<void> openCard(WidgetTester tester, CustomerDetail d) async {
      final repo = await pumpCustomers(tester, repo: FakeCustomersRepository()..detailResult = d);
      await openList(tester);
      await tapAndSettle(tester, key('customer-c1'));
      expect(repo.detailCalls, ['c1']);
    }

    testWidgets('tutti i dati di un cliente', (tester) async {
      await openCard(
          tester,
          CustomerDetail(
              id: 'c1',
              fullName: 'Anna Abituale',
              email: 'anna@x.it',
              ordersCount: 3,
              totalSpentCents: 6200,
              avgTicketCents: 2067,
              firstOrderAt: DateTime(2026, 9, 1, 12),
              lastOrderAt: DateTime(2026, 12, 17, 12),
              daysSinceLastOrder: 5,
              pickupCount: 2,
              deliveryCount: 1,
              favoriteType: OrderType.pickup,
              favoriteLocation: 'Lequile',
              points: 40,
              consent: true,
              consentAt: DateTime(2026, 8, 2, 12),
              topProducts: const [(name: 'Bacon Burger', quantity: 4), (name: 'Patatine', quantity: 3)],
              topCategories: const [(name: 'Panini', quantity: 4)]));
      for (final t in [
        'Sì, dal 02/08/2026', '€62,00', '€20,67', '01/09/2026', '17/12/2026 (5 giorni fa)', 'Lequile',
        'Asporto (1 consegne, 2 asporti)', 'Bacon Burger (4), Patatine (3)', 'Panini (4)',
      ]) {
        expect(find.descendant(of: find.byType(AlertDialog), matching: find.text(t)), findsOneWidget, reason: t);
      }
    });

    testWidgets('mai ordinato e consenso ritirato', (tester) async {
      await openCard(tester, CustomerDetail(id: 'c1', consentAt: DateTime(2026, 12, 3, 12)));
      expect(find.text('Non ha ancora ordinato'), findsOneWidget);
      expect(find.text('No, ritirato il 03/12/2026'), findsOneWidget);
      expect(find.text('Spesa totale'), findsNothing);
    });

    testWidgets('account eliminato nel frattempo: messaggio chiaro', (tester) async {
      final repo = await pumpCustomers(tester);
      await openList(tester);
      repo.error = const PostgrestException(message: 'customer_not_found', code: 'P0001');
      await tapAndSettle(tester, key('customer-c1'));
      expect(find.textContaining('potrebbe aver eliminato l\'account'), findsOneWidget);
    });
  });

  testWidgets('segmenti: regola e numeri dal server; il tocco apre l\'elenco filtrato', (tester) async {
    final repo = await pumpCustomers(tester);
    await tapAndSettle(tester, find.text('Segmenti'));
    expect(inKey('segment-dormienti', 'Ultimo ordine tra 45 e 120 giorni fa'), findsOneWidget);
    expect(inKey('segment-dormienti', '7 clienti\n3 con consenso'), findsOneWidget);
    expect(inKey('segment-persi', '1 cliente\n0 con consenso'), findsOneWidget);
    await tapAndSettle(tester, key('segment-dormienti'));
    expect(repo.listCalls.single.$1.segment, SegmentPreset.dormienti);
    expect(key('customer-c1'), findsOneWidget);
    // un secondo segmento sostituisce il filtro
    await tapAndSettle(tester, find.text('Segmenti'));
    await tapAndSettle(tester, key('segment-persi'));
    expect(repo.listCalls.last.$1.segment, SegmentPreset.persi);
  });
}
