import 'package:admin/orders/order_card.dart';
import 'package:admin/orders/order_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'orders_fakes.dart';

final now = DateTime(2026, 12, 8, 12, 0);

Future<List<OrderAction>> pumpCard(
  WidgetTester tester,
  Order order, {
  String? locationName,
  bool busy = false,
}) async {
  final tapped = <OrderAction>[];
  tester.view.physicalSize = const Size(900, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: OrderCard(
          order: order,
          now: now,
          locationName: locationName,
          busy: busy,
          onAction: tapped.add,
        ),
      ),
    ),
  ));
  return tapped;
}

List<String> buttonLabels(WidgetTester tester) => [
      for (final e in find.byWidgetPredicate((w) => w is ButtonStyleButton).evaluate())
        for (final t in find
            .descendant(of: find.byWidget(e.widget), matching: find.byType(Text))
            .evaluate())
          (t.widget as Text).data!,
    ];

void main() {
  testWidgets('etichetta «Prenotato fuori orario» solo per gli ordini inviati a sede chiusa', (tester) async {
    await pumpCard(tester, buildOrder(requested: DateTime(2026, 12, 8, 19, 30), opensAt: DateTime(2026, 12, 8, 18, 0)));
    expect(find.text('Prenotato fuori orario'), findsOneWidget);
    expect(find.text('Richiesto 19:30'), findsOneWidget);
    expect(buttonLabels(tester), ['Accetta', 'Rifiuta']);
    await pumpCard(tester, buildOrder());
    expect(find.text('Prenotato fuori orario'), findsNothing);
  });

  group('contenuto della carta', () {
    final order = buildOrder(
      type: 'delivery',
      timeMode: 'asap',
      phone: '3331234567',
      email: 'mario@example.com',
      address: 'Via Roma 1, Lequile',
      note: 'Citofono rotto',
      total: '16.00',
      items: [
        {
          'product_name': 'Patatine',
          'quantity': 1,
          'unit_price': '3.00',
          'addons': [],
          'removed_ingredients': [],
          'is_reward': true,
          'position': 2,
        },
        {
          'product_name': 'Bacon Burger',
          'quantity': 2,
          'unit_price': '8.00',
          'addons': [
            {'option_id': 'a', 'name': 'uovo', 'price': '1.00'},
            {'option_id': 'b', 'name': 'bacon extra', 'price': '1.50'},
          ],
          'removed_ingredients': ['cipolla', 'salsa BBQ'],
          'is_reward': false,
          'position': 1,
        },
      ],
    );

    testWidgets('voci, SENZA evidenziato, CON con prezzi, premio, contatti, totale',
        (tester) async {
      await pumpCard(tester, order, locationName: 'Lequile');
      expect(find.text('2× Bacon Burger'), findsOneWidget);
      expect(find.text('CON uovo (+€1,00), bacon extra (+€1,50)'), findsOneWidget);
      expect(find.text('PREMIO: Patatine'), findsOneWidget);
      // Ordine per posizione: Bacon Burger (1) sopra Patatine (2).
      expect(tester.getTopLeft(find.text('2× Bacon Burger')).dy,
          lessThan(tester.getTopLeft(find.text('PREMIO: Patatine')).dy));

      final senza = tester.widget<Text>(find.text('SENZA cipolla, salsa BBQ'));
      final ctx = tester.element(find.text('SENZA cipolla, salsa BBQ'));
      final scheme = Theme.of(ctx).colorScheme;
      expect(senza.style?.fontWeight, FontWeight.w900);
      expect(senza.style?.color, scheme.error);

      expect(find.text('Tel: 3331234567'), findsOneWidget);
      expect(find.text('Email: mario@example.com'), findsOneWidget);
      expect(find.text('Indirizzo: Via Roma 1, Lequile'), findsOneWidget);
      expect(find.text('Nota: Citofono rotto'), findsOneWidget);
      expect(find.text('Da pagare alla consegna: €16,00'), findsOneWidget);
      expect(find.text('Consegna'), findsOneWidget);
      expect(find.text('Lequile'), findsOneWidget);
      expect(find.text('Prima possibile — da indicare'), findsOneWidget);
      expect(find.text('NUOVO'), findsOneWidget);
    });

    testWidgets('campi nulli: nessuna etichetta vuota; indirizzo solo per delivery',
        (tester) async {
      await pumpCard(
          tester, buildOrder(type: 'delivery', phone: null, email: null, address: null, note: null));
      for (final label in ['Tel', 'Email', 'Indirizzo', 'Nota']) {
        expect(find.textContaining('$label:'), findsNothing, reason: label);
      }
      await pumpCard(tester, buildOrder(type: 'pickup', address: 'Via Roma 1', email: 'x@y.it'));
      expect(find.textContaining('Indirizzo'), findsNothing);
      expect(find.text('Email: x@y.it'), findsOneWidget);
      expect(find.text('Asporto'), findsOneWidget);
      expect(find.text('Da pagare al ritiro: €12,50'), findsOneWidget);
    });

    testWidgets('"Ricevuto": solo l\'ora se oggi, data e ora se più vecchio', (tester) async {
      await pumpCard(tester, buildOrder(createdAt: DateTime(2026, 12, 8, 11, 5)));
      expect(find.text('Ricevuto 11:05'), findsOneWidget);
      await pumpCard(tester, buildOrder(createdAt: DateTime(2026, 12, 7, 23, 50)));
      expect(find.text('Ricevuto 07/12 23:50'), findsOneWidget);
    });

    testWidgets('senza nome della sede (staff) non mostra la sede', (tester) async {
      await pumpCard(tester, buildOrder());
      expect(find.text('Lequile'), findsNothing);
    });
  });

  group('azioni per stato e tipo (macchina a stati del server)', () {
    final cases = <(String, String, List<String>)>[
      ('nuovo', 'pickup', ['Accetta', 'Rifiuta']),
      ('nuovo', 'delivery', ['Accetta', 'Rifiuta']),
      ('accettato', 'pickup', ['In preparazione', 'Modifica orario', 'Annulla']),
      ('in_preparazione', 'delivery', ['Pronto', 'Modifica orario', 'Annulla']),
      ('pronto', 'pickup', ['Completato', 'Modifica orario', 'Annulla']),
      ('pronto', 'delivery', ['In consegna', 'Modifica orario', 'Annulla']),
      ('in_consegna', 'delivery', ['Completato', 'Annulla']),
      ('completato', 'pickup', []),
      ('annullato', 'delivery', []),
    ];
    for (final (status, type, labels) in cases) {
      testWidgets('$status/$type -> $labels', (tester) async {
        await pumpCard(tester, buildOrder(status: status, type: type, address: 'Via Roma 1'));
        expect(buttonLabels(tester), labels);
      });
    }

    test('actionsFor: asporto mai "In consegna"; consegna pronta mai "Completato"', () {
      final pickup = buildOrder(status: 'pronto', type: 'pickup');
      final delivery = buildOrder(status: 'pronto', type: 'delivery');
      expect(actionsFor(pickup), isNot(contains(OrderAction.toDelivery)));
      expect(actionsFor(pickup), contains(OrderAction.complete));
      expect(actionsFor(delivery), contains(OrderAction.toDelivery));
      expect(actionsFor(delivery), isNot(contains(OrderAction.complete)));
      expect(OrderAction.toDelivery.target, OrderStatus.inConsegna);
    });

    testWidgets('tap e stato occupato', (tester) async {
      final tapped = await pumpCard(tester, buildOrder(status: 'accettato'));
      await tester.tap(find.text('In preparazione'));
      expect(tapped, [OrderAction.toPreparation]);
      await pumpCard(tester, buildOrder(status: 'accettato'), busy: true);
      for (final e in find.byWidgetPredicate((w) => w is ButtonStyleButton).evaluate()) {
        expect((e.widget as ButtonStyleButton).onPressed, isNull);
      }
    });

    testWidgets('pulsanti grandi (≥ 48 dp)', (tester) async {
      await pumpCard(tester, buildOrder(status: 'accettato'));
      for (final e in find.byWidgetPredicate((w) => w is ButtonStyleButton).evaluate()) {
        final size = tester.getSize(find.byWidget(e.widget));
        expect(size.height, greaterThanOrEqualTo(48));
        expect(size.width, greaterThanOrEqualTo(48));
      }
    });
  });
}
