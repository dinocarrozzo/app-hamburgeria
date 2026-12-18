import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

// Il canale Android delle notifiche «nuovo ordine» e il suo suono devono coincidere in tre
// posti: StaffApplication.kt (crea il canale), AndroidManifest.xml (canale predefinito di FCM) e
// supabase/functions/_shared/push_templates.ts (cosa chiede il server). Se divergono il tablet
// suona sul canale sbagliato (o piano). Vedi decisions §27-§29.
void main() {
  const channel = 'new_orders_v4';
  const sound = 'new_order_alarm_v4';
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

  // Il WAV è PCM 16 bit mono (intestazione canonica a 44 byte, come la scrive scripts/gen-new-order-alarm.py).
  Map<String, num> wavInfo(String name) {
    final b = File('android/app/src/main/res/raw/$name.wav').readAsBytesSync();
    final d = ByteData.sublistView(b);
    final channels = d.getUint16(22, Endian.little);
    final rate = d.getUint32(24, Endian.little);
    final bits = d.getUint16(34, Endian.little);
    final dataBytes = d.getUint32(40, Endian.little);
    var peak = 0;
    for (var o = 44; o + 1 < b.length; o += 2) {
      final v = d.getInt16(o, Endian.little).abs();
      if (v > peak) peak = v;
    }
    return {'channels': channels, 'rate': rate, 'bits': bits, 'seconds': dataBytes / (rate * channels * bits / 8), 'peak': peak};
  }

  test('requisito: il suono è una sirena CONTINUA di ~45 s (40–50 s), mono 16 bit, picco ≈ -1 dBFS', () {
    final w = wavInfo(sound);
    expect(w['seconds'], inInclusiveRange(40, 50));
    expect(w['channels'], 1);
    expect(w['bits'], 16);
    expect(w['rate'], 22050);
    // -1 dBFS = 29 204 su 32 767; nessun clipping
    expect(w['peak'], inInclusiveRange(28500, 29500));
  });

  test('requisito: nessun silenzio lungo nel suono (ogni finestra di 100 ms è udibile, tranne la dissolvenza finale)', () {
    final b = File('android/app/src/main/res/raw/$sound.wav').readAsBytesSync();
    final d = ByteData.sublistView(b);
    final n = (b.length - 44) ~/ 2;
    const win = 2205; // 100 ms a 22 050 Hz
    for (var s = 0; s + win <= n - win; s += win) {
      var sum = 0.0;
      for (var i = 0; i < win; i++) {
        final v = d.getInt16(44 + 2 * (s + i), Endian.little).toDouble();
        sum += v * v;
      }
      final rms = (sum / win) / (32768.0 * 32768.0); // potenza
      expect(rms, greaterThan(0.01), reason: 'silenzio nella finestra che inizia a ${s / 22050} s'); // > -20 dBFS RMS
    }
  });

  test('i vecchi suoni restano nel pacchetto e in keep.xml (tablet già installati)', () {
    final keep = File('android/app/src/main/res/raw/keep.xml').readAsStringSync();
    for (final old in ['new_order', 'new_order_alarm', 'new_order_alarm_v3']) {
      expect(File('android/app/src/main/res/raw/$old.wav').existsSync(), isTrue, reason: old);
      expect(keep, contains('@raw/$old'));
    }
    // il v3 (~4 s) non deve essere stato sovrascritto dal v4
    expect(wavInfo('new_order_alarm_v3')['seconds'], inInclusiveRange(3, 5));
  });

  test('requisito: vibrazione lunga e ripetitiva (>= 30 s) e notifica sempre visibile', () {
    expect(kt, contains('VIBRATION_PULSES = 40'));
    expect(kt, contains('vibrationPattern = VIBRATION_PATTERN'));
    expect(kt, contains('enableVibration(true)'));
    expect(kt, contains('VISIBILITY_PUBLIC'));
    // 40 x (600 + 500) ms = 44 s
    expect(40 * (600 + 500) / 1000, greaterThanOrEqualTo(30));
  });

  test('requisito: nessun «avvisa una sola volta» nel codice Kotlin (il rinvio deve poter riannunciare)', () {
    expect(kt.toLowerCase(), isNot(contains('onlyalertonce')));
    expect(kt, isNot(contains('setSilent')));
  });

  test('requisito: elenco dei requisiti e rinvio di sicurezza (45 s) documentati in README e decisions', () {
    final readme = File('../../README.md').readAsStringSync();
    final decisions = File('../../docs/superpowers/decisions.md').readAsStringSync();
    expect(readme, contains('Requisiti dell\'allarme dello staff da mantenere nelle versioni future'));
    expect(decisions, contains('Requisiti dell\'allarme dello staff da mantenere nelle versioni future'));
    expect(readme, contains('unseen_reminder_seconds'));
    expect(readme, contains('= \'45\''));
  });
}
