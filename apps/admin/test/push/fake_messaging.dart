import 'dart:async';

import 'package:admin/push/messaging_facade.dart';
import 'package:admin/push/push_token_source.dart';

/// MessagingFacade finto: nessun Firebase, nessuna rete.
class FakeMessaging implements MessagingFacade {
  String? token = 'fcm-token-1';
  Object? tokenError;
  PushPermission permission = PushPermission.granted;
  PushPermission? currentPermission;
  int permissionRequests = 0;
  Map<String, dynamic>? initialMessage;
  Object? initialError;
  final refresh = StreamController<String>.broadcast();
  final opened = StreamController<Map<String, dynamic>>.broadcast();
  final foreground = StreamController<Map<String, dynamic>>.broadcast();

  @override
  Future<PushPermission> requestPermission() async {
    permissionRequests++;
    return permission;
  }

  @override
  Future<PushPermission> permissionStatus() async => currentPermission ?? permission;

  @override
  Future<String?> getToken() async {
    if (tokenError != null) throw tokenError!;
    return token;
  }

  @override
  Stream<String> get onTokenRefresh => refresh.stream;

  @override
  Stream<Map<String, dynamic>> get onMessageOpenedApp => opened.stream;

  @override
  Future<Map<String, dynamic>?> getInitialMessage() async {
    if (initialError != null) throw initialError!;
    return initialMessage;
  }

  @override
  Stream<Map<String, dynamic>> get onMessage => foreground.stream;
}
