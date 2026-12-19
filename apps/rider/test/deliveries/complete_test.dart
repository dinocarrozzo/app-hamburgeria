// «Consegnata» con contanti o POS (piano Fase 3, D4/D8): nessuna preselezione, una sola chiamata,
// esito incerto risolto rileggendo, tutti gli errori del server spiegati.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rider/deliveries/delivery_errors.dart';
import 'package:rider/deliveries/my_delivery_models.dart';

import '../support/delivery_fakes.dart';
import '../support/harness.dart';

Future<TestApp> openSheet(WidgetTester t, FakeDeliveriesRepository repo, {double textScale = 1}) async {
  final app = await pumpRiderApp(
    t,
    userId: 'r-1',
    shift: FakeShiftRepository(shift: shiftAt(t0)),
    deliveries: repo,
    size: const Size(412, 892),
    textScale: textScale,
  );
  await app.go('/deliveries/m1');
  await t.ensureVisible(find.byKey(const Key('detail-complete')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('detail-complete')));
  await t.pumpAndSettle();
  return app;
}

Future<void> choose(WidgetTester t, String paid) async {
  await t.tap(find.byKey(Key('complete-$paid')));
  await t.pumpAndSettle();
}

Future<void> confirm(WidgetTester t) async {
  await t.ensureVisible(find.byKey(const Key('complete-confirm')));
  await t.tap(find.byKey(const Key('complete-confirm')));
  await t.pumpAndSettle();
}

FilledButton confirmButton(WidgetTester t) => t.widget<FilledButton>(find.byKey(const Key('complete-confirm')));

