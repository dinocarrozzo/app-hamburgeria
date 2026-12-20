import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rider/deliveries/deliveries_controllers.dart';
import 'package:rider/push/foreground_alarm.dart';

import '../support/delivery_fakes.dart';
import 'available_list_test.dart' show pumpDeliveries;

Future<void> _openSheet(WidgetTester t, [String id = 'a']) async {
  await t.tap(find.byKey(Key('available-$id')));
  await t.pumpAndSettle();
}

Future<void> _confirm(WidgetTester t) async {
  await t.tap(find.byKey(const Key('claim-confirm')));
  await t.pumpAndSettle();
}

void main() {
  group('presa in due passi', () {
    testWidgets('il tocco sulla scheda NON prende: apre il pannello con nome e via', (t) async {
      final repo = FakeDeliveriesRepository();
      await pumpDeliveries(t, deliveries: repo, available: [avail('a')]);
      await _openSheet(t);
      expect(find.text('Prendi questa consegna?'), findsOneWidget);
      expect(find.byKey(const Key('claim-name')), findsOneWidget);
      expect(find.byKey(const Key('claim-address')), findsOneWidget);
      expect(repo.claimCalls, isEmpty);
      await t.tap(find.byKey(const Key('claim-cancel')));
      await t.pumpAndSettle();
      expect(repo.claimCalls, isEmpty);
      expect(find.byKey(const Key('available-a')), findsOneWidget);
    });

    testWidgets('con un lettore di schermo la scheda si attiva (azione di tocco) e apre il pannello', (t) async {
      final handle = t.ensureSemantics();
      final repo = FakeDeliveriesRepository();
      await pumpDeliveries(t, deliveries: repo, available: [avail('a')]);
      t.semantics.tap(find.semantics.byLabel(RegExp(r'^Mario Rossi\. Via Roma 12')));
      await t.pumpAndSettle();
      expect(find.text('Prendi questa consegna?'), findsOneWidget);
      expect(repo.claimCalls, isEmpty);
      handle.dispose();
    });

    testWidgets('«Prendi»: una chiamata, la scheda passa tra le consegne in corso e si apre il dettaglio', (t) async {
      final repo = FakeDeliveriesRepository();
      final app = await pumpDeliveries(t, deliveries: repo, available: [avail('a')]);
      await _openSheet(t);
      await _confirm(t);
      expect(repo.claimCalls, ['a']);
      expect(app.location, '/deliveries/a');
      expect(find.byKey(const Key('delivery-detail')), findsOneWidget);
      expect(find.text('Chiama il cliente'), findsOneWidget);
    });

    testWidgets('doppio tocco su «Prendi» (anche nello stesso frame): UNA sola chiamata', (t) async {
      final repo = FakeDeliveriesRepository()..claimGate = Completer<void>();
      await pumpDeliveries(t, deliveries: repo, available: [avail('a')]);
      await _openSheet(t);
      final button = find.byKey(const Key('claim-confirm'));
      await t.tap(button);
      await t.tap(button, warnIfMissed: false); // secondo tocco senza ricostruzione fra i due
      await t.pump();
      expect(find.text('Sto prendendo…'), findsOneWidget);
      expect(t.widget<FilledButton>(button).onPressed, isNull, reason: 'bloccato in volo');
      expect(repo.claimCalls, ['a']);
      repo.claimGate!.complete();
      await t.pumpAndSettle();
      expect(repo.claimCalls, ['a']);
    });

    testWidgets('guardia interna: due claim nello stesso frame -> una chiamata (senza passare dal pulsante)', (
      t,
    ) async {
      final repo = FakeDeliveriesRepository()
        ..claimGate = Completer<void>()
        ..availableList = [avail('a')];
      final app = await pumpDeliveries(t, deliveries: repo);
      final actions = app.container.read(deliveryActionsProvider.notifier);
      final d = avail('a');
      final first = actions.claim(d);
      final second = actions.claim(d);
      expect(await second, isNull, reason: 'il secondo è ignorato');
      repo.claimGate!.complete();
      expect((await first)!.success, isTrue);
      expect(repo.claimCalls, ['a']);
    });

    testWidgets('un\'altra azione in volo: il pannello non resta bloccato per sempre (m-3)', (t) async {
      final repo = FakeDeliveriesRepository()
        ..releaseGate = Completer<void>()
        ..mineList = [myDel('m1')]
        ..availableList = [avail('a')];
      final app = await pumpDeliveries(t, deliveries: repo);
      await _openSheet(t);
      // Un rilascio parte da un'altra parte mentre il pannello è aperto.
      final other = app.container.read(deliveryActionsProvider.notifier).release(myDel('m1'));
      await t.pump();
      await t.tap(find.byKey(const Key('claim-confirm')));
      await t.pump();
      expect(repo.claimCalls, isEmpty, reason: 'nessuna presa mentre un\'altra azione è in corso');
      final confirm = t.widget<FilledButton>(find.byKey(const Key('claim-confirm')));
      expect(confirm.onPressed, isNotNull, reason: 'il pulsante torna attivo');
      final cancel = t.widget<OutlinedButton>(find.byKey(const Key('claim-cancel')));
      expect(cancel.onPressed, isNotNull, reason: '«Annulla» resta usabile');
      repo.releaseGate!.complete();
      await other;
      await t.pumpAndSettle();
      await _confirm(t);
      expect(repo.claimCalls, ['a']);
    });

    testWidgets('mentre una presa è in volo le altre schede sono bloccate', (t) async {
      final repo = FakeDeliveriesRepository()..claimGate = Completer<void>();
      await pumpDeliveries(
        t,
        deliveries: repo,
        available: [
          avail('a'),
          avail('b', name: 'Anna'),
        ],
      );
      await _openSheet(t);
      await t.tap(find.byKey(const Key('claim-confirm')));
      await t.pump();
      final inkWells = find.descendant(of: find.byKey(const Key('available-b')), matching: find.byType(InkWell));
      expect(t.widget<InkWell>(inkWells).onTap, isNull);
      repo.claimGate!.complete();
      await t.pumpAndSettle();
    });
  });

  group('ogni errore del server, in italiano semplice', () {
    final cases = <(String, String, bool)>[
      ('already_claimed', "L'ha già presa un altro rider", false),
      ('invalid_transition', 'Questa consegna non è più disponibile', false),
      ('not_in_shift', 'Apri prima il turno', false),
      ('order_not_found', 'Questa consegna non esiste più', false),
      ('forbidden', 'Non puoi prendere questa consegna con questo account', false),
      ('not_authenticated', 'Sessione scaduta: esci e accedi di nuovo', false),
      ('codice_mai_visto', 'Qualcosa non ha funzionato. Riprova tra poco.', true),
    ];
    for (final c in cases) {
      testWidgets('${c.$1} -> «${c.$2}»', (t) async {
        final repo = FakeDeliveriesRepository()..claimError = rpcError(c.$1);
        await pumpDeliveries(t, deliveries: repo, available: [avail('a')]);
        await _openSheet(t);
        await _confirm(t);
        expect(find.byKey(const Key('claim-error')), findsOneWidget);
        expect(find.text(c.$2), findsOneWidget);
        expect(find.textContaining(c.$1), findsNothing, reason: 'mai il codice grezzo');
        expect(repo.claimCalls, ['a']);
        // Dopo un errore definitivo non si può riprovare; per uno incerto sì.
        expect(find.byKey(const Key('claim-confirm')), c.$3 ? findsOneWidget : findsNothing);
      });
    }

    testWidgets('already_claimed: l\'elenco si rilegge subito (la scheda sparisce)', (t) async {
      final repo = FakeDeliveriesRepository()..claimError = rpcError('already_claimed');
      await pumpDeliveries(t, deliveries: repo, available: [avail('a')]);
      final before = repo.availableCalls;
      await _openSheet(t);
      // Nel frattempo l'altro rider l'ha presa davvero.
      repo.availableList = [];
      await _confirm(t);
      expect(repo.availableCalls, greaterThan(before), reason: 'ricarico dopo l\'errore');
      await t.tap(find.byKey(const Key('claim-cancel')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('available-a')), findsNothing);
    });

    testWidgets('not_in_shift: si rilegge anche il turno', (t) async {
      final repo = FakeDeliveriesRepository()..claimError = rpcError('not_in_shift');
      final shift = FakeShiftRepository(shift: shiftAt(t0));
      await pumpDeliveries(t, deliveries: repo, shift: shift, available: [avail('a')]);
      final before = shift.currentCalls;
      await _openSheet(t);
      shift.shift = null; // chiuso nel frattempo
      await _confirm(t);
      expect(shift.currentCalls, greaterThan(before));
      await t.tap(find.byKey(const Key('claim-cancel')));
      await t.pumpAndSettle();
      expect(find.text('Apri il turno per vedere le consegne'), findsOneWidget);
    });
  });

  group('esito incerto (rete persa): si rilegge my_deliveries', () {
    testWidgets('la consegna è comparsa: è una presa riuscita, nessun errore', (t) async {
      final repo = FakeDeliveriesRepository()
        ..claimError = FakeSocketException()
        ..claimAppliesOnError = true;
      final app = await pumpDeliveries(t, deliveries: repo, available: [avail('a')]);
      await _openSheet(t);
      final mineBefore = repo.mineCalls;
      await _confirm(t);
      expect(repo.mineCalls, greaterThan(mineBefore), reason: 'rilettura');
      expect(find.byKey(const Key('claim-error')), findsNothing);
      expect(repo.claimCalls, ['a'], reason: 'nessun secondo invio');
      expect(app.location, '/deliveries/a');
    });

    testWidgets('non è comparsa: «Non è partita: controlla la connessione e riprova», si può riprovare', (t) async {
      final repo = FakeDeliveriesRepository()..claimError = FakeSocketException();
      await pumpDeliveries(t, deliveries: repo, available: [avail('a')]);
      await _openSheet(t);
      await _confirm(t);
      expect(find.text('Non è partita: controlla la connessione e riprova'), findsOneWidget);
      expect(find.byKey(const Key('claim-confirm')), findsOneWidget);
      // Riprova con la rete tornata.
      repo.claimError = null;
      await _confirm(t);
      expect(repo.claimCalls, ['a', 'a']);
      expect(find.byKey(const Key('delivery-detail')), findsOneWidget);
    });

    testWidgets('timeout come errore di rete', (t) async {
      final repo = FakeDeliveriesRepository()
        ..claimError = TimeoutException('lenta')
        ..claimAppliesOnError = true;
      final app = await pumpDeliveries(t, deliveries: repo, available: [avail('a')]);
      await _openSheet(t);
      await _confirm(t);
      expect(app.location, '/deliveries/a');
    });

    testWidgets('anche la rilettura fallisce: dice che non sa, senza fingere un esito', (t) async {
      final repo = FakeDeliveriesRepository()..claimError = FakeSocketException();
      await pumpDeliveries(t, deliveries: repo, available: [avail('a')]);
      await _openSheet(t);
      repo.mineFailures = 5;
      await _confirm(t);
      expect(find.textContaining('Non so se la consegna è tua'), findsOneWidget);
      expect(find.byKey(const Key('delivery-detail')), findsNothing);
    });
  });

  group('allarme in-app', () {
    testWidgets('presa mentre un rinvio fa suonare l\'allarme: si ferma subito, anche se la rilettura fallisce', (
      t,
    ) async {
      final repo = FakeDeliveriesRepository()..claimGate = Completer<void>();
      final app = await pumpDeliveries(t, deliveries: repo, available: [avail('a')]);
      await _openSheet(t);
      await t.tap(find.byKey(const Key('claim-confirm')));
      await t.pump();
      // La presa è in volo; arriva un rinvio della stessa consegna: suona.
      app.container.read(foregroundAlarmProvider.notifier).trigger('a');
      await t.pump();
      expect(app.player.playing, isTrue);
      repo.availableError = FakeSocketException(); // la rilettura dell'elenco non riesce
      repo.claimGate!.complete();
      await t.pumpAndSettle();
      expect(app.player.playing, isFalse, reason: 'la presa ferma l\'allarme di quella consegna');
    });

    testWidgets('la presa ferma l\'allarme di quella consegna', (t) async {
      final repo = FakeDeliveriesRepository();
      final app = await pumpDeliveries(t, deliveries: repo);
      // Arriva una consegna nuova: suona.
      repo.availableList = [avail('a')];
      app.container.read(availableControllerProvider.notifier).refresh();
      await t.pump();
      await t.pump();
      expect(app.player.playing, isTrue);
      await t.tap(find.byKey(const Key('alarm-see')));
      await t.pumpAndSettle();
      // «Vedi» ha silenziato; si prende la consegna.
      await _openSheet(t);
      await _confirm(t);
      expect(app.player.playing, isFalse);
      expect(find.byKey(const Key('alarm-banner')), findsNothing);
    });
  });
}
