import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rider/deliveries/my_delivery_models.dart';

import '../support/delivery_fakes.dart';
import '../support/harness.dart';
import 'available_list_test.dart' show pumpDeliveries;

void main() {
  group('le mie consegne: in corso e concluse', () {
    testWidgets('«In corso (N)» in cima, «Libere» sotto, «Concluse» in fondo (chiuse)', (t) async {
      final repo = FakeDeliveriesRepository()
        ..mineList = [
          myDel('m1', name: 'Anna Verdi'),
          myDel('m2', name: 'Luigi Neri'),
          myDel(
            'm3',
            name: 'Paola Gialli',
            status: DeliveryStatus.completato,
            paidWith: 'cash',
            phone: null,
            notes: null,
            lat: null,
            lng: null,
          ),
        ];
      await pumpDeliveries(t, deliveries: repo, available: [avail('a')]);
      expect(find.text('In corso (2)'), findsOneWidget);
      expect(find.text('Libere (1)'), findsOneWidget);
      expect(find.text('Concluse (1)'), findsOneWidget);
      final inProgressY = t.getTopLeft(find.text('In corso (2)')).dy;
      final freeY = t.getTopLeft(find.text('Libere (1)')).dy;
      expect(inProgressY, lessThan(freeY));
      // «Prossima» solo sulla prima, e solo con più consegne in corso.
      expect(find.byKey(const Key('next-m1')), findsOneWidget);
      expect(find.byKey(const Key('next-m2')), findsNothing);
      // Le concluse sono raccolte: si aprono toccando.
      expect(find.text('Paola Gialli'), findsNothing);
      // (Blocco D: sopra c'è il riquadro della posizione, la sezione può essere sotto il bordo.)
      final list = find.descendant(of: find.byKey(const Key('deliveries-list')), matching: find.byType(Scrollable)).first;
      await t.drag(list, const Offset(0, -600));
      await t.pumpAndSettle();
      await t.tap(find.text('Concluse (1)'));
      await t.pumpAndSettle();
      await t.drag(list, const Offset(0, -600));
      await t.pumpAndSettle();
      expect(find.text('Paola Gialli'), findsOneWidget);
      expect(find.textContaining('Consegnata · Contanti alle 19:20'), findsOneWidget);
    });

    testWidgets('una sola consegna in corso: nessuna etichetta «Prossima»', (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      await pumpDeliveries(t, deliveries: repo);
      expect(find.text('In corso (1)'), findsOneWidget);
      expect(find.byKey(const Key('next-m1')), findsNothing);
    });

    testWidgets('turno chiuso ma consegna ancora in corso: la si vede comunque', (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      await pumpDeliveries(t, deliveries: repo, shift: FakeShiftRepository());
      expect(find.text('In corso (1)'), findsOneWidget);
      expect(find.text('Apri il turno per vedere le consegne'), findsOneWidget);
    });
  });

  group('dettaglio: dati completi solo della consegna in corso', () {
    testWidgets('in corso: nome, telefono, indirizzo, citofono, righe, da incassare', (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      final app = await pumpDeliveries(t, deliveries: repo);
      await t.tap(find.byKey(const Key('mine-m1')));
      await t.pumpAndSettle();
      expect(app.location, '/deliveries/m1');
      expect(find.byKey(const Key('detail-name')), findsOneWidget);
      expect(find.text('Via Roma 12, Lequile'), findsWidgets);
      expect(find.text('Citofono, scala, piano: Citofono Rossi, scala B'), findsOneWidget);
      expect(find.text('2 × Cheeseburger'), findsOneWidget);
      expect(find.text('SENZA cipolla'), findsOneWidget);
      expect(find.text('Con Bacon'), findsOneWidget);
      expect(find.text('Da incassare 23,50 € · contanti o POS'), findsOneWidget);
      expect(find.byKey(const Key('detail-call')), findsOneWidget);
      expect(find.byKey(const Key('detail-maps')), findsOneWidget);
      expect(find.byKey(const Key('detail-release')), findsOneWidget);
    });

    testWidgets('conclusa: nessun telefono, note, chiamata, mappa o rilascio (anche se il server li desse)', (t) async {
      // Un modello costruito da una riga con i dati di contatto di una consegna conclusa: vengono scartati.
      final done = MyDelivery.fromRow({
        'id': 'm9',
        'status': 'completato',
        'customer_name': 'Paola',
        'address': 'Via X 1',
        'total': 10,
        'phone': '+39 333 1111111',
        'address_notes': 'scala B',
        'dest_lat': 40.1,
        'dest_lng': 18.1,
        'paid_with': 'pos',
        'delivered_at': '2026-12-19T19:00:00Z',
        'items': [],
      });
      expect(done.phone, isNull);
      expect(done.addressNotes, isNull);
      expect(done.destLat, isNull);
      final repo = FakeDeliveriesRepository()..mineList = [done];
      await pumpDeliveries(t, deliveries: repo);
      await t.ensureVisible(find.byKey(const Key('finished-section')));
      await t.tap(find.text('Concluse (1)'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('mine-m9')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('detail-call')), findsNothing);
      expect(find.byKey(const Key('detail-maps')), findsNothing);
      expect(find.byKey(const Key('detail-release')), findsNothing);
      expect(find.byKey(const Key('detail-notes')), findsNothing);
      expect(find.textContaining('333'), findsNothing);
      expect(find.text('Totale 10 € · POS'), findsOneWidget);
    });

    testWidgets('annullata e pagamento «non indicato»: mai scritto come contanti', (t) async {
      final repo = FakeDeliveriesRepository()
        ..mineList = [
          myDel('m1', status: DeliveryStatus.annullato, phone: null, notes: null, lat: null, lng: null),
          myDel(
            'm2',
            status: DeliveryStatus.completato,
            paidWith: null,
            phone: null,
            notes: null,
            lat: null,
            lng: null,
          ),
        ];
      await pumpDeliveries(t, deliveries: repo);
      await t.ensureVisible(find.byKey(const Key('finished-section')));
      await t.tap(find.text('Concluse (2)'));
      await t.pumpAndSettle();
      expect(find.textContaining('Annullata'), findsWidgets);
      expect(find.textContaining('Pagamento non indicato'), findsOneWidget);
      expect(find.textContaining('Contanti'), findsNothing);
    });

    testWidgets('«Chiama il cliente» apre tel: col numero ripulito', (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1', phone: '+39 (333) 123-4567')];
      final app = await pumpDeliveries(t, deliveries: repo);
      await t.tap(find.byKey(const Key('mine-m1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('detail-call')));
      await t.pumpAndSettle();
      expect(app.links.opened.single.toString(), 'tel:+393331234567');
    });

    testWidgets('telefono non valido: nessun collegamento, solo il testo', (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1', phone: '333;ATD*21#')];
      final app = await pumpDeliveries(t, deliveries: repo);
      await t.tap(find.byKey(const Key('mine-m1')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('detail-call')), findsNothing);
      expect(find.byKey(const Key('detail-phone-invalid')), findsOneWidget);
      expect(app.links.opened, isEmpty);
    });

    testWidgets('«Apri in Google Maps»: coordinate valide nel collegamento', (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1', lat: 40.3, lng: 18.1)];
      final app = await pumpDeliveries(t, deliveries: repo);
      await t.tap(find.byKey(const Key('mine-m1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('detail-maps')));
      await t.pumpAndSettle();
      final u = app.links.opened.single;
      expect(u.host, 'www.google.com');
      expect(u.queryParameters['destination'], '40.3,18.1');
    });

    testWidgets('Maps con coordinate (0,0): si usa l\'indirizzo', (t) async {
      final repo = FakeDeliveriesRepository()
        ..mineList = [myDel('m1', lat: 0, lng: 0, address: 'Via Roma 12 & scala B')];
      final app = await pumpDeliveries(t, deliveries: repo);
      await t.tap(find.byKey(const Key('mine-m1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('detail-maps')));
      await t.pumpAndSettle();
      expect(app.links.opened.single.queryParameters['destination'], 'Via Roma 12 & scala B');
    });

    testWidgets('Maps non si apre: messaggio e «Copia» l\'indirizzo', (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      final app = await pumpDeliveries(t, deliveries: repo);
      app.links.result = false;
      await t.tap(find.byKey(const Key('mine-m1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('detail-maps')));
      await t.pumpAndSettle();
      expect(find.text("Non riesco ad aprire Google Maps: copia l'indirizzo"), findsOneWidget);
      await t.tap(find.byKey(const Key('detail-copy')));
      await t.pumpAndSettle();
      expect(app.links.copied, ['Via Roma 12, Lequile']);
      expect(find.text('Indirizzo copiato'), findsOneWidget);
    });

    testWidgets('consegna sparita dalla lista: avviso chiaro', (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      await pumpDeliveries(t, deliveries: repo);
      await t.tap(find.byKey(const Key('mine-m1')));
      await t.pumpAndSettle();
      repo.mineList = []; // riassegnata dal locale
      await t.pump(const Duration(seconds: 12));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('detail-missing')), findsOneWidget);
      expect(find.text('Questa consegna non è più nella tua lista.'), findsOneWidget);
    });
  });

  group('rilascio', () {
    Future<TestApp> detail(WidgetTester t, FakeDeliveriesRepository repo) async {
      final app = await pumpDeliveries(t, deliveries: repo);
      await t.tap(find.byKey(const Key('mine-m1')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const Key('detail-release')));
      return app;
    }

    testWidgets('chiede conferma: «No» non chiama nulla', (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      await detail(t, repo);
      await t.tap(find.byKey(const Key('detail-release')));
      await t.pumpAndSettle();
      expect(find.text('Tornerà a disposizione degli altri rider. Il cliente non riceve avvisi.'), findsOneWidget);
      await t.tap(find.byKey(const Key('release-cancel')));
      await t.pumpAndSettle();
      expect(repo.releaseCalls, isEmpty);
    });

    testWidgets('conferma: una chiamata, si torna all\'elenco e la consegna non c\'è più', (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      final app = await detail(t, repo);
      await t.tap(find.byKey(const Key('detail-release')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('release-confirm')));
      await t.pumpAndSettle();
      expect(repo.releaseCalls, ['m1']);
      expect(app.location, '/deliveries');
      expect(find.byKey(const Key('mine-m1')), findsNothing);
    });

    for (final c in [
      ('invalid_transition', 'Questa consegna non è più in corso'),
      ('forbidden', 'Non puoi rilasciare questa consegna'),
      ('order_not_found', 'Questa consegna non esiste più'),
      ('not_authenticated', 'Sessione scaduta: esci e accedi di nuovo'),
    ]) {
      testWidgets('errore ${c.$1}', (t) async {
        final repo = FakeDeliveriesRepository()
          ..mineList = [myDel('m1')]
          ..releaseError = rpcError(c.$1);
        await detail(t, repo);
        await t.tap(find.byKey(const Key('detail-release')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('release-confirm')));
        await t.pumpAndSettle();
        expect(find.textContaining(c.$2), findsOneWidget);
        expect(find.textContaining(c.$1), findsNothing);
      });
    }

    testWidgets('rete persa ma rilasciata sul server: si rilegge e risulta rilasciata', (t) async {
      final repo = FakeDeliveriesRepository()
        ..mineList = [myDel('m1')]
        ..releaseError = FakeSocketException()
        ..releaseAppliesOnError = true;
      final app = await detail(t, repo);
      await t.tap(find.byKey(const Key('detail-release')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('release-confirm')));
      await t.pumpAndSettle();
      expect(app.location, '/deliveries');
      expect(repo.releaseCalls, ['m1']);
    });

    testWidgets('rete persa e non rilasciata: «Non è partita…», la consegna resta mia', (t) async {
      final repo = FakeDeliveriesRepository()
        ..mineList = [myDel('m1')]
        ..releaseError = FakeSocketException();
      await detail(t, repo);
      await t.tap(find.byKey(const Key('detail-release')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('release-confirm')));
      await t.pumpAndSettle();
      expect(find.text('Non è partita: controlla la connessione e riprova'), findsOneWidget);
      expect(find.byKey(const Key('detail-release')), findsOneWidget);
    });

    for (final c in [
      (DeliveryStatus.annullato, 'Il locale ha annullato questa consegna'),
      (DeliveryStatus.completato, 'Questa consegna risulta già chiusa'),
    ]) {
      testWidgets('rete persa e nel frattempo ${c.$1.name}: non dice «rilasciata» (m-4)', (t) async {
        final repo = FakeDeliveriesRepository()
          ..mineList = [myDel('m1')]
          ..releaseError = FakeSocketException();
        await detail(t, repo);
        // La risposta del server si perde e, prima della rilettura, il locale chiude la consegna.
        repo.mineList = [myDel('m1', status: c.$1, paidWith: 'cash', phone: null, notes: null, lat: null, lng: null)];
        await t.tap(find.byKey(const Key('detail-release')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('release-confirm')));
        await t.pumpAndSettle();
        expect(find.textContaining(c.$2), findsOneWidget);
        expect(find.textContaining('rilasciata'), findsNothing);
      });
    }

    testWidgets('doppio tocco su «Rilascia»: una sola chiamata', (t) async {
      final repo = FakeDeliveriesRepository()
        ..mineList = [myDel('m1')]
        ..releaseGate = Completer<void>();
      await detail(t, repo);
      await t.tap(find.byKey(const Key('detail-release')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('release-confirm')));
      await t.pump();
      await t.tap(find.byKey(const Key('detail-release')), warnIfMissed: false);
      await t.pump();
      expect(repo.releaseCalls, ['m1']);
      repo.releaseGate!.complete();
      await t.pumpAndSettle();
      expect(repo.releaseCalls, ['m1']);
    });
  });

  group('tablet: due pannelli', () {
    testWidgets('da 720 dp elenco a sinistra e dettaglio a destra, senza cambiare pagina', (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      final app = await pumpDeliveries(t, deliveries: repo, available: [avail('a')], size: const Size(1000, 700));
      expect(find.text('Scegli una consegna per vederne i dettagli'), findsOneWidget);
      await t.tap(find.byKey(const Key('mine-m1')));
      await t.pumpAndSettle();
      expect(app.location, '/deliveries', reason: 'nessuna navigazione: il dettaglio è a destra');
      expect(find.byKey(const Key('delivery-detail')), findsOneWidget);
      expect(find.byKey(const Key('available-a')), findsOneWidget, reason: 'l\'elenco resta visibile');
      expect(
        t.getTopLeft(find.byKey(const Key('delivery-detail'))).dx,
        greaterThan(t.getTopLeft(find.byKey(const Key('available-a'))).dx),
      );
    });

    testWidgets('telefono (< 720 dp): il dettaglio è una pagina', (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      final app = await pumpDeliveries(t, deliveries: repo, size: const Size(600, 900));
      await t.tap(find.byKey(const Key('mine-m1')));
      await t.pumpAndSettle();
      expect(app.location, '/deliveries/m1');
      await t.tap(find.byKey(const Key('detail-back')));
      await t.pumpAndSettle();
      expect(app.location, '/deliveries');
    });

    testWidgets('prendere una consegna sul tablet apre il dettaglio a destra', (t) async {
      final repo = FakeDeliveriesRepository();
      final app = await pumpDeliveries(t, deliveries: repo, available: [avail('a')], size: const Size(1000, 700));
      await t.tap(find.byKey(const Key('available-a')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('claim-confirm')));
      await t.pumpAndSettle();
      expect(app.location, '/deliveries');
      expect(find.byKey(const Key('delivery-detail')), findsOneWidget);
    });
  });

  group('accessibilità', () {
    testWidgets('testo al 200% su elenco e dettaglio: nessun overflow', (t) async {
      final repo = FakeDeliveriesRepository()
        ..mineList = [
          myDel('m1', name: 'Maria Antonietta De Santis', notes: 'Citofono De Santis, scala B, piano 3, interno 12'),
        ];
      await pumpDeliveries(t, deliveries: repo, textScale: 2, available: [avail('a')]);
      expect(t.takeException(), isNull);
      await t.ensureVisible(find.byKey(const Key('mine-m1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('mine-m1')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      for (final k in ['detail-call', 'detail-maps']) {
        for (var n = 0; n < 8 && find.byKey(Key(k)).evaluate().isEmpty; n++) {
          await t.drag(find.byKey(const Key('delivery-detail')), const Offset(0, -150));
          await t.pump();
        }
        expect(t.getSize(find.byKey(Key(k))).height, greaterThanOrEqualTo(48));
      }
    });

    testWidgets('schede e pulsanti hanno aree toccabili ≥ 48 dp e un\'etichetta per i lettori di schermo', (t) async {
      final handle = t.ensureSemantics();
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      await pumpDeliveries(t, deliveries: repo, available: [avail('a')]);
      expect(t.getSize(find.byKey(const Key('mine-m1'))).height, greaterThanOrEqualTo(48));
      expect(
        find.bySemanticsLabel(RegExp(r'Mario Rossi\. Via Roma 12, Lequile\. In corso\. Totale 23 euro e 50')),
        findsOneWidget,
      );
      await t.tap(find.byKey(const Key('available-a')));
      await t.pumpAndSettle();
      expect(t.getSize(find.byKey(const Key('claim-confirm'))).height, greaterThanOrEqualTo(56));
      expect(t.getSize(find.byKey(const Key('claim-cancel'))).height, greaterThanOrEqualTo(48));
      handle.dispose();
    });

    testWidgets('tema scuro: l\'elenco si costruisce senza errori', (t) async {
      t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
      await pumpDeliveries(t, available: [avail('a')]);
      expect(find.byKey(const Key('available-a')), findsOneWidget);
    });
  });
}
