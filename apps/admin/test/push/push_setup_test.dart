import 'dart:async';

import 'package:admin/push/fcm_push_token_source.dart';
import 'package:admin/push/push_setup.dart';
import 'package:admin/push/push_token_source.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_messaging.dart';

void main() {
  late List<String> logs;
  late int created;
  late FakeMessaging messaging;
  setUp(() {
    logs = [];
    created = 0;
    messaging = FakeMessaging();
  });

  Future<PushSetup> run({
    bool isAndroid = true,
    Future<void> Function()? init,
    Duration timeout = const Duration(seconds: 10),
  }) =>
      initPushSetup(
        isAndroid: isAndroid,
        initializeFirebase: init ?? () async {},
        createMessaging: () {
          created++;
          return messaging;
        },
        timeout: timeout,
        log: logs.add,
      );

  test('Android con Firebase configurato: sorgente FCM e messaggistica attive', () async {
    final s = await run();
    expect(s.source, isA<FcmPushTokenSource>());
    expect(s.source.platform, 'android');
    expect(s.messaging, same(messaging));
    expect(s.enabled, isTrue);
  });

  test('Firebase non configurato (initializeApp lancia): nessun push, l\'app parte', () async {
    final s = await run(init: () async => throw Exception('[core/not-initialized] no google-services.json'));
    expect(s.source, isA<NoPushTokenSource>());
    expect(s.messaging, isNull);
    expect(s.enabled, isFalse);
    expect(created, 0);
    expect(logs.single, contains('Firebase non configurato'));
  });

  test('errore sincrono di initializeApp: stesso ripiego', () async {
    final s = await run(init: () => throw StateError('sync'));
    expect(s.source, isA<NoPushTokenSource>());
  });

  test('initializeApp che non risponde: ripiego dopo il timeout', () async {
    final s = await run(
        init: () => Completer<void>().future, timeout: const Duration(milliseconds: 10));
    expect(s.source, isA<NoPushTokenSource>());
    expect(s.messaging, isNull);
  });

  test('creazione della messaggistica che lancia: ripiego', () async {
    final s = await initPushSetup(
      isAndroid: true,
      initializeFirebase: () async {},
      createMessaging: () => throw StateError('boom'),
      log: logs.add,
    );
    expect(s.source, isA<NoPushTokenSource>());
    expect(s.messaging, isNull);
  });

  test('web/altre piattaforme: Firebase non viene nemmeno inizializzato', () async {
    var inits = 0;
    final s = await run(isAndroid: false, init: () async => inits++);
    expect(inits, 0);
    expect(s.source, isA<NoPushTokenSource>());
    expect(s.messaging, isNull);
  });
}
