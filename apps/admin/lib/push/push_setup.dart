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

/// Inizializza Firebase solo su Android. Se Firebase non è configurato (nessun
/// `google-services.json` nella build: `initializeApp` lancia) o non risponde entro
/// [timeout], scrive un breve messaggio e restituisce "nessun push": l'app parte lo stesso
/// (pannello in tempo reale e avviso sonoro in-app). Non lancia mai.
Future<PushSetup> initPushSetup({
  required bool isAndroid,
  required Future<void> Function() initializeFirebase,
  required MessagingFacade Function() createMessaging,
  Duration timeout = const Duration(seconds: 10),
  void Function(String message)? log,
}) async {
  final print = log ?? ((m) => debugPrint(m));
  if (!isAndroid) return const PushSetup.disabled();
  try {
    await Future.sync(initializeFirebase).timeout(timeout);
    final messaging = createMessaging();
    return PushSetup(FcmPushTokenSource(messaging), messaging);
  } catch (e) {
    print('Firebase non configurato o non disponibile: notifiche push disattivate (${e.runtimeType})');
    return const PushSetup.disabled();
  }
}
