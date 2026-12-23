// Copiato da apps/admin/lib/push/push_token_source.dart (piano Fase 2, D1); adattato per l'app clienti.
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Stato del permesso di mostrare notifiche (Android 13+: POST_NOTIFICATIONS; iOS).
enum PushPermission {
  granted,
  denied,

  /// Negato e il sistema non mostra più il dialogo: si riattiva solo dalle impostazioni.
  permanentlyDenied,

  /// Non ancora deciso o non leggibile.
  unknown,

  /// Nessun push su questa piattaforma (web, test, Firebase non configurato).
  notApplicable,
}

/// Origine del token push del dispositivo: FCM su Android e iOS ([FcmPushTokenSource]),
/// "nessuna" altrove (web, test, Firebase non configurato).
abstract class PushTokenSource {
  String get platform;
  Future<String?> currentToken();
  Stream<String> onTokenRefresh();

  /// Chiede il permesso di notifica (può mostrare il dialogo di sistema). Da chiamare
  /// dopo una spiegazione all'utente (Blocco E), mai all'avvio a freddo. Non lancia mai.
  Future<PushPermission> requestPermission();

  /// Legge il permesso senza chiedere nulla all'utente. Non lancia mai.
  Future<PushPermission> permissionStatus();
}

/// Nessun push (web, test, Firebase non configurato).
class NoPushTokenSource implements PushTokenSource {
  const NoPushTokenSource();

  @override
  String get platform => 'web';

  @override
  Future<String?> currentToken() async => null;

  @override
  Stream<String> onTokenRefresh() => const Stream<String>.empty();

  @override
  Future<PushPermission> requestPermission() async => PushPermission.notApplicable;

  @override
  Future<PushPermission> permissionStatus() async => PushPermission.notApplicable;
}

final pushTokenSourceProvider = Provider<PushTokenSource>((ref) => const NoPushTokenSource());
