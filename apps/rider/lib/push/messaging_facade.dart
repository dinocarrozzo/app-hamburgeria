// Copiato da apps/customer/lib/push/messaging_facade.dart (piano Fase 3, D1); adattato per l'app rider.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'push_token_source.dart';

/// Il minimo di Firebase Messaging che serve all'app, dietro un'interfaccia: i test usano un
/// finto, l'app reale `FirebaseMessagingFacade` (firebase_messaging_facade.dart).
/// I messaggi sono ridotti alla loro mappa `data` (tutte stringhe secondo push_templates.ts,
/// ma chi legge non deve fidarsi: `push_open.dart` controlla ogni campo).
abstract class MessagingFacade {
  Future<PushPermission> requestPermission();
  Future<PushPermission> permissionStatus();
  Future<String?> getToken();
  Stream<String> get onTokenRefresh;

  /// Tap su una notifica con l'app in background.
  Stream<Map<String, dynamic>> get onMessageOpenedApp;

  /// Il tap che ha AVVIATO l'app (avvio a freddo), una volta sola; altrimenti null.
  Future<Map<String, dynamic>?> getInitialMessage();

  /// Messaggi arrivati con l'app in primo piano (banner interno, piano D17): con titolo e testo
  /// della notifica, che in primo piano il sistema non mostra.
  Stream<PushMessage> get onMessage;
}

/// Messaggio ricevuto con l'app aperta.
class PushMessage {
  const PushMessage({required this.data, this.title, this.body});

  final Map<String, dynamic> data;
  final String? title;
  final String? body;
}

/// null = push non disponibili (web, test, Firebase non configurato). Sovrascritto in main.dart.
final messagingFacadeProvider = Provider<MessagingFacade?>((ref) => null);
