import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Origine del token push del dispositivo. L'implementazione FCM arriva nel Task 14.
abstract class PushTokenSource {
  String get platform;
  Future<String?> currentToken();
  Stream<String> onTokenRefresh();
}

/// Nessun push (web e test).
class NoPushTokenSource implements PushTokenSource {
  const NoPushTokenSource();

  @override
  String get platform => 'web';

  @override
  Future<String?> currentToken() async => null;

  @override
  Stream<String> onTokenRefresh() => const Stream<String>.empty();
}

final pushTokenSourceProvider = Provider<PushTokenSource>((ref) => const NoPushTokenSource());
