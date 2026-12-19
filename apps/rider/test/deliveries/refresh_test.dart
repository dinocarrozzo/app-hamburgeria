import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rider/push/messaging_facade.dart';

import '../support/delivery_fakes.dart';
import '../support/fakes.dart';
import '../support/harness.dart';

const _order = '3f2b8c1e-5d4a-4e7b-9a10-1c2d3e4f5a6b';
final _now = t0.add(const Duration(minutes: 30));
const _poll = Duration(seconds: 12);

Future<TestApp> _start(
  WidgetTester t, {
  FakeDeliveriesRepository? deliveries,
  FakeShiftRepository? shift,
  FakeMessaging? messaging,
  String at = '/deliveries',
}) async {
  final app = await pumpRiderApp(
    t,
    userId: 'r-1',
    shift: shift ?? FakeShiftRepository(shift: shiftAt(t0)),
    deliveries: deliveries ?? FakeDeliveriesRepository(),
    messaging: messaging,
    now: _now,
    size: const Size(412, 892),
  );
  await app.go(at);
  return app;
}

void main() {
  group('ricarico di riserva ogni 12 s, solo a schermata visibile', () {
    testWidgets('visibile: rilegge ogni 12 s', (t) async {
      final repo = FakeDeliveriesRepository();
      await _start(t, deliveries: repo);
      final base = repo.availableCalls;
      expect(base, greaterThanOrEqualTo(1));
      await t.pump(_poll);
      expect(repo.availableCalls, base + 1);
      await t.pump(_poll);
      expect(repo.availableCalls, base + 2);
    });

    testWidgets('scheda nascosta (Turno): nessun ricarico; al ritorno rilegge subito', (t) async {
      final repo = FakeDeliveriesRepository();
      final app = await _start(t, deliveries: repo);
      await app.go('/shift');
      final base = repo.availableCalls;
      final baseMine = repo.mineCalls;
      await t.pump(const Duration(seconds: 60));
      expect(repo.availableCalls, base, reason: 'nascosta: nessuna chiamata');
      expect(repo.mineCalls, baseMine);
      await app.go('/deliveries');
      expect(repo.availableCalls, greaterThan(base), reason: 'rilegge subito al ritorno');
    });

    testWidgets('app in secondo piano: nessun ricarico; di nuovo in primo piano: rilegge', (t) async {
      final repo = FakeDeliveriesRepository();
      await _start(t, deliveries: repo);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await t.pump();
      final base = repo.availableCalls;
      await t.pump(const Duration(seconds: 60));
      expect(repo.availableCalls, base);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      await t.pump();
      expect(repo.availableCalls, greaterThan(base));
    });

    testWidgets('turno chiuso: nessuna chiamata a available_deliveries', (t) async {
      final repo = FakeDeliveriesRepository();
      await _start(t, deliveries: repo, shift: FakeShiftRepository());
      await t.pump(const Duration(seconds: 60));
      expect(repo.availableCalls, 0);
    });

    testWidgets('un solo caricamento alla volta: risposta lenta, nessuna chiamata in più', (t) async {
      final repo = FakeDeliveriesRepository();
      await _start(t, deliveries: repo);
      repo.availableGate = Completer<void>();
      await t.pump(_poll); // parte il caricamento lento
      final inFlight = repo.availableCalls;
      await t.pump(_poll);
      await t.pump(_poll);
      expect(repo.availableCalls, inFlight, reason: 'finché non risponde non ne parte un altro');
      repo.availableGate!.complete();
      await t.pumpAndSettle();
    });
  });

  group('avvisi e segnali: rilettura immediata', () {
    testWidgets('push delivery_available a app aperta: rilegge subito e suona', (t) async {
      final repo = FakeDeliveriesRepository();
      final m = FakeMessaging();
      final app = await _start(t, deliveries: repo, messaging: m);
      final base = repo.availableCalls;
      repo.availableList = [avail('a')];
      m.foreground.add(const PushMessage(data: {'kind': 'delivery_available', 'order_id': _order}));
      await t.pump();
      await t.pump();
      expect(repo.availableCalls, greaterThan(base));
      expect(find.byKey(const Key('available-a')), findsOneWidget);
      expect(app.player.playing, isTrue);
    });

    testWidgets('push delivery_waiting a schermata nascosta (Turno): rilegge lo stesso', (t) async {
      final repo = FakeDeliveriesRepository();
      final m = FakeMessaging();
      final app = await _start(t, deliveries: repo, messaging: m);
      await app.go('/shift');
      final base = repo.availableCalls;
      m.foreground.add(const PushMessage(data: {'kind': 'delivery_waiting', 'order_id': _order}));
      await t.pump();
      await t.pump();
      expect(repo.availableCalls, greaterThan(base));
    });

    testWidgets('push con turno chiuso: nessuna chiamata a available_deliveries', (t) async {
      final repo = FakeDeliveriesRepository();
      final m = FakeMessaging();
      await _start(t, deliveries: repo, messaging: m, shift: FakeShiftRepository());
      m.foreground.add(const PushMessage(data: {'kind': 'delivery_available', 'order_id': _order}));
      await t.pump();
      await t.pump();
      expect(repo.availableCalls, 0);
    });

    testWidgets('segnale Realtime a schermata visibile: rilegge; il canale si apre solo da attivo', (t) async {
      final repo = FakeDeliveriesRepository();
      final app = await _start(t, deliveries: repo);
      expect(app.signal.listens, greaterThan(0));
      final base = repo.availableCalls;
      repo.availableList = [avail('a')];
      app.signal.fire();
      await t.pump();
      await t.pump();
      expect(repo.availableCalls, greaterThan(base));
      // A schermata nascosta il canale si chiude: nessuna lettura dai segnali.
      await app.go('/shift');
      expect(app.signal.cancels, greaterThan(0));
      final hidden = repo.availableCalls;
      final hiddenMine = repo.mineCalls;
      app.signal.fire();
      await t.pump();
      expect(repo.availableCalls, hidden);
      expect(repo.mineCalls, hiddenMine);
    });

    testWidgets('un segnale recente fa saltare il giro di riserva', (t) async {
      final repo = FakeDeliveriesRepository();
      final app = await _start(t, deliveries: repo);
      await t.pump(const Duration(seconds: 8));
      app.signal.fire();
      await t.pump();
      final afterSignal = repo.availableCalls;
      await t.pump(const Duration(seconds: 5)); // il giro delle 12 s cade 5 s dopo il segnale
      expect(repo.availableCalls, afterSignal, reason: 'saltato: i dati sono di 5 s fa');
    });

    testWidgets('«Aggiorna» tirando giù rilegge', (t) async {
      final repo = FakeDeliveriesRepository();
      await _start(t, deliveries: repo);
      final base = repo.availableCalls;
      await t.fling(find.byKey(const Key('deliveries-list')), const Offset(0, 400), 1000);
      await t.pumpAndSettle();
      expect(repo.availableCalls, greaterThan(base));
    });
  });

  group('errori di lettura e turno chiuso dal sistema', () {
    testWidgets('rete persa: messaggio e «Riprova»; l\'elenco precedente resta', (t) async {
      final repo = FakeDeliveriesRepository()..availableList = [avail('a')];
      await _start(t, deliveries: repo);
      repo.availableError = FakeSocketException();
      await t.pump(_poll);
      await t.pump();
      expect(find.text('Connessione assente: controlla internet e riprova'), findsOneWidget);
      expect(find.byKey(const Key('available-a')), findsOneWidget);
      repo.availableError = null;
      await t.tap(find.byKey(const Key('deliveries-retry')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('deliveries-error')), findsNothing);
    });

    testWidgets('not_in_shift: elenco svuotato e turno riletto (turno chiuso dal locale)', (t) async {
      final shift = FakeShiftRepository(shift: shiftAt(t0));
      final repo = FakeDeliveriesRepository()..availableList = [avail('a')];
      await _start(t, deliveries: repo, shift: shift);
      expect(find.byKey(const Key('available-a')), findsOneWidget);
      shift.shift = null;
      repo.availableError = rpcError('not_in_shift');
      await t.pump(_poll);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('available-a')), findsNothing);
      expect(find.text('Apri il turno per vedere le consegne'), findsOneWidget);
      expect(find.byKey(const Key('deliveries-closed-by-system')), findsOneWidget);
    });
  });

  group('avviso dal tocco su una notifica', () {
    testWidgets('annullo: «non portarla» sull\'elenco', (t) async {
      final app = await _start(t, at: '/deliveries?notice=cancelled&order=$_order');
      expect(app.location, startsWith('/deliveries'));
      expect(find.text('Una consegna è stata annullata dal locale: non portarla.'), findsOneWidget);
      await t.tap(find.byKey(const Key('deliveries-notice-ok')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('deliveries-notice')), findsNothing);
    });

    testWidgets('riassegnazione', (t) async {
      await _start(t, at: '/deliveries?notice=released&order=$_order');
      expect(find.text('Una consegna è stata riassegnata dal locale: non portarla.'), findsOneWidget);
    });

    testWidgets('tocco sulla notifica ad app chiusa: apre l\'elenco e lo rilegge', (t) async {
      final repo = FakeDeliveriesRepository()..availableList = [avail('a')];
      final m = FakeMessaging(initial: {'kind': 'delivery_available', 'order_id': _order});
      final app = await pumpRiderApp(
        t,
        userId: 'r-1',
        shift: FakeShiftRepository(shift: shiftAt(t0)),
        deliveries: repo,
        messaging: m,
        now: _now,
        size: const Size(412, 892),
      );
      await t.pumpAndSettle();
      expect(app.location, '/deliveries');
      expect(find.byKey(const Key('available-a')), findsOneWidget);
    });
  });

  group('allarme in-app: solo id nuovi', () {
    testWidgets('primo caricamento quieto; un id nuovo suona una volta; i ricarichi non lo riaccendono', (t) async {
      final repo = FakeDeliveriesRepository()..availableList = [avail('a')];
      final app = await _start(t, deliveries: repo);
      expect(app.player.starts, 0, reason: 'a era già lì: nessun suono');
      repo.availableList = [avail('a'), avail('b')];
      await t.pump(_poll);
      await t.pump();
      expect(app.player.starts, 1);
      await t.tap(find.byKey(const Key('alarm-silence')));
      await t.pump();
      await t.pump(_poll);
      await t.pump(_poll);
      expect(app.player.starts, 1, reason: 'ricarichi senza id nuovi: nessun suono');
      expect(find.byKey(const Key('alarm-banner')), findsNothing);
    });

    testWidgets('niente allarme se sto già portando una consegna', (t) async {
      final repo = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      final app = await _start(t, deliveries: repo);
      repo.availableList = [avail('b')];
      await t.pump(_poll);
      await t.pump();
      expect(find.byKey(const Key('available-b')), findsOneWidget);
      expect(app.player.starts, 0);
    });
  });
}
