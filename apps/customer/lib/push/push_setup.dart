// Copiato da apps/admin/lib/push/push_setup.dart (piano Fase 2, D1); adattato: Android E iOS.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'fcm_push_token_source.dart';
import 'messaging_facade.dart';
import 'push_error.dart';
import 'push_token_source.dart';

/// Esito dell'avvio delle push: sorgente del token e messaggistica (null = nessun push).
class PushSetup {
  const PushSetup(this.source, this.messaging) : error = null;

  const PushSetup.disabled({this.error})
      : source = const NoPushTokenSource(),
        messaging = null;

  final PushTokenSource source;
  final MessagingFacade? messaging;

  /// Codice breve dell'errore di avvio di Firebase (schermata «Stato notifiche»).
  final String? error;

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
    return PushSetup.disabled(error: pushErrorCode(e));
  }
}

/// Avvio delle push, ritentabile: se Firebase non parte all'avvio (telefono lento, timeout)
/// senza un nuovo tentativo le notifiche resterebbero spente fino alla chiusura dell'app.
class PushSetupController extends Notifier<PushSetup> {
  PushSetupController({this.initial = const PushSetup.disabled(), this.init});

  final PushSetup initial;
  final Future<PushSetup> Function()? init;
  Future<void>? _running;

  @override
  PushSetup build() => initial;

  /// Riprova solo se Firebase non è avviato; una alla volta. Non lancia mai.
  Future<void> retry() {
    final init = this.init;
    if (state.enabled || init == null) return Future.value();
    return _running ??= init().then((next) {
      if (ref.mounted) state = next;
    }).whenComplete(() => _running = null);
  }
}

/// Sovrascritto in `main.dart`, che ne ricava anche sorgente del token e messaggistica.
final pushSetupProvider = NotifierProvider<PushSetupController, PushSetup>(PushSetupController.new);
