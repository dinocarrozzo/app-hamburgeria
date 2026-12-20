import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rider/shift/shift_controller.dart';
import 'package:rider/shift/shift_errors.dart';

import '../support/delivery_fakes.dart';
import '../support/harness.dart';

// 19:00 a Roma = 18:00 UTC.
final _now = t0.add(const Duration(hours: 2, minutes: 5));

Future<TestApp> _open(WidgetTester t, FakeShiftRepository shift, {DateTime? now}) async {
  final app = await pumpRiderApp(t, userId: 'r-1', shift: shift, now: now ?? _now);
  await app.go('/shift');
  return app;
}

void main() {
  group('turno chiuso', () {
    testWidgets('mostra «Inizia il turno» grande e nessuna sede', (t) async {
      await _open(t, FakeShiftRepository());
      expect(find.text('Turno chiuso'), findsOneWidget);
      expect(find.byKey(const Key('shift-start')), findsOneWidget);
      expect(t.getSize(find.byKey(const Key('shift-start'))).height, greaterThanOrEqualTo(64));
    });

    testWidgets('un tocco apre il turno: una sola chiamata, poi sede, ora di inizio e durata', (t) async {
      final shift = FakeShiftRepository()..nextStart = t0;
      await _open(t, shift);
      await t.tap(find.byKey(const Key('shift-start')));
      await t.pumpAndSettle();
      expect(shift.starts, 1);
      expect(find.text('Turno aperto'), findsOneWidget);
      expect(find.text('Sede: Lequile'), findsOneWidget);
      expect(find.text('Iniziato alle 19:00'), findsOneWidget);
      expect(find.text('Durata: 2 h 05 min'), findsOneWidget);
      expect(find.byKey(const Key('shift-long-warning')), findsNothing);
    });

    testWidgets('doppio tocco su «Inizia il turno»: una sola chiamata', (t) async {
      final shift = FakeShiftRepository()..startGate = Completer<void>();
      await _open(t, shift);
      final button = find.byKey(const Key('shift-start'));
      await t.tap(button);
      await t.tap(button, warnIfMissed: false);
      await t.pump();
      expect(find.text('Apro il turno…'), findsOneWidget);
      expect(shift.starts, 1);
      shift.startGate!.complete();
      await t.pumpAndSettle();
      expect(shift.starts, 1);
    });

    testWidgets('shift_already_open: si ricarica, nessun errore', (t) async {
      final shift = FakeShiftRepository();
      await _open(t, shift);
      shift
        ..startError = rpcError('shift_already_open')
        ..startAppliesOnError = true;
      await t.tap(find.byKey(const Key('shift-start')));
      await t.pumpAndSettle();
      expect(find.text('Turno aperto'), findsOneWidget);
      expect(find.byKey(const Key('shift-message')), findsNothing);
    });

    for (final c in [
      ('forbidden', 'Questo account non può aprire il turno'),
      ('not_authenticated', 'Sessione scaduta: esci e accedi di nuovo'),
      ('qualcosa_di_nuovo', 'Qualcosa non ha funzionato. Riprova tra poco.'),
    ]) {
      testWidgets('errore ${c.$1}: testo italiano semplice, turno resta chiuso', (t) async {
        final shift = FakeShiftRepository()..startError = rpcError(c.$1);
        await _open(t, shift);
        await t.tap(find.byKey(const Key('shift-start')));
        await t.pumpAndSettle();
        expect(find.text(c.$2), findsOneWidget);
        expect(find.text('Turno chiuso'), findsOneWidget);
        expect(find.textContaining(c.$1), findsNothing, reason: 'mai il codice grezzo');
      });
    }

    testWidgets('rete persa ma il turno è stato aperto: si rilegge e risulta aperto', (t) async {
      final shift = FakeShiftRepository();
      await _open(t, shift);
      shift
        ..startError = FakeSocketException()
        ..startAppliesOnError = true;
      await t.tap(find.byKey(const Key('shift-start')));
      await t.pumpAndSettle();
      expect(find.text('Turno aperto'), findsOneWidget);
      expect(find.byKey(const Key('shift-message')), findsNothing);
    });

    testWidgets('rete persa e turno non aperto: messaggio di connessione', (t) async {
      final shift = FakeShiftRepository()..startError = FakeSocketException();
      await _open(t, shift);
      await t.tap(find.byKey(const Key('shift-start')));
      await t.pumpAndSettle();
      expect(find.textContaining('controlla la connessione'), findsOneWidget);
      expect(find.text('Turno chiuso'), findsOneWidget);
    });
  });

  group('turno aperto', () {
    testWidgets('chiudere chiede conferma; «No» non chiama nulla', (t) async {
      final shift = FakeShiftRepository(shift: shiftAt(t0));
      await _open(t, shift);
      await t.tap(find.byKey(const Key('shift-end')));
      await t.pumpAndSettle();
      expect(find.text('Chiudere il turno?'), findsOneWidget);
      await t.tap(find.byKey(const Key('shift-end-cancel')));
      await t.pumpAndSettle();
      expect(shift.ends, 0);
      expect(find.text('Turno aperto'), findsOneWidget);
    });

    testWidgets('conferma: end_shift una volta e turno chiuso (senza avviso «chiuso dal sistema»)', (t) async {
      final shift = FakeShiftRepository(shift: shiftAt(t0));
      final app = await _open(t, shift);
      await t.tap(find.byKey(const Key('shift-end')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('shift-end-confirm')));
      await t.pumpAndSettle();
      expect(shift.ends, 1);
      // Chiuso dal rider: si apre il report del turno e nessun avviso «chiuso dal sistema».
      expect(find.text('Report del turno'), findsOneWidget);
      expect(app.location, '/shift/report/sh-1');
      await app.go('/shift');
      expect(find.text('Turno chiuso'), findsOneWidget);
      expect(find.byKey(const Key('shift-closed-by-system')), findsNothing);
    });

    testWidgets('delivery_in_progress: spiegazione, il turno resta aperto', (t) async {
      final shift = FakeShiftRepository(shift: shiftAt(t0))..endError = rpcError('delivery_in_progress');
      await _open(t, shift);
      await t.tap(find.byKey(const Key('shift-end')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('shift-end-confirm')));
      await t.pumpAndSettle();
      expect(
        find.text('Hai una consegna in corso: concludila o rilasciala prima di chiudere il turno'),
        findsOneWidget,
      );
      expect(find.text('Turno aperto'), findsOneWidget);
    });

    testWidgets('no_open_shift: era già chiuso, si ricarica senza errore', (t) async {
      final shift = FakeShiftRepository(shift: shiftAt(t0));
      final app = await _open(t, shift);
      shift
        ..endError = rpcError('no_open_shift')
        ..endAppliesOnError = true;
      await t.tap(find.byKey(const Key('shift-end')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('shift-end-confirm')));
      await t.pumpAndSettle();
      await app.go('/shift');
      expect(find.text('Turno chiuso'), findsOneWidget);
      expect(find.byKey(const Key('shift-message')), findsNothing);
    });

    testWidgets('rete persa durante la chiusura ma chiuso sul server: risulta chiuso', (t) async {
      final shift = FakeShiftRepository(shift: shiftAt(t0));
      final app = await _open(t, shift);
      shift
        ..endError = FakeSocketException()
        ..endAppliesOnError = true;
      await t.tap(find.byKey(const Key('shift-end')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('shift-end-confirm')));
      await t.pumpAndSettle();
      await app.go('/shift');
      expect(find.text('Turno chiuso'), findsOneWidget);
    });

    testWidgets('dopo 12 ore compare «Il turno è aperto da N ore: vuoi chiuderlo?»', (t) async {
      final shift = FakeShiftRepository(shift: shiftAt(t0));
      await _open(t, shift, now: t0.add(const Duration(hours: 12, minutes: 1)));
      expect(find.text('Il turno è aperto da 12 ore: vuoi chiuderlo?'), findsOneWidget);
    });

    testWidgets('chiuso dal sistema mentre l\'app è aperta: avviso e turno chiuso', (t) async {
      final shift = FakeShiftRepository(shift: shiftAt(t0));
      await _open(t, shift);
      expect(find.text('Turno aperto'), findsOneWidget);
      shift.shift = null; // chiuso dal locale o dalla chiusura automatica
      await t.pump(const Duration(seconds: 31)); // rilettura del turno ogni 30 s
      await t.pumpAndSettle();
      expect(find.byKey(const Key('shift-closed-by-system')), findsOneWidget);
      expect(find.textContaining('chiuso dal locale o dal sistema'), findsOneWidget);
      expect(find.text('Turno chiuso'), findsOneWidget);
      await t.tap(find.byKey(const Key('shift-closed-ok')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('shift-closed-by-system')), findsNothing);
    });

    testWidgets('lettura periodica in volo mentre il rider chiude il turno: nessun falso «chiuso dal locale» (m-5)', (t) async {
      final shift = FakeShiftRepository(shift: shiftAt(t0));
      final app = await _open(t, shift);
      final gate = Completer<void>();
      shift.currentGate = gate;
      await t.pump(const Duration(seconds: 31)); // parte la lettura periodica e resta in attesa («aperto»)
      await app.container.read(shiftControllerProvider.notifier).end(openReport: false);
      await t.pump();
      expect(find.text('Turno chiuso'), findsOneWidget);
      // la vecchia risposta («aperto») arriva dopo la chiusura
      gate.complete();
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 31));
      await t.pumpAndSettle();
      expect(shift.ends, 1);
      expect(find.byKey(const Key('shift-closed-by-system')), findsNothing);
      expect(find.text('Turno chiuso'), findsOneWidget);
    });

    testWidgets('chiuso dal sistema: l\'elenco delle consegne lo dice', (t) async {
      final shift = FakeShiftRepository(shift: shiftAt(t0));
      final app = await _open(t, shift);
      shift.shift = null;
      app.container.read(shiftControllerProvider.notifier).reload();
      await t.pumpAndSettle();
      await app.go('/deliveries');
      expect(find.byKey(const Key('deliveries-closed-by-system')), findsOneWidget);
      expect(find.text('Apri il turno per vedere le consegne'), findsOneWidget);
    });
  });

  group('errore di lettura', () {
    testWidgets('«Riprova» rilegge il turno', (t) async {
      final shift = FakeShiftRepository()..currentError = FakeSocketException();
      await _open(t, shift);
      expect(find.byKey(const Key('shift-retry')), findsOneWidget);
      shift.currentError = null;
      await t.tap(find.byKey(const Key('shift-retry')));
      await t.pumpAndSettle();
      expect(find.text('Turno chiuso'), findsOneWidget);
    });
  });

  group('testi', () {
    test('describeStartShiftError / describeEndShiftError', () {
      expect(describeStartShiftError(rpcError('shift_already_open')).reload, isTrue);
      expect(describeEndShiftError(rpcError('no_open_shift')).reload, isTrue);
      expect(describeEndShiftError(rpcError('delivery_in_progress')).reload, isFalse);
    });

    test('formatDuration', () {
      expect(formatDuration(const Duration(minutes: 45)), '45 min');
      expect(formatDuration(const Duration(hours: 2, minutes: 5)), '2 h 05 min');
      expect(formatDuration(const Duration(minutes: -3)), '0 min');
    });
  });
}
