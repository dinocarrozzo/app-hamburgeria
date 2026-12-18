import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Il canale Android delle notifiche «nuovo ordine» e il suo suono devono coincidere in tre
// posti: StaffApplication.kt (crea il canale), AndroidManifest.xml (canale predefinito di FCM) e
// supabase/functions/_shared/push_templates.ts (cosa chiede il server). Se divergono il tablet
// suona sul canale sbagliato (o piano). Vedi decisions §27.
void main() {
  const channel = 'new_orders_v2';
  const sound = 'new_order_alarm';
  final kt = File('android/app/src/main/kotlin/it/hamburgeria/staff/StaffApplication.kt').readAsStringSync();
  final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
  final templates = File('../../supabase/functions/_shared/push_templates.ts').readAsStringSync();

  test('canale e suono coincidono in Kotlin, manifest e push_templates.ts', () {
    expect(kt, contains('const val CHANNEL_ID = "$channel"'));
    expect(kt, contains('raw/$sound"'));
    expect(manifest, contains('android:value="$channel"'));
    expect(templates, contains("channel: '$channel', sound: '$sound'"));
  });

  test('il canale è un allarme: USAGE_ALARM, importanza massima, visibilità pubblica', () {
    expect(kt, contains('AudioAttributes.USAGE_ALARM'));
    expect(kt, isNot(contains('USAGE_NOTIFICATION)')));
    expect(kt, contains('IMPORTANCE_MAX'));
    expect(kt, contains('VISIBILITY_PUBLIC'));
  });

  test('il suono esiste e keep.xml lo protegge', () {
    expect(File('android/app/src/main/res/raw/$sound.wav').existsSync(), isTrue);
    expect(File('android/app/src/main/res/raw/keep.xml').readAsStringSync(), contains('@raw/$sound'));
  });
}
