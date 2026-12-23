// Copiato da apps/admin/lib/push/firebase_messaging_facade.dart (piano Fase 2, D1); adattato per l'app clienti.
import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';

import 'messaging_facade.dart';
import 'push_token_source.dart';

PushPermission mapAuthorization(AuthorizationStatus status, {required bool deniedIsFinal}) => switch (status) {
      AuthorizationStatus.authorized || AuthorizationStatus.provisional => PushPermission.granted,
      AuthorizationStatus.denied => deniedIsFinal ? PushPermission.permanentlyDenied : PushPermission.denied,
      AuthorizationStatus.deniedPermanently => PushPermission.permanentlyDenied,
      AuthorizationStatus.notDetermined => PushPermission.unknown,
    };

/// [MessagingFacade] reale (Android e iOS, solo dopo `Firebase.initializeApp()` riuscito).
class FirebaseMessagingFacade implements MessagingFacade {
  FirebaseMessagingFacade({FirebaseMessaging? messaging, required this.deniedIsFinal})
      : _m = messaging ?? FirebaseMessaging.instance {
    // iOS: in primo piano il sistema NON mostra la notifica (alert, badge e suono spenti):
    // l'app mostra il proprio banner interno (piano D17, E2). Su Android non ha effetto.
    unawaited(_m
        .setForegroundNotificationPresentationOptions(alert: false, badge: false, sound: false)
        .catchError((Object _) {}));
  }

  final FirebaseMessaging _m;

  /// true se con lo stato «negato» il sistema non mostra più il dialogo: sempre su iOS (chiede
  /// una volta sola) e fino ad Android 12 (nessun permesso da chiedere, solo l'interruttore
  /// nelle impostazioni).
  final Future<bool> Function() deniedIsFinal;

  Future<PushPermission> _map(NotificationSettings s) async => mapAuthorization(
        s.authorizationStatus,
        deniedIsFinal: s.authorizationStatus == AuthorizationStatus.denied && await deniedIsFinal(),
      );

  @override
  Future<PushPermission> requestPermission() async =>
      await _map(await _m.requestPermission(alert: true, badge: true, sound: true));

  @override
  Future<PushPermission> permissionStatus() async => await _map(await _m.getNotificationSettings());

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
