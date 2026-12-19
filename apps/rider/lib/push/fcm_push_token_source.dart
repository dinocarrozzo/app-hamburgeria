// Copiato da apps/customer/lib/push/fcm_push_token_source.dart (piano Fase 3, D1); adattato per l'app rider.
import 'package:flutter/foundation.dart';

import 'messaging_facade.dart';
import 'push_token_source.dart';

/// Token FCM del telefono (`push_tokens.platform` = [platform], `app = 'rider'`).
/// Il token non viene mai scritto nei log.
class FcmPushTokenSource implements PushTokenSource {
  FcmPushTokenSource(this._messaging, {required this.platform, void Function(String message)? log})
      : assert(platform == 'android'),
        _log = log ?? ((m) => debugPrint(m));

  final MessagingFacade _messaging;
  final void Function(String message) _log;

  @override
  final String platform;

  @override
  Future<String?> currentToken() => _messaging.getToken();

  @override
  Stream<String> onTokenRefresh() => _messaging.onTokenRefresh;

  @override
  Future<PushPermission> requestPermission() async {
    try {
      return await _messaging.requestPermission();
    } catch (e) {
      _log('Notifiche: richiesta del permesso non riuscita (${e.runtimeType})');
      return PushPermission.unknown;
    }
  }

  @override
  Future<PushPermission> permissionStatus() async {
    try {
      return await _messaging.permissionStatus();
    } catch (e) {
      _log('Notifiche: lettura del permesso non riuscita (${e.runtimeType})');
      return PushPermission.unknown;
    }
  }
}
