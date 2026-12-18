// Copiato da apps/admin/lib/push/push_setup.dart (piano Fase 2, D1); adattato: Android E iOS.
import 'dart:async';

import 'package:flutter/foundation.dart';

import 'fcm_push_token_source.dart';
import 'messaging_facade.dart';
import 'push_token_source.dart';

/// Esito dell'avvio delle push: sorgente del token e messaggistica (null = nessun push).
class PushSetup {
  const PushSetup(this.source, this.messaging);

  const PushSetup.disabled()
      : source = const NoPushTokenSource(),
        messaging = null;

  final PushTokenSource source;
  final MessagingFacade? messaging;

  bool get enabled => messaging != null;
}

/// Piattaforma push del dispositivo: 'android', 'ios' o null (web e altro: nessun push).
String? pushPlatformFor({required bool isWeb, required TargetPlatform platform}) {
  if (isWeb) return null;
  return switch (platform) {
    TargetPlatform.android => 'android',
    TargetPlatform.iOS => 'ios',
    _ => null,
  };
}

/// Inizializza Firebase solo su Android e iOS. Se Firebase non è configurato (nessun
/// `google-services.json` / `GoogleService-Info.plist` nella build: `initializeApp` lancia)
/// o non risponde entro [timeout], scrive un breve messaggio e restituisce "nessun push":
/// l'app parte lo stesso. Non lancia mai.
Future<PushSetup> initPushSetup({
  required String? platform,
  required Future<void> Function() initializeFirebase,
  required MessagingFacade Function() createMessaging,
  Duration timeout = const Duration(seconds: 10),
  void Function(String message)? log,
}) async {
  final print = log ?? ((m) => debugPrint(m));
  if (platform != 'android' && platform != 'ios') return const PushSetup.disabled();
  try {
    await Future.sync(initializeFirebase).timeout(timeout);
    final messaging = createMessaging();
    return PushSetup(FcmPushTokenSource(messaging, platform: platform!), messaging);
  } catch (e) {
    print('Firebase non configurato o non disponibile: notifiche push disattivate (${e.runtimeType})');
    return const PushSetup.disabled();
  }
}
