import 'dart:async';

import 'package:admin/push/push_registrar.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  late FakePushBackend backend;
  late FakePushTokenSource source;
  late List<String> logs;
  late PushRegistrar registrar;

  setUp(() {
    backend = FakePushBackend();
    source = FakePushTokenSource(token: 'tok-1');
    logs = [];
    registrar = PushRegistrar(backend: backend, source: source, log: logs.add);
  });
  tearDown(() => registrar.dispose());

  test('staff: registra il token con app "staff" e la piattaforma della sorgente', () async {
    await registrar.start(staffProfile);
    expect(backend.registered, [(token: 'tok-1', platform: 'android', app: 'staff')]);
  });

  test('admin: registra', () async {
    await registrar.start(adminProfile);
    expect(backend.registered, hasLength(1));
    expect(backend.registered.single.app, 'staff');
  });

  test('customer: nessuna registrazione', () async {
    await registrar.start(customerProfile);
    expect(backend.registered, isEmpty);
  });

  test('rider: nessuna registrazione di un token staff', () async {
    await registrar.start(riderProfile);
    expect(backend.registered, isEmpty);
  });

  test('un rinnovo del token viene ri-registrato e diventa l\'ultimo', () async {
    await registrar.start(staffProfile);
    source.refresh.add('tok-2');
    await Future<void>.delayed(Duration.zero);
    expect(backend.registered.map((r) => r.token), ['tok-1', 'tok-2']);
    await registrar.unregister();
    expect(backend.unregistered, ['tok-2']);
  });

  test('unregister senza token registrato: nessuna chiamata', () async {
    source.token = null;
    await registrar.start(staffProfile);
    await registrar.unregister();
    expect(backend.unregistered, isEmpty);
    await registrar.unregister();
    expect(backend.unregistered, isEmpty);
  });

  test('token nullo o vuoto: il backend non viene mai chiamato', () async {
    source.token = null;
    await registrar.start(staffProfile);
    source.token = '';
    await registrar.start(adminProfile);
    expect(backend.registered, isEmpty);
  });

  test('errori di registrazione: nessuna eccezione, log senza token', () async {
    backend.registerError = Exception('boom tok-1');
    await registrar.start(staffProfile);
    expect(logs, isNotEmpty);
    expect(logs.join(), isNot(contains('tok-1')));
    source.refresh.add('tok-2');
    await Future<void>.delayed(Duration.zero);
    expect(logs.join(), isNot(contains('tok-2')));
  });

  test('errore nella lettura del token: nessuna eccezione', () async {
    source.tokenError = Exception('fcm');
    await registrar.start(staffProfile);
    expect(logs, isNotEmpty);
  });

  test('errore di unregister: nessuna eccezione, log senza token', () async {
    await registrar.start(staffProfile);
    backend.unregisterError = Exception('rete');
    await registrar.unregister();
    expect(logs.join(), isNot(contains('tok-1')));
    expect(logs, isNotEmpty);
  });

  test('start è idempotente per lo stesso utente', () async {
    await registrar.start(staffProfile);
    await registrar.start(staffProfile);
    expect(backend.registered, hasLength(1));
    // Una sola sottoscrizione ai rinnovi.
    source.refresh.add('tok-2');
    await Future<void>.delayed(Duration.zero);
    expect(backend.registered, hasLength(2));
  });

  test('start con un altro utente ri-registra (il token passa al nuovo utente)', () async {
    await registrar.start(staffProfile);
    await registrar.start(adminProfile);
    expect(backend.registered, hasLength(2));
  });

  test('dopo unregister un rinnovo non registra più', () async {
    await registrar.start(staffProfile);
    await registrar.unregister();
    source.refresh.add('tok-9');
    await Future<void>.delayed(Duration.zero);
    expect(backend.registered, hasLength(1));
  });

  test('logout durante una registrazione in corso: register poi unregister, nulla resta',
      () async {
    final gate = Completer<void>();
    backend.registerGate = gate;
    unawaited(registrar.start(staffProfile));
    await Future<void>.delayed(Duration.zero);
    final done = registrar.unregister();
    await Future<void>.delayed(Duration.zero);
    expect(backend.unregistered, isEmpty); // attende la registrazione in corso
    gate.complete();
    await done;
    expect(backend.log.entries, ['register:tok-1', 'unregister:tok-1']);
    expect(backend.unregistered, ['tok-1']);
    // Un secondo unregister non fa nulla.
    await registrar.unregister();
    expect(backend.unregistered, ['tok-1']);
  });

  test('registrazione in corso fallita: unregister non annulla nulla', () async {
    final gate = Completer<void>();
    backend.registerGate = gate;
    backend.registerError = Exception('x');
    unawaited(registrar.start(staffProfile));
    await Future<void>.delayed(Duration.zero);
    final done = registrar.unregister();
    gate.complete();
    await done;
    expect(backend.unregistered, isEmpty);
  });

  test('unregister è limitato dal timeout e non lancia', () async {
    final slow = PushRegistrar(
        backend: backend,
        source: source,
        log: logs.add,
        timeout: const Duration(milliseconds: 20));
    await slow.start(staffProfile);
    backend.unregisterGate = Completer<void>();
    await slow.unregister();
    expect(logs, isNotEmpty);
    expect(logs.join(), isNot(contains('tok-1')));
    slow.dispose();
  });

  test('currentToken che non risponde: start termina col timeout e logga senza token',
      () async {
    final r = PushRegistrar(
        backend: backend,
        source: source,
        log: logs.add,
        timeout: const Duration(milliseconds: 20));
    source.tokenGate = Completer<String?>();
    await r.start(staffProfile);
    expect(logs, isNotEmpty);
    expect(backend.registered, isEmpty);
    r.dispose();
  }, timeout: const Timeout(Duration(seconds: 3)));

  test('register che non risponde: start termina col timeout e logga senza token',
      () async {
    final r = PushRegistrar(
        backend: backend,
        source: source,
        log: logs.add,
        timeout: const Duration(milliseconds: 20));
    backend.registerGate = Completer<void>();
    await r.start(staffProfile);
    expect(logs, isNotEmpty);
    expect(logs.join(), isNot(contains('tok-1')));
    expect(backend.registered, isEmpty);
    r.dispose();
  }, timeout: const Timeout(Duration(seconds: 3)));
}
