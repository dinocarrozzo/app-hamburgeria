import 'package:admin/push/fcm_push_token_source.dart';
import 'package:admin/push/push_token_source.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_messaging.dart';

void main() {
  late FakeMessaging messaging;
  late FcmPushTokenSource source;
  setUp(() {
    messaging = FakeMessaging();
    source = FcmPushTokenSource(messaging);
  });

  test('piattaforma android', () => expect(source.platform, 'android'));

  test('currentToken legge il token FCM; null resta null', () async {
    expect(await source.currentToken(), 'fcm-token-1');
    messaging.token = null;
    expect(await source.currentToken(), isNull);
  });

  test('un errore di getToken arriva al chiamante (il registrar lo gestisce e ritenta)', () async {
    messaging.tokenError = StateError('SERVICE_NOT_AVAILABLE');
    await expectLater(source.currentToken(), throwsStateError);
  });

  test('onTokenRefresh inoltra i nuovi token', () async {
    final got = <String>[];
    final sub = source.onTokenRefresh().listen(got.add);
    messaging.refresh.add('fcm-token-2');
    messaging.refresh.add('fcm-token-3');
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(got, ['fcm-token-2', 'fcm-token-3']);
  });

  test('requestPermission chiede il permesso e ne restituisce l\'esito', () async {
    for (final p in PushPermission.values) {
      messaging.permission = p;
      expect(await source.requestPermission(), p);
    }
    expect(messaging.permissionRequests, PushPermission.values.length);
  });

  test('requestPermission che lancia -> unknown (mai un errore verso il ciclo di vita)', () async {
    final logs = <String>[];
    final throwing = FcmPushTokenSource(_ThrowingPermission(), log: logs.add);
    expect(await throwing.requestPermission(), PushPermission.unknown);
    expect(await throwing.permissionStatus(), PushPermission.unknown);
    expect(logs, hasLength(2));
  });

  test('permissionStatus non chiede nulla all\'utente', () async {
    messaging.currentPermission = PushPermission.denied;
    expect(await source.permissionStatus(), PushPermission.denied);
    expect(messaging.permissionRequests, 0);
  });

  test('NoPushTokenSource: nessun permesso da chiedere', () async {
    const none = NoPushTokenSource();
    expect(await none.requestPermission(), PushPermission.notApplicable);
    expect(await none.permissionStatus(), PushPermission.notApplicable);
  });
}

class _ThrowingPermission extends FakeMessaging {
  @override
  Future<PushPermission> requestPermission() async => throw StateError('no activity');
  @override
  Future<PushPermission> permissionStatus() async => throw StateError('no activity');
}
