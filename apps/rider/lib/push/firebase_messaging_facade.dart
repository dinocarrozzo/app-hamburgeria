// Copiato da apps/customer/lib/push/firebase_messaging_facade.dart (piano Fase 3, D1); adattato per l'app rider.
import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';

import 'messaging_facade.dart';
import 'push_token_source.dart';

/// [MessagingFacade] reale (Android, solo dopo `Firebase.initializeApp()` riuscito).
class FirebaseMessagingFacade implements MessagingFacade {
  FirebaseMessagingFacade([FirebaseMessaging? messaging])
      : _m = messaging ?? FirebaseMessaging.instance {
    // Android: con l'app in primo piano il sistema NON mostra la notifica; l'app mostra il proprio
    // allarme interno (ForegroundAlarm). Questa impostazione vale solo per iOS e qui non ha effetto.
    unawaited(_m
        .setForegroundNotificationPresentationOptions(alert: false, badge: false, sound: false)
        .catchError((Object _) {}));
  }

  final FirebaseMessaging _m;

  static PushPermission _map(NotificationSettings s) => switch (s.authorizationStatus) {
        AuthorizationStatus.authorized || AuthorizationStatus.provisional => PushPermission.granted,
        AuthorizationStatus.denied || AuthorizationStatus.deniedPermanently => PushPermission.denied,
        AuthorizationStatus.notDetermined => PushPermission.unknown,
      };

  @override
  Future<PushPermission> requestPermission() async =>
      _map(await _m.requestPermission(alert: true, badge: true, sound: true));

  @override
  Future<PushPermission> permissionStatus() async => _map(await _m.getNotificationSettings());

  // getToken/onTokenRefresh sono deprecati in firebase_messaging 17 a favore di
  // register()/onRegistered, che però restituiscono il Firebase Installation ID per il nuovo
  // "direct send". send-push invia con FCM HTTP v1 a `message.token`, cioè al TOKEN DI
  // REGISTRAZIONE: finché il backend non passa al nuovo modello servono questi due.
  @override
  // ignore: deprecated_member_use
  Future<String?> getToken() => _m.getToken();

  @override
  // ignore: deprecated_member_use
  Stream<String> get onTokenRefresh => _m.onTokenRefresh;

  @override
  Stream<Map<String, dynamic>> get onMessageOpenedApp =>
      FirebaseMessaging.onMessageOpenedApp.map((m) => m.data);

  @override
  Future<Map<String, dynamic>?> getInitialMessage() async => (await _m.getInitialMessage())?.data;

  @override
  Stream<PushMessage> get onMessage => FirebaseMessaging.onMessage.map(
        (m) => PushMessage(data: m.data, title: m.notification?.title, body: m.notification?.body),
      );
}
