import 'dart:async';

import 'package:admin/auth/role_provider.dart';
import 'package:admin/push/push_registrar.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

/// Timer finti: registrano il ritardo richiesto, scattano solo con [fireNext].
class FakeTimers {
  final List<FakeTimer> scheduled = [];

  Timer call(Duration delay, void Function() callback) {
    final t = FakeTimer(delay, callback);
    scheduled.add(t);
    return t;
  }

  List<Duration> get delays => [for (final t in scheduled) t.delay];
  List<FakeTimer> get active => [for (final t in scheduled) if (t.isActive) t];

  /// Fa scattare l'unico timer attivo e lascia finire il tentativo.
  Future<void> fireNext() async {
    expect(active, hasLength(1), reason: 'atteso un solo ritento in programma');
    active.single.fire();
    await pumpMicrotasks();
  }
}

class FakeTimer implements Timer {
  FakeTimer(this.delay, this._callback);

  final Duration delay;
  final void Function() _callback;
  bool _active = true;

  void fire() {
    if (!_active) return;
    _active = false;
    _callback();
  }

  @override
  void cancel() => _active = false;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;
}

Future<void> pumpMicrotasks() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

const secondStaff = Profile(id: 'u-staff-2', role: AppRole.staff, locationId: 'loc-1');

void main() {
  late FakePushBackend backend;
  late FakePushTokenSource source;
  late FakeTimers timers;
  late List<String> logs;
  late PushRegistrar registrar;

  setUp(() {
    backend = FakePushBackend();
    source = FakePushTokenSource(token: 'SECRET-TOKEN-1');
    timers = FakeTimers();
    logs = [];
    registrar = PushRegistrar(backend: backend, source: source, log: logs.add, timer: timers.call);
  });
  tearDown(() => registrar.dispose());

  List<String> attempts() =>
      [for (final e in backend.log.entries) if (e.startsWith('register:')) e];

  test('ritardi esatti: 30 s, 2 min, 10 min, 10 min; poi si ferma (5 tentativi in tutto)', () async {
    backend.registerError = Exception('rete');
    await registrar.start(staffProfile);
    expect(attempts(), hasLength(1));
    for (var i = 0; i < 4; i++) {
      await timers.fireNext();
    }
    expect(timers.delays, const [
      Duration(seconds: 30),
      Duration(minutes: 2),
      Duration(minutes: 10),
      Duration(minutes: 10),
    ]);
    expect(attempts(), hasLength(5));
    expect(timers.active, isEmpty, reason: 'niente sesto tentativo');
    expect(PushRegistrar.maxAttempts, 5);
  });

  test('il ritento che riesce registra il token e si ferma', () async {
    backend.registerError = Exception('rete');
    await registrar.start(staffProfile);
    await timers.fireNext();
    backend.registerError = null;
    await timers.fireNext();
    expect(backend.registered.map((r) => r.token), ['SECRET-TOKEN-1']);
    expect(timers.active, isEmpty);
    await registrar.unregister();
    expect(backend.unregistered, ['SECRET-TOKEN-1']);
  });

  test('successo al primo colpo: nessun ritento in programma', () async {
    await registrar.start(staffProfile);
    expect(timers.scheduled, isEmpty);
  });

  test('unregister annulla il ritento in programma', () async {
    backend.registerError = Exception('rete');
    await registrar.start(staffProfile);
    expect(timers.active, hasLength(1));
    await registrar.unregister();
    expect(timers.active, isEmpty);
    timers.scheduled.single.fire(); // anche se scattasse: nulla
    await pumpMicrotasks();
    expect(attempts(), hasLength(1));
  });

  test('cambio utente: il ritento del vecchio utente è annullato', () async {
    backend.registerError = Exception('rete');
    await registrar.start(staffProfile);
    final old = timers.active.single;
    await registrar.start(secondStaff);
    expect(old.isActive, isFalse);
    // il nuovo utente ha il suo ritento, partito da capo (30 s)
    expect(timers.active.single.delay, const Duration(seconds: 30));
  });

  test('un rinnovo del token azzera i tentativi; un rinnovo riuscito ferma i ritenti', () async {
    backend.registerError = Exception('rete');
    await registrar.start(staffProfile);
    await timers.fireNext(); // 2° tentativo fallito, ora in programma 2 min
    expect(timers.active.single.delay, const Duration(minutes: 2));
    source.refresh.add('SECRET-TOKEN-2'); // fallisce anch'esso: ripartenza da 30 s
    await pumpMicrotasks();
    expect(timers.active.single.delay, const Duration(seconds: 30));
    backend.registerError = null;
    source.refresh.add('SECRET-TOKEN-3');
    await pumpMicrotasks();
    expect(timers.active, isEmpty);
    expect(backend.registered.map((r) => r.token), ['SECRET-TOKEN-3']);
  });

  test('un ritento in ritardo del vecchio token non ripianifica dopo un rinnovo', () async {
    final gate = Completer<void>();
    backend.registerError = Exception('rete');
    await registrar.start(staffProfile);
    backend.registerGate = gate; // il prossimo tentativo resta in volo
    timers.active.single.fire();
    await pumpMicrotasks();
    backend.registerGate = null;
    backend.registerError = null;
    source.refresh.add('SECRET-TOKEN-2'); // riesce
    await pumpMicrotasks();
    backend.registerError = Exception('rete');
    gate.complete(); // il vecchio tentativo fallisce ora
    await pumpMicrotasks();
    expect(timers.active, isEmpty);
  });

  test('lettura del token fallita (es. FCM non raggiungibile): stessi ritenti', () async {
    source.tokenError = Exception('SERVICE_NOT_AVAILABLE');
    await registrar.start(staffProfile);
    expect(timers.active.single.delay, const Duration(seconds: 30));
    source.tokenError = null;
    await timers.fireNext();
    expect(backend.registered.map((r) => r.token), ['SECRET-TOKEN-1']);
    expect(timers.active, isEmpty);
  });

  test('token assente (null): nessun ritento', () async {
    source.token = null;
    await registrar.start(staffProfile);
    expect(timers.scheduled, isEmpty);
  });

  test('il token non compare mai nei log, nemmeno dopo tutti i ritenti', () async {
    backend.registerError = Exception('boom SECRET-TOKEN-1');
    await registrar.start(staffProfile);
    for (var i = 0; i < 4; i++) {
      await timers.fireNext();
    }
    expect(logs, isNotEmpty);
    expect(logs.join('\n'), isNot(contains('SECRET-TOKEN')));
    expect(logs.last, contains('5'));
  });

  test('dispose annulla il ritento', () async {
    backend.registerError = Exception('rete');
    await registrar.start(staffProfile);
    registrar.dispose();
    expect(timers.active, isEmpty);
  });

  group('retryIfGaveUp (app tornata in primo piano)', () {
    Future<void> giveUp() async {
      backend.registerError = Exception('rete');
      await registrar.start(staffProfile);
      for (var i = 0; i < 4; i++) {
        await timers.fireNext();
      }
      expect(attempts(), hasLength(5));
      expect(timers.active, isEmpty);
    }

    test('dopo l\'abbandono: riparte da capo e registra una volta', () async {
      await giveUp();
      backend.registerError = null;
      await registrar.retryIfGaveUp();
      expect(attempts(), hasLength(6));
      expect(backend.registered.map((r) => r.token), ['SECRET-TOKEN-1']);
      expect(timers.active, isEmpty);
      await registrar.retryIfGaveUp(); // già registrato: nulla
      expect(attempts(), hasLength(6));
    });

    test('dopo l\'abbandono, se fallisce ancora: tentativi azzerati (di nuovo 30 s)', () async {
      await giveUp();
      await registrar.retryIfGaveUp();
      expect(timers.active.single.delay, const Duration(seconds: 30));
    });

    test('nessun effetto se registrato', () async {
      await registrar.start(staffProfile);
      await registrar.retryIfGaveUp();
      expect(attempts(), hasLength(1));
    });

    test('nessun effetto se un ritento è già in programma', () async {
      backend.registerError = Exception('rete');
      await registrar.start(staffProfile);
      await registrar.retryIfGaveUp();
      expect(attempts(), hasLength(1));
      expect(timers.active, hasLength(1));
    });

    test('nessun effetto prima di start o dopo unregister', () async {
      await registrar.retryIfGaveUp();
      expect(attempts(), isEmpty);
      await giveUp();
      await registrar.unregister();
      await registrar.retryIfGaveUp();
      expect(attempts(), hasLength(5));
    });
  });
}
