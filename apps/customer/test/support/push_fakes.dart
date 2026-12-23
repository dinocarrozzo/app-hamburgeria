import 'dart:async';
import 'dart:typed_data';

import 'package:customer/profile/export_data.dart';

import 'package:customer/push/messaging_facade.dart';
import 'package:customer/push/notification_device.dart';
import 'package:customer/push/notification_permission.dart';
import 'package:customer/push/push_token_source.dart';

/// Firebase Messaging finto: i test spingono tocchi e messaggi in primo piano.
class FakeMessaging implements MessagingFacade {
  FakeMessaging({this.initial});

  Map<String, dynamic>? initial;
  final opened = StreamController<Map<String, dynamic>>.broadcast();
  final foreground = StreamController<PushMessage>.broadcast();
  int initialReads = 0;

  @override
  Future<Map<String, dynamic>?> getInitialMessage() async {
    initialReads++;
    final value = initial;
    initial = null;
    return value;
  }

  @override
  Stream<Map<String, dynamic>> get onMessageOpenedApp => opened.stream;

  @override
  Stream<PushMessage> get onMessage => foreground.stream;

  @override
  Future<String?> getToken() async => 'tok-1';

  @override
  Stream<String> get onTokenRefresh => const Stream.empty();

  @override
  Future<PushPermission> permissionStatus() async => PushPermission.granted;

  @override
  Future<PushPermission> requestPermission() async => PushPermission.granted;
}

class FakeNotificationDevice implements NotificationDevice {
  DeviceNotificationStatus? value =
      const DeviceNotificationStatus(sdk: 34, channels: {'orders': true, 'promotions': true, 'info': true});

  @override
  Future<DeviceNotificationStatus?> status() async => value;
}

class FakeAppSettingsOpener implements AppSettingsOpener {
  int opened = 0;

  @override
  Future<bool> open() async {
    opened++;
    return true;
  }
}

class FakeDataSharer implements DataSharer {
  final List<({String fileName, Uint8List bytes, String mimeType})> files = [];

  @override
  Future<bool> share({required String fileName, required Uint8List bytes, required String mimeType}) async {
    files.add((fileName: fileName, bytes: bytes, mimeType: mimeType));
    return true;
  }
}
