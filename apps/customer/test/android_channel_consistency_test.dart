import 'dart:io';

import 'package:customer/push/notification_device.dart';
import 'package:flutter_test/flutter_test.dart';

/// Gli id dei canali devono coincidere fra Kotlin (li crea), manifest (predefinito di FCM),
/// push_templates.ts (li nomina) e la schermata «Stato notifiche»: con un canale che non esiste
/// Android 8+ può non mostrare la notifica.
void main() {
  const main = 'android/app/src/main';
  final app = File('$main/kotlin/it/hamburgeria/app/CustomerApplication.kt').readAsStringSync();
  final activity = File('$main/kotlin/it/hamburgeria/app/MainActivity.kt').readAsStringSync();
  final manifest = File('$main/AndroidManifest.xml').readAsStringSync();
  final templates = File('../../supabase/functions/_shared/push_templates.ts').readAsStringSync();

  test('canali creati = canali controllati', () {
    final created = RegExp(r'const val [A-Z]+ = "(\w+)"').allMatches(app).map((m) => m.group(1)).toSet();
    expect(created, customerChannels.keys.toSet());
    expect(manifest, contains('android:name=".CustomerApplication"'));
  });

  test('canale predefinito di FCM nel manifest', () {
    expect(manifest,
        matches(RegExp(r'default_notification_channel_id"\s+android:value="info"')));
    expect(manifest, contains('android.permission.POST_NOTIFICATIONS'));
  });

  test('push_templates.ts usa questi canali', () {
    expect(templates, contains("channel: row.kind === 'campaign_info' ? 'info' : 'promotions'"));
    expect(templates, contains("channel: 'orders', ttl: CUSTOMER_TTL"));
    expect(templates, contains("channel: 'orders', ttl: TEST_TTL"));
  });

  test('MethodChannel: stesso nome in Dart e in Kotlin', () {
    expect(activity, contains('"${PlatformNotificationDevice.channel.name}"'));
    expect(activity, contains('super.configureFlutterEngine(flutterEngine)'));
  });
}
