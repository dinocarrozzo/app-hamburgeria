import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Richieste "apri ordine" (tap su una notifica). Le pagine si registrano dopo (Task 10).
class NotificationRouter {
  final _controller = StreamController<String>.broadcast();

  Stream<String> get openOrderRequests => _controller.stream;

  void openOrder(String orderId) {
    if (!_controller.isClosed) _controller.add(orderId);
  }

  void dispose() => _controller.close();
}

final notificationRouterProvider = Provider<NotificationRouter>((ref) {
  final router = NotificationRouter();
  ref.onDispose(router.dispose);
  return router;
});
