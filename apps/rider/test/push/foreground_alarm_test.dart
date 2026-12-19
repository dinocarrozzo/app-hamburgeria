import 'package:flutter_test/flutter_test.dart';
import 'package:rider/push/foreground_alarm.dart';

import '../support/fakes.dart';

void main() {
  late FakeAlertPlayer player;
  late ProviderHolder h;

  // Ogni prova finisce con reset(): il tetto di 45 s è un Timer e non deve restare pendente.
  void alarmTest(String name, Future<void> Function(WidgetTester t) body) {
    testWidgets(name, (t) async {
      player = FakeAlertPlayer();
      h = ProviderHolder(player);
      addTearDown(h.dispose);
      await body(t);
      h.alarm.reset();
    });
  }

  test('la durata massima predefinita è quella della sirena (45 s)', () {
    expect(foregroundAlarmMaxDuration, const Duration(seconds: 45));
  });

  alarmTest('avvio: suono in ciclo una sola volta anche con più avvisi', (t) async {
    h.alarm.trigger('a');
    h.alarm.trigger('b');
    h.alarm.trigger('a');
    expect(h.state.orderIds, {'a', 'b'});
    expect(player.starts, 1);
  });

  alarmTest('tetto di 45 s: poi suono e banner si fermano', (t) async {
    h.alarm.trigger('a');
    await t.pump(const Duration(seconds: 44));
    expect(h.state.active, isTrue);
    expect(player.playing, isTrue);
    await t.pump(const Duration(seconds: 2));
    expect(h.state.active, isFalse);
    expect(player.playing, isFalse);
  });

  alarmTest('un rinvio riavvia il tetto', (t) async {
    h.alarm.trigger('a');
    await t.pump(const Duration(seconds: 40));
    h.alarm.trigger('a');
    await t.pump(const Duration(seconds: 40));
    expect(h.state.active, isTrue, reason: 'il tetto è ripartito col rinvio');
    await t.pump(const Duration(seconds: 6));
    expect(h.state.active, isFalse);
  });

  alarmTest('«Silenzia»: ferma subito; quella consegna non riaccende l\'allarme finché è libera', (t) async {
    h.alarm.trigger('a');
    h.alarm.silence();
    expect(h.state.active, isFalse);
    expect(player.playing, isFalse);
    h.alarm.trigger('a');
    expect(h.state.active, isFalse, reason: 'rinvio della stessa consegna dopo «Silenzia»');
    h.alarm.trigger('b');
    expect(h.state.orderIds, {'b'}, reason: 'una consegna nuova suona');
    // quando la consegna sparisce e poi ricompare è di nuovo nuova
    h.alarm.silence();
    h.alarm.orderGone('a');
    h.alarm.trigger('a');
    expect(h.state.orderIds, {'a'});
  });

  alarmTest('presa o annullo: si toglie solo quella consegna; con nessuna rimasta il suono si ferma', (t) async {
    h.alarm.trigger('a');
    h.alarm.trigger('b');
    h.alarm.orderGone('a');
    expect(h.state.orderIds, {'b'});
    expect(player.playing, isTrue);
    h.alarm.orderGone('b');
    expect(h.state.active, isFalse);
    expect(player.playing, isFalse);
    h.alarm.orderGone('zzz'); // non c'è: nessun errore
  });

  alarmTest('elenco caricato: suona solo per gli id NUOVI (con memoria di quelli visti)', (t) async {
    h.alarm.listLoaded({'a'}, quiet: true);
    expect(h.state.active, isFalse, reason: 'primo caricamento silenzioso');
    h.alarm.listLoaded({'a'});
    expect(player.starts, 0, reason: 'nessun id nuovo: nessun suono a ogni ricarico');
    h.alarm.listLoaded({'a', 'b'});
    expect(h.state.orderIds, {'b'});
    expect(player.starts, 1);
    h.alarm.listLoaded({'a', 'b'});
    h.alarm.listLoaded({'a', 'b'});
    expect(player.starts, 1, reason: 'ricarichi successivi non riavviano');
  });

  alarmTest('consegna scomparsa dall\'elenco (presa da altri): allarme tolto', (t) async {
    h.alarm.listLoaded({'a', 'b'});
    expect(h.state.orderIds, {'a', 'b'});
    h.alarm.listLoaded({'b'});
    expect(h.state.orderIds, {'b'});
    h.alarm.listLoaded(<String>{});
    expect(h.state.active, isFalse);
    expect(player.playing, isFalse);
    h.alarm.listLoaded({'a'});
    expect(h.state.orderIds, {'a'}, reason: 'se ricompare è di nuovo nuova');
  });

  alarmTest('reset (uscita dall\'account): niente suono né memoria', (t) async {
    h.alarm.trigger('a');
    h.alarm.silence();
    h.alarm.trigger('b');
    h.alarm.reset();
    expect(h.state.active, isFalse);
    expect(player.playing, isFalse);
    h.alarm.trigger('a');
    expect(h.state.orderIds, {'a'}, reason: 'la memoria dei silenziati non passa al rider dopo');
  });
}

/// Contenitore Riverpod con il suono finto, per i test di unità dell'allarme.
class ProviderHolder {
  ProviderHolder(FakeAlertPlayer player)
      : container = alarmContainer(player) {
    // mantiene vivo il provider
    container.listen(foregroundAlarmProvider, (_, _) {});
  }

  final dynamic container;
  ForegroundAlarm get alarm => container.read(foregroundAlarmProvider.notifier) as ForegroundAlarm;
  AlarmState get state => container.read(foregroundAlarmProvider) as AlarmState;
  void dispose() => container.dispose();
}