void main() {
  group('scheda «Consegnata»', () {
    testWidgets('mostra il totale da incassare; nulla preselezionato: conferma disattivata', (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      await openSheet(t, repo);
      expect(find.text('Da incassare 23,50 €'), findsOneWidget);
      expect(find.text('Scegli contanti o POS'), findsOneWidget);
      expect(confirmButton(t).onPressed, isNull);
      await t.tap(find.byKey(const Key('complete-confirm')), warnIfMissed: false);
      await t.pumpAndSettle();
      expect(repo.completeCalls, isEmpty);
    });

    testWidgets('POS → «Conferma: pagato con il POS» → una chiamata, ritorno all\'elenco', (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      final app = await openSheet(t, repo);
      await choose(t, 'pos');
      expect(find.text('Conferma: pagato con il POS'), findsOneWidget);
      await confirm(t);
      expect(repo.completeCalls, [('m1', 'pos')]);
      expect(app.location, '/deliveries');
      expect(find.text('Consegna registrata'), findsOneWidget);
    });

    testWidgets('contanti: p_paid_with = cash', (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      await openSheet(t, repo);
      await choose(t, 'pos');
      await choose(t, 'cash'); // si può cambiare idea prima di confermare
      expect(find.text('Conferma: pagato in contanti'), findsOneWidget);
      await confirm(t);
      expect(repo.completeCalls, [('m1', 'cash')]);
    });

    testWidgets('doppio tocco su «Conferma» → UNA sola chiamata; pulsante bloccato in volo', (t) async {
      final repo = FakeDeliveriesRepository()
        ..mineList = [myDel('m1')]
        ..completeGate = Completer<void>();
      await openSheet(t, repo);
      await choose(t, 'cash');
      await t.tap(find.byKey(const Key('complete-confirm')));
      await t.tap(find.byKey(const Key('complete-confirm')), warnIfMissed: false);
      await t.pump();
      expect(find.text('Registro…'), findsOneWidget);
      expect(confirmButton(t).onPressed, isNull);
      await t.tap(find.byKey(const Key('complete-confirm')), warnIfMissed: false);
      await t.pump();
      repo.completeGate!.complete();
      await t.pumpAndSettle();
      expect(repo.completeCalls, [('m1', 'cash')]);
    });
  });

  group('esito incerto: si rilegge my_deliveries', () {
    testWidgets('rete persa ma registrata con lo stesso pagamento: successo', (t) async {
      final repo = FakeDeliveriesRepository()
        ..mineList = [myDel('m1')]
        ..completeError = FakeSocketException()
        ..completeAppliesOnError = true;
      final app = await openSheet(t, repo);
      await choose(t, 'pos');
      await confirm(t);
      expect(app.location, '/deliveries');
      expect(find.text('Consegna registrata'), findsOneWidget);
      expect(repo.completeCalls, hasLength(1));
    });

    testWidgets('rete persa e non registrata: «Non è partita», «Riprova» con la stessa scelta', (t) async {
      final repo = FakeDeliveriesRepository()
        ..mineList = [myDel('m1')]
        ..completeError = FakeSocketException();
      await openSheet(t, repo);
      await choose(t, 'cash');
      await confirm(t);
      expect(find.text('Non è partita: controlla la connessione e riprova'), findsOneWidget);
      expect(find.text('Riprova'), findsOneWidget);
      repo.completeError = null;
      await confirm(t);
      expect(repo.completeCalls, [('m1', 'cash'), ('m1', 'cash')]);
    });

    testWidgets('anche la rilettura fallisce: «Non so se…» (nessun falso esito)', (t) async {
      final repo = FakeDeliveriesRepository()
        ..mineList = [myDel('m1')]
        ..completeError = FakeSocketException();
      await openSheet(t, repo);
      await choose(t, 'cash');
      repo.mineError = FakeSocketException();
      await confirm(t);
      expect(find.text('Non so se la consegna è stata registrata: controlla la connessione e riprova'), findsOneWidget);
    });

    testWidgets('riprova dopo un esito perso: invalid_transition ma già registrata con lo stesso pagamento → successo',
        (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      final app = await openSheet(t, repo);
      await choose(t, 'pos');
      repo.mineList = [myDel('m1', status: DeliveryStatus.completato, paidWith: 'pos')];
      repo.completeError = rpcError('invalid_transition');
      await confirm(t);
      expect(app.location, '/deliveries');
      expect(find.text('Consegna registrata'), findsOneWidget);
    });
  });

  group('la consegna non è più come l\'app credeva', () {
    Future<void> outcome(WidgetTester t, String code, List<MyDelivery> after, String message) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      final app = await openSheet(t, repo);
      await choose(t, 'cash');
      repo.mineList = after;
      repo.completeError = rpcError(code);
      await confirm(t);
      expect(app.location, '/deliveries', reason: 'si torna all\'elenco');
      expect(find.text(message), findsOneWidget);
    }

    testWidgets('invalid_transition: annullata dal locale', (t) async {
      await outcome(t, 'invalid_transition', [myDel('m1', status: DeliveryStatus.annullato)],
          'Il locale ha annullato questa consegna: non portarla.');
    });

    testWidgets('forbidden: riassegnata (non è più tra le mie)', (t) async {
      await outcome(t, 'forbidden', [],
          'Questa consegna non è più tra le tue: il locale l\'ha riassegnata o tolta. Non portarla.');
    });

    testWidgets('invalid_transition: chiusa dal locale con un altro pagamento (o non indicato)', (t) async {
      await outcome(t, 'invalid_transition', [myDel('m1', status: DeliveryStatus.completato)],
          'Questa consegna risulta già chiusa (Pagamento non indicato). Se non è giusto, avvisa il locale.');
    });

    testWidgets('order_not_found: sparita', (t) async {
      await outcome(t, 'order_not_found', [],
          'Questa consegna non è più tra le tue: il locale l\'ha riassegnata o tolta. Non portarla.');
    });

    testWidgets('not_authenticated: sessione scaduta, la scheda resta', (t) async {
      final repo = FakeDeliveriesRepository()
        ..mineList = [myDel('m1')]
        ..completeError = rpcError('not_authenticated');
      await openSheet(t, repo);
      await choose(t, 'cash');
      await confirm(t);
      expect(find.text('Sessione scaduta: esci e accedi di nuovo'), findsOneWidget);
      expect(find.byKey(const Key('complete-cancel')), findsOneWidget);
    });
  });

  group('testi degli errori (mai il codice grezzo)', () {
    test('ogni codice ha il suo testo; rete e sconosciuto sono incerti', () {
      expect(describeCompleteError(FakeSocketException()).uncertain, isTrue);
      expect(describeCompleteError(TimeoutException('x')).uncertain, isTrue);
      expect(describeCompleteError(rpcError('codice_mai_visto')).uncertain, isTrue);
      expect(describeCompleteError(rpcError('codice_mai_visto')).message, isNot(contains('codice')));
      for (final c in ['invalid_transition', 'forbidden', 'order_not_found']) {
        expect(describeCompleteError(rpcError(c)).refreshList, isTrue, reason: c);
      }
      expect(describeCompleteError(rpcError('invalid_payment')).message,
          'Scegli se il cliente ha pagato in contanti o con il POS');
    });
  });

  group('accessibilità', () {
    testWidgets('pulsanti Contanti/POS alti ≥ 56 dp; testo al 200% senza overflow', (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      await openSheet(t, repo, textScale: 2);
      expect(t.takeException(), isNull);
      expect(t.getSize(find.byKey(const Key('complete-cash'))).height, greaterThanOrEqualTo(56));
      expect(t.getSize(find.byKey(const Key('complete-pos'))).height, greaterThanOrEqualTo(56));
      expect(t.getSize(find.byKey(const Key('complete-confirm'))).height, greaterThanOrEqualTo(56));
    });

    testWidgets('«Consegnata» nel dettaglio è grande (≥ 64 dp)', (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      final app = await pumpRiderApp(t, userId: 'r-1', shift: FakeShiftRepository(shift: shiftAt(t0)), deliveries: repo);
      await app.go('/deliveries/m1');
      expect(t.getSize(find.byKey(const Key('detail-complete'))).height, greaterThanOrEqualTo(64));
    });
  });
}
