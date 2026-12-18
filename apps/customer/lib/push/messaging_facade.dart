// Copiato da apps/admin/lib/push/messaging_facade.dart (piano Fase 2, D1); adattato per l'app clienti.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'push_token_source.dart';

/// Il minimo di Firebase Messaging che serve all'app, dietro un'interfaccia: i test usano un
/// finto, l'app reale `FirebaseMessagingFacade` (firebase_messaging_facade.dart).
/// I messaggi sono ridotti alla loro mappa `data` (tutte stringhe secondo push_templates.ts,
/// ma chi legge non deve fidarsi: l'apertura da notifica arriva nel Blocco E).
abstract class MessagingFacade {
  Future<PushPermission> requestPermission();
  Future<PushPermission> permissionStatus();
  Future<String?> getToken();
  Stream<String> get onTokenRefresh;

  /// Tap su una notifica con l'app in background.
  Stream<Map<String, dynamic>> get onMessageOpenedApp;

  /// Il tap che ha AVVIATO l'app (avvio a freddo), una volta sola; altrimenti null.
  Future<Map<String, dynamic>?> getInitialMessage();

  /// Messaggi arrivati con l'app in primo piano (banner interno, Blocco E).
  Stream<Map<String, dynamic>> get onMessage;
}

/// null = push non disponibili (web, test, Firebase non configurato). Sovrascritto in main.dart.
final messagingFacadeProvider = Provider<MessagingFacade?>((ref) => null);
