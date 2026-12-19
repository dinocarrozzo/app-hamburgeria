import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rider/deliveries/available_models.dart';
import 'package:rider/deliveries/delivery_labels.dart';

import '../support/delivery_fakes.dart';
import '../support/fakes.dart';
import '../support/harness.dart';

final _now = t0.add(const Duration(minutes: 30)); // 19:30 a Roma

/// Avvia l'app con turno aperto e va alle consegne.
Future<TestApp> pumpDeliveries(
  WidgetTester t, {
  List<AvailableDelivery> available = const [],
  FakeShiftRepository? shift,
  FakeDeliveriesRepository? deliveries,
  double textScale = 1,
  Size size = const Size(412, 892),
  FakeMessaging? messaging,
}) async {
  final repo = deliveries ?? FakeDeliveriesRepository();
  repo.availableList = [...available, ...repo.availableList];
  final app = await pumpRiderApp(
    t,
    userId: 'r-1',
    shift: shift ?? FakeShiftRepository(shift: shiftAt(t0)),
    deliveries: repo,
    now: _now,
    textScale: textScale,
    size: size,
    messaging: messaging,
  );
  await app.go('/deliveries');
  return app;
}

void main() {
  group('turno chiuso', () {
    testWidgets('spiega «Apri il turno per vedere le consegne» e non legge l\'elenco', (t) async {
      final repo = FakeDeliveriesRepository()..availableList = [avail('a')];
      final app = await pumpDeliveries(t, shift: FakeShiftRepository(), deliveries: repo);
      expect(find.text('Apri il turno per vedere le consegne'), findsOneWidget);
      expect(repo.availableCalls, 0, reason: 'senza turno non si chiama available_deliveries');
      expect(find.byKey(const Key('available-a')), findsNothing);
      await t.tap(find.byKey(const Key('deliveries-go-shift')));
      await t.pumpAndSettle();
      expect(app.location, '/shift');
    });
  });

  group('turno aperto', () {
    testWidgets('scheda: nome, via, «Entro le», voci e totale, «Pronta da»', (t) async {
      await pumpDeliveries(
        t,
        available: [
          avail(
            'a',
            name: 'Mario Rossi',
            address: 'Via Roma 12, Lequile',
            items: 3,
            cents: 2350,
            promised: DateTime.utc(2026, 12, 19, 19, 15), // 20:15 a Roma
            ready: _now.subtract(const Duration(minutes: 12)),
          ),
        ],
      );
      final card = find.byKey(const Key('available-a'));
      expect(card, findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('Mario Rossi')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('Via Roma 12, Lequile')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('Entro le 20:15')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('3 voci · 23,50 €')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('Pronta da 12 minuti')), findsOneWidget);
      expect(find.text('Libere (1)'), findsOneWidget);
    });

    testWidgets('senza orario: «Prima possibile»; senza ready_at nessuna riga «Pronta»', (t) async {
      await pumpDeliveries(t, available: [avail('a', items: 1)]);
      expect(find.text('Prima possibile'), findsOneWidget);
      expect(find.text('1 voce · 23,50 €'), findsOneWidget);
      expect(find.textContaining('Pronta'), findsNothing);
    });

    testWidgets('nessuna consegna: messaggio chiaro', (t) async {
      await pumpDeliveries(t);
      expect(find.byKey(const Key('deliveries-empty')), findsOneWidget);
      expect(find.text('Libere (0)'), findsOneWidget);
    });

    testWidgets('la scheda legge tutto ai lettori di schermo e ha un\'area ≥ 48 dp', (t) async {
      final handle = t.ensureSemantics();
      await pumpDeliveries(t, available: [avail('a', promised: DateTime.utc(2026, 12, 19, 19, 15))]);
      expect(
        find.bySemanticsLabel(RegExp(r'Mario Rossi\. Via Roma 12, Lequile\. Entro le 20:15\. 2 voci, 23 euro e 50')),
        findsOneWidget,
      );
      expect(t.getSize(find.byKey(const Key('available-a'))).height, greaterThanOrEqualTo(48));
      handle.dispose();
    });

    testWidgets('testo al 200%: nessun overflow', (t) async {
      await pumpDeliveries(
        t,
        textScale: 2,
        available: [
          avail('a', name: 'Maria Antonietta De Santis', address: 'Via Giuseppe Garibaldi 123, Lequile (LE)'),
        ],
      );
      expect(t.takeException(), isNull);
      expect(find.byKey(const Key('available-a')), findsOneWidget);
    });
  });

  group('privacy del modello', () {
    test('AvailableDelivery ignora telefono, note, email e coordinate anche se arrivassero', () {
      final d = AvailableDelivery.fromRow({
        'id': 'a',
        'customer_name': 'Mario',
        'address': 'Via X 1',
        'items_count': 1,
        'total': 10,
        'phone': '333',
        'address_notes': 'scala B',
        'email': 'm@x.it',
        'dest_lat': 40.0,
        'dest_lng': 18.0,
        'note': 'senza cipolla',
      });
      expect(d.toString(), isNot(contains('333')));
      expect(d.customerName, 'Mario');
    });

    test('il tipo non dichiara campi di contatto o posizione (prova sul sorgente)', () {
      final src = File('lib/deliveries/available_models.dart').readAsStringSync();
      final fields = RegExp(
        r'^\s*final [\w<>?]+ (\w+);',
        multiLine: true,
      ).allMatches(src).map((m) => m.group(1)!).toSet();
      expect(fields, {
        'id',
        'customerName',
        'address',
        'itemsCount',
        'totalCents',
        'requestedTime',
        'promisedTime',
        'readyAt',
      });
      for (final forbidden in ['phone', 'notes', 'email', 'lat', 'lng', 'distance', 'note']) {
        expect(fields.any((f) => f.toLowerCase().contains(forbidden)), isFalse, reason: forbidden);
      }
    });
  });

  group('etichette', () {
    test('Pronta da…', () {
      final now = DateTime.utc(2026, 12, 19, 20);
      expect(readyLabel(null, now), isNull);
      expect(readyLabel(now, now), 'Pronta adesso');
      expect(readyLabel(now.subtract(const Duration(minutes: 1)), now), 'Pronta da 1 minuto');
      expect(readyLabel(now.subtract(const Duration(minutes: 59)), now), 'Pronta da 59 minuti');
      expect(readyLabel(now.subtract(const Duration(minutes: 65)), now), 'Pronta da 1 h 05 min');
    });

    test('orario e voci', () {
      expect(dueLabel(null), 'Prima possibile');
      expect(dueLabel(DateTime.utc(2026, 12, 19, 19, 15)), 'Entro le 20:15');
      expect(itemsAndTotal(1, 850), '1 voce · 8,50 €');
      expect(itemsAndTotal(0, 0), '0 voci · 0 €');
    });

    test('pagamento: «non indicato» mai come contanti', () {
      expect(paidWithLabel('cash'), 'Contanti');
      expect(paidWithLabel('pos'), 'POS');
      expect(paidWithLabel(null), 'Pagamento non indicato');
      expect(paidWithLabel(''), 'Pagamento non indicato');
    });
  });
}
