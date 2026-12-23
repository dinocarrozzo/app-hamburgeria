import 'dart:async';

import 'package:admin/auth/role_provider.dart';
import 'package:admin/orders/order_card.dart';
import 'package:admin/orders/order_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../support/fakes.dart';
import 'orders_fakes.dart';
import 'page_harness.dart';

List<Order> mixed() => [
      buildOrder(id: 'sched', requested: DateTime(2026, 12, 8, 12, 30)),
      buildOrder(id: 'prep', status: 'in_preparazione', requested: DateTime(2026, 12, 8, 12, 15)),
      buildOrder(id: 'asap', timeMode: 'asap', createdAt: DateTime(2026, 12, 8, 11, 55)),
      buildOrder(id: 'done', status: 'completato', requested: DateTime(2026, 12, 8, 11, 0)),
      buildOrder(id: 'other', locationId: 'loc-3', requested: DateTime(2026, 12, 8, 13, 0)),
    ];

void main() {
  group('elenco', () {
    testWidgets('caricamento, poi asap nuovi in cima e per orario; chiusi nascosti',
        (tester) async {
      final h = PageHarness();
      await h.pump(tester, profile: staffProfile);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await h.emit(tester, mixed());
      expect(visibleOrderIds(tester), ['asap', 'prep', 'sched', 'other']);
      expect(
          find.descendant(of: card('asap'), matching: find.text('Prima possibile — da indicare')),
          findsOneWidget);
    });

    testWidgets('chip dei filtri: default Nuovi + In corso; Chiusi si aggiunge', (tester) async {
      final h = PageHarness();
      await h.pump(tester, profile: staffProfile);
      await h.emit(tester, mixed());
      expect(tester.widget<FilterChip>(find.widgetWithText(FilterChip, 'Nuovi')).selected, isTrue);
      expect(
          tester.widget<FilterChip>(find.widgetWithText(FilterChip, 'In corso')).selected, isTrue);
      expect(tester.widget<FilterChip>(find.widgetWithText(FilterChip, 'Chiusi')).selected, isFalse);
      await tester.tap(find.widgetWithText(FilterChip, 'Chiusi'));
      await tester.pump();
      expect(visibleOrderIds(tester), contains('done'));
      await tester.tap(find.widgetWithText(FilterChip, 'Nuovi'));
      await tester.pump();
      expect(visibleOrderIds(tester), ['done', 'prep']);
      await tester.tap(find.widgetWithText(FilterChip, 'In corso'));
      await tester.pump();
      expect(visibleOrderIds(tester), ['done']);
    });

    testWidgets('staff: nessun filtro sede e nessun nome sede sulle carte', (tester) async {
      final h = PageHarness();
      await h.pump(tester, profile: staffProfile);
      await h.emit(tester, mixed());
      expect(find.text('Tutte le sedi'), findsNothing);
      expect(find.descendant(of: card('sched'), matching: find.text('Lequile')), findsNothing);
    });

    testWidgets('admin: filtro sede "Tutte le sedi" e nome sede sulle carte', (tester) async {
      final h = PageHarness();
      await h.pump(tester, profile: adminProfile);
      await h.emit(tester, mixed());
      expect(find.text('Tutte le sedi'), findsOneWidget);
      expect(find.descendant(of: card('other'), matching: find.text('Maglie')), findsOneWidget);
      await tester.tap(find.text('Tutte le sedi'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Maglie').last);
      await tester.pumpAndSettle();
      expect(visibleOrderIds(tester), ['other']);
    });

    testWidgets('errore dello stream: messaggio, elenco precedente mantenuto, poi recupero',
        (tester) async {
      final h = PageHarness();
      await h.pump(tester, profile: staffProfile);
      await h.emit(tester, mixed());
      h.repo.controller.addError(Exception('rete: raw text'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Impossibile aggiornare gli ordini: nuovo tentativo in corso'),
          findsOneWidget);
      expect(find.textContaining('raw text'), findsNothing);
      expect(card('sched'), findsOneWidget);
      await h.emit(tester, mixed());
      expect(find.text('Impossibile aggiornare gli ordini: nuovo tentativo in corso'), findsNothing);
    });

    testWidgets('schermo largo: due colonne (nuovi a sinistra)', (tester) async {
      final h = PageHarness();
      await h.pump(tester, profile: staffProfile, size: const Size(1400, 1000));
      await h.emit(tester, mixed());
      final left = tester.getTopLeft(card('asap')).dx;
      final right = tester.getTopLeft(card('prep')).dx;
      expect(right, greaterThan(left + 300));
      expect(tester.getTopLeft(card('sched')).dx, left);
    });
  });

  group('azioni', () {
    testWidgets('"Accetta" su asap chiama accept con l\'orario del dialogo', (tester) async {
      final h = PageHarness()..nextPicked = const TimeOfDay(hour: 12, minute: 40);
      await h.pump(tester, profile: staffProfile);
      await h.emit(tester, [buildOrder(id: 'a', timeMode: 'asap')]);
      await tester.tap(button('a', 'Accetta'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scegli orario'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Accetta').last);
      await tester.pumpAndSettle();
      expect(h.repo.accepted.single.id, 'a');
      expect(h.repo.accepted.single.time, DateTime(2026, 12, 8, 12, 40));
    });

    testWidgets('"Accetta" su scheduled senza modifiche: accept senza orario', (tester) async {
      final h = PageHarness();
      await h.pump(tester, profile: staffProfile);
      await h.emit(tester, [buildOrder(id: 's', requested: DateTime(2026, 12, 8, 13, 0))]);
      await tester.tap(button('s', 'Accetta'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Accetta').last);
      await tester.pumpAndSettle();
      expect(h.repo.accepted.single, (id: 's', time: null));
    });

    testWidgets('cambi di stato e "Modifica orario"', (tester) async {
      final h = PageHarness()..nextPicked = const TimeOfDay(hour: 13, minute: 10);
      await h.pump(tester, profile: staffProfile);
      await h.emit(tester, [
        buildOrder(id: 'p', status: 'pronto', type: 'delivery', address: 'Via Roma 1',
            promised: DateTime(2026, 12, 8, 12, 50)),
      ]);
      await tester.tap(button('p', 'In consegna'));
      await tester.pump();
      expect(h.repo.statuses.single, (id: 'p', status: OrderStatus.inConsegna));
      await h.emit(tester, [
        buildOrder(id: 'p', status: 'pronto', type: 'delivery', address: 'Via Roma 1',
            promised: DateTime(2026, 12, 8, 12, 50)),
      ]);
      await tester.tap(button('p', 'Modifica orario'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scegli orario'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salva'));
      await tester.pumpAndSettle();
      expect(h.repo.promisedTimes.single, (id: 'p', time: DateTime(2026, 12, 8, 13, 10)));
    });

    for (final (status, label, confirm) in [
      ('nuovo', 'Rifiuta', 'Sì, rifiuta'),
      ('accettato', 'Annulla', 'Sì, annulla'),
    ]) {
      testWidgets('"$label" chiede conferma', (tester) async {
        final h = PageHarness();
        await h.pump(tester, profile: staffProfile);
        await h.emit(tester, [buildOrder(id: 'x', status: status)]);
        await tester.tap(button('x', label));
        await tester.pumpAndSettle();
        expect(h.repo.cancelled, isEmpty);
        await tester.tap(find.text('No'));
        await tester.pumpAndSettle();
        expect(h.repo.cancelled, isEmpty);
        await tester.tap(button('x', label));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, confirm));
        await tester.pumpAndSettle();
        expect(h.repo.cancelled, ['x']);
      });
    }

    testWidgets('chiamata in corso: pulsanti disabilitati fino alla nuova emissione',
        (tester) async {
      final h = PageHarness();
      final gate = Completer<void>();
      h.repo.callGate = gate;
      await h.pump(tester, profile: staffProfile);
      final o = buildOrder(id: 'o', status: 'accettato');
      await h.emit(tester, [o, buildOrder(id: 'z', status: 'accettato')]);
      await tester.tap(button('o', 'In preparazione'));
      await tester.pump();
      expect(anyEnabled(tester, 'o'), isFalse);
      expect(anyEnabled(tester, 'z'), isTrue); // solo l'ordine coinvolto
      await tester.tap(button('o', 'In preparazione'), warnIfMissed: false);
      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(h.repo.statuses, hasLength(1)); // nessun doppio invio
      // Successo ma stato aggiornato non ancora arrivato: restano disabilitati.
      expect(anyEnabled(tester, 'o'), isFalse);
      expect(h.repo.refreshCount, 1); // refetch chiesto dopo la chiamata
      // Risposta di un caricamento partito PRIMA della chiamata: stato vecchio, resta bloccato.
      await h.emit(tester, [o], generation: h.repo.generation - 1);
      expect(anyEnabled(tester, 'o'), isFalse);
      await h.emit(tester, [o.copyWith(status: OrderStatus.inPreparazione)]);
      expect(enabled(tester, 'o', 'Pronto'), isTrue);
    });

    testWidgets('errore: messaggio italiano mappato, mai testo grezzo; pulsanti riabilitati',
        (tester) async {
      final h = PageHarness();
      h.repo.callError = PostgrestException(message: 'invalid_transition', code: 'P0001');
      await h.pump(tester, profile: staffProfile);
      await h.emit(tester, [buildOrder(id: 'o', status: 'accettato')]);
      await tester.tap(button('o', 'In preparazione'));
      await tester.pump();
      await tester.pump();
      expect(find.text('L\'ordine è già stato aggiornato: controlla lo stato'), findsOneWidget);
      expect(find.textContaining('invalid_transition'), findsNothing);
      expect(enabled(tester, 'o', 'In preparazione'), isTrue);
      // Anche dopo un errore si ricarica subito (stato cambiato altrove).
      expect(h.repo.refreshCount, 1);
    });

    testWidgets('ordine programmato per domani: accettato con l\'orario di domani', (tester) async {
      final h = PageHarness(clock: FakeClock(DateTime(2026, 12, 8, 10, 0)))
        ..nextPicked = const TimeOfDay(hour: 20, minute: 0);
      await h.pump(tester, profile: staffProfile);
      await h.emit(tester, [buildOrder(id: 's', requested: DateTime(2026, 12, 9, 20, 0))]);
      expect(find.descendant(of: card('s'), matching: find.text('Richiesto 09/12 20:00')),
          findsOneWidget);
      await tester.tap(button('s', 'Accetta'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cambia orario'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Accetta').last);
      await tester.pumpAndSettle();
      expect(h.repo.accepted.single.time, DateTime(2026, 12, 9, 20, 0));
    });
  });

  group('"Ordini aperti"', () {
    Finder sw(String id) => find.byKey(ValueKey('orders-open-$id'));

    testWidgets('staff: solo la propria sede; chiama setOrdersEnabled', (tester) async {
      final h = PageHarness();
      await h.pump(tester, profile: staffProfile);
      await h.emit(tester, []);
      expect(sw('loc-1'), findsOneWidget);
      expect(sw('loc-3'), findsNothing);
      expect(tester.widget<Switch>(sw('loc-1')).value, isTrue);
      await tester.tap(sw('loc-1'));
      await tester.pump();
      await tester.pump();
      expect(h.repo.enabledCalls.single, (id: 'loc-1', enabled: false));
      expect(tester.widget<Switch>(sw('loc-1')).value, isFalse);
    });

    testWidgets('admin: ogni sede supportata; nascosto per le sedi non supportate',
        (tester) async {
      final h = PageHarness();
      await h.pump(tester, profile: adminProfile);
      await h.emit(tester, []);
      expect(sw('loc-1'), findsOneWidget);
      expect(sw('loc-3'), findsOneWidget);
      expect(sw('loc-2'), findsNothing);
      expect(find.text('Ordini aperti — Lecce'), findsNothing);
    });

    testWidgets('staff di una sede non supportata: nessun interruttore', (tester) async {
      final h = PageHarness();
      await h.pump(tester,
          profile: const Profile(id: 'u-s2', role: AppRole.staff, locationId: 'loc-2'));
      await h.emit(tester, []);
      expect(find.byType(Switch), findsNothing);
    });

    testWidgets('ottimistico, poi rollback e messaggio in caso di errore', (tester) async {
      final h = PageHarness();
      final gate = Completer<void>();
      h.repo
        ..enabledGate = gate
        ..enabledError = PostgrestException(message: 'orders_not_supported', code: 'P0001');
      await h.pump(tester, profile: staffProfile);
      await h.emit(tester, []);
      await tester.tap(sw('loc-1'));
      await tester.pump();
      expect(tester.widget<Switch>(sw('loc-1')).value, isFalse);
      expect(tester.widget<Switch>(sw('loc-1')).onChanged, isNull);
      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(tester.widget<Switch>(sw('loc-1')).value, isTrue);
      expect(find.text('Questa sede non gestisce ordini online'), findsOneWidget);
    });

    testWidgets('stato ricaricato quando arrivano nuovi ordini e periodicamente', (tester) async {
      final h = PageHarness();
      await h.pump(tester, profile: staffProfile);
      await h.emit(tester, []);
      expect(tester.widget<Switch>(sw('loc-1')).value, isTrue);
      h.repo.locations = [lequile.copyWith(ordersEnabled: false), lecce, maglie];
      await h.emit(tester, []);
      expect(tester.widget<Switch>(sw('loc-1')).value, isFalse);
      h.repo.locations = [lequile, lecce, maglie];
      await tester.pump(const Duration(seconds: 61));
      await tester.pump();
      expect(tester.widget<Switch>(sw('loc-1')).value, isTrue);
    });
  });

  group('avviso sonoro nella pagina', () {
    testWidgets('suona con un ordine nuovo, un solo timer, si ferma dopo l\'accettazione',
        (tester) async {
      final h = PageHarness();
      await h.pump(tester, profile: adminProfile);
      await h.emit(tester, [buildOrder(id: 'n')]);
      expect(h.player.plays, 1);
      for (var i = 0; i < 3; i++) {
        await h.emit(tester, [buildOrder(id: 'n')]);
      }
      await tester.pump(const Duration(seconds: 10));
      expect(h.player.plays, 2);
      await h.emit(tester, [buildOrder(id: 'n', status: 'accettato')]);
      await tester.pump(const Duration(seconds: 30));
      expect(h.player.plays, 2);
    });

    testWidgets('prenotato fuori orario: silenzio fino all\'apertura, poi suona', (tester) async {
      final h = PageHarness(clock: FakeClock(DateTime(2026, 12, 8, 3, 0)));
      await h.pump(tester, profile: staffProfile);
      final order = buildOrder(id: 'n', timeMode: 'asap', opensAt: DateTime(2026, 12, 8, 18, 0));
      await h.emit(tester, [order]);
      expect(find.text('Prenotato fuori orario'), findsOneWidget);
      await tester.pump(const Duration(minutes: 1));
      expect(h.player.plays, 0);
      h.clock.now = DateTime(2026, 12, 8, 18, 0);
      await h.emit(tester, [order]); // ricarica periodica
      expect(h.player.plays, 1);
      await tester.pump(const Duration(seconds: 10));
      expect(h.player.plays, 2);
      await h.emit(tester, [buildOrder(id: 'n', status: 'accettato', opensAt: DateTime(2026, 12, 8, 18, 0))]);
      await tester.pump(const Duration(seconds: 30));
      expect(h.player.plays, 2);
    });

    testWidgets('ordini nuovi nascosti dai filtri suonano comunque', (tester) async {
      final h = PageHarness();
      await h.pump(tester, profile: staffProfile);
      await tester.tap(find.widgetWithText(FilterChip, 'Nuovi'));
      await tester.pump();
      await h.emit(tester, [buildOrder(id: 'n')]);
      expect(h.player.plays, 1);
    });
  });

  testWidgets('la carta riceve il nome della sede solo per l\'admin', (tester) async {
    final h = PageHarness();
    await h.pump(tester, profile: adminProfile);
    await h.emit(tester, [buildOrder(id: 'a')]);
    expect(tester.widget<OrderCard>(card('a')).locationName, 'Lequile');
  });
}
