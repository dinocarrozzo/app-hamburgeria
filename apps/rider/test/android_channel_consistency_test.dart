import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

// Il canale Android dell'allarme «nuova consegna» e il suo suono devono coincidere in quattro
// posti: RiderApplication.kt (crea il canale), AndroidManifest.xml (canale predefinito di FCM),
// supabase/functions/_shared/push_templates.ts (cosa chiede il server) e il file in res/raw.
// Se divergono il telefono suona sul canale sbagliato (o piano). Requisiti: decisions §31.2 e §32.
// Come apps/admin/test/android_channel_consistency_test.dart, per l'app rider.
void main() {
  const alarmChannel = 'new_deliveries_v1';
  const sound = 'new_delivery_alarm_v1';
  const plainChannel = 'deliveries';
  const raw = 'android/app/src/main/res/raw';
  final kt = File('android/app/src/main/kotlin/it/hamburgeria/rider/RiderApplication.kt').readAsStringSync();
  final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
  final templates = File('../../supabase/functions/_shared/push_templates.ts').readAsStringSync();
  final keep = File('$raw/keep.xml').readAsStringSync();

  group('canale e suono coincidono ovunque', () {
    test('Kotlin, manifest e push_templates.ts', () {
      expect(kt, contains('const val ALARM_CHANNEL_ID = "$alarmChannel"'));
      expect(kt, contains('raw/$sound"'));
      expect(kt, contains('const val DELIVERIES_CHANNEL_ID = "$plainChannel"'));
      expect(manifest, contains('android:value="$plainChannel"'), reason: 'canale predefinito di FCM');
      expect(templates, contains("export const RIDER_ALARM_CHANNEL = '$alarmChannel'"));
      expect(templates, contains("export const RIDER_ALARM_SOUND = '$sound'"));
      expect(templates, contains("const RIDER_CHANNEL = '$plainChannel'"));
    });

    test('push_templates.ts: i due tipi d\'allarme usano canale e suono dell\'allarme; annullo e rilascio il canale normale', () {
      expect(
          templates,
          contains(
              "const alarm = { channel: RIDER_ALARM_CHANNEL, sound: RIDER_ALARM_SOUND, tag: riderTag(orderId) };"));
      expect(RegExp(r'\.\.\.alarm').allMatches(templates).length, 2, reason: 'delivery_available e delivery_waiting');
      expect(RegExp(r'channel: RIDER_CHANNEL, ttl: RIDER_TTL, tag: riderTag\(orderId\)').allMatches(templates).length, 2,
          reason: 'delivery_released e delivery_cancelled');
    });

    test('il suono esiste in res/raw e keep.xml lo protegge', () {
      expect(File('$raw/$sound.wav').existsSync(), isTrue);
      expect(keep, contains('@raw/$sound'));
    });

    test('il canale d\'allarme è DIVERSO da quelli dello staff (id e suono)', () {
      final staffKt = File('../admin/android/app/src/main/kotlin/it/hamburgeria/staff/StaffApplication.kt')
          .readAsStringSync();
      expect(staffKt, isNot(contains(alarmChannel)));
      expect(staffKt, isNot(contains(sound)));
      expect(kt, isNot(contains('new_orders')));
      expect(alarmChannel, isNot(startsWith('new_orders')));
    });
  });

  group('il canale è un allarme', () {
    test('USAGE_ALARM, importanza massima, visibilità pubblica, luci', () {
      expect(kt, contains('AudioAttributes.USAGE_ALARM'));
      expect(kt, isNot(contains('USAGE_NOTIFICATION')));
      expect(kt, contains('IMPORTANCE_MAX'));
      expect(kt, contains('Notification.VISIBILITY_PUBLIC'));
      expect(kt, contains('enableLights(true)'));
      expect(kt, contains('setSound(sound, audio)'));
    });

    test('il canale normale degli avvisi è importante ma con il suono di sistema', () {
      final start = kt.indexOf('val deliveries = NotificationChannel');
      final block = kt.substring(start, kt.indexOf('}', start));
      expect(block, contains('IMPORTANCE_HIGH'));
      expect(block, isNot(contains('setSound')));
    });

    test('vibrazione lunga e ripetitiva (>= 30 s)', () {
      expect(kt, contains('VIBRATION_PULSES = 40'));
      expect(kt, contains('vibrationPattern = VIBRATION_PATTERN'));
      expect(kt, contains('enableVibration(true)'));
      expect(kt, contains('600L'));
      expect(kt, contains('500L'));
      expect(40 * (600 + 500) / 1000, greaterThanOrEqualTo(30));
    });

    test('nessun «avvisa una sola volta» né notifica silenziosa', () {
      expect(kt.toLowerCase(), isNot(contains('onlyalertonce')));
      expect(kt, isNot(contains('setSilent')));
      expect(templates.toLowerCase(), isNot(contains('onlyalertonce')));
      expect(templates, isNot(contains('silent')));
    });

    test('i canali si creano all\'avvio del processo (anche se FCM sveglia l\'app)', () {
      expect(kt, contains('class RiderApplication : Application()'));
      expect(kt, contains('override fun onCreate()'));
      expect(manifest, contains('android:name=".RiderApplication"'));
    });
  });

  // Il WAV è PCM 16 bit mono (intestazione canonica a 44 byte, come la scrive scripts/gen-delivery-alarm.py).
  Map<String, num> wavInfo(String path) {
    final b = File(path).readAsBytesSync();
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

  List<double> samples(String path) {
    final b = File(path).readAsBytesSync();
    final d = ByteData.sublistView(b);
    return [for (var o = 44; o + 1 < b.length; o += 2) d.getInt16(o, Endian.little).toDouble()];
  }

  /// Potenza relativa (0..1 circa) della frequenza [hz] nei campioni (Goertzel, finestra intera).
  double tonePower(List<double> x, int rate, double hz) {
    final w = 2 * math.pi * hz / rate;
    final coeff = 2 * math.cos(w);
    var s1 = 0.0;
    var s2 = 0.0;
    for (final v in x) {
      final s = v + coeff * s1 - s2;
      s2 = s1;
      s1 = s;
    }
    final power = s1 * s1 + s2 * s2 - coeff * s1 * s2;
    return power / (x.length * x.length / 4) / (32768.0 * 32768.0);
  }

  group('suono: sirena continua di ~45 s (requisito 1)', () {
    test('durata 40–50 s, mono, 16 bit, 22,05 kHz, picco ≈ -1 dBFS senza clipping', () {
      final w = wavInfo('$raw/$sound.wav');
      expect(w['seconds'], inInclusiveRange(40, 50), reason: 'minimo 40 s come da decisions §31.2');
      expect(w['channels'], 1);
      expect(w['bits'], 16);
      expect(w['rate'], 22050);
      expect(w['peak'], inInclusiveRange(28500, 29500)); // -1 dBFS = 29 204 su 32 767
    });

    test('nessun silenzio lungo: ogni finestra di 100 ms è udibile (tranne la dissolvenza finale)', () {
      final x = samples('$raw/$sound.wav');
      const win = 2205; // 100 ms a 22 050 Hz
      for (var s = 0; s + win <= x.length - win; s += win) {
        var sum = 0.0;
        for (var i = 0; i < win; i++) {
          sum += x[s + i] * x[s + i];
        }
        final power = (sum / win) / (32768.0 * 32768.0);
        expect(power, greaterThan(0.01), reason: 'silenzio nella finestra che inizia a ${s / 22050} s'); // > -20 dBFS RMS
      }
    });

    test('toni DIVERSI da quelli dello staff: 1,8 / 2,4 / 3 kHz contro 2,4 / 3 kHz', () {
      final rider = samples('$raw/$sound.wav').sublist(0, 22050 * 6);
      final staff = samples('../admin/android/app/src/main/res/raw/new_order_alarm_v4.wav').sublist(0, 22050 * 6);
      // I toni della sirena rider sono tre, alla stessa potenza circa; quella dello staff non ha 1,8 kHz.
      final r18 = tonePower(rider, 22050, 1800);
      final r24 = tonePower(rider, 22050, 2400);
      final r30 = tonePower(rider, 22050, 3000);
      final s18 = tonePower(staff, 22050, 1800);
      expect(r18, greaterThan(0.01));
      expect(r24, greaterThan(0.01));
      expect(r30, greaterThan(0.01));
      expect(s18, lessThan(r18 / 20), reason: 'a 1,8 kHz la sirena dello staff è praticamente muta');
      expect(File('$raw/$sound.wav').readAsBytesSync(),
          isNot(File('../admin/android/app/src/main/res/raw/new_order_alarm_v4.wav').readAsBytesSync()));
    });

    test("il suono per l'app aperta è breve, periodico e stessa frequenza di campionamento", () {
      final w = wavInfo('assets/delivery_alert_inapp.wav');
      expect(w['seconds'], inInclusiveRange(1, 2));
      expect(w['channels'], 1);
      expect(w['bits'], 16);
      expect(w['rate'], 22050);
      expect(w['peak'], inInclusiveRange(28500, 29500));
    });
  });

  group('script deterministico (nessun materiale con copyright)', () {
    Future<bool> hasPython() async {
      try {
        return (await Process.run('python3', ['--version'])).exitCode == 0;
      } catch (_) {
        return false;
      }
    }

    Future<void> regenerates(List<String> args, String committed) async {
      final dir = Directory.systemTemp.createTempSync('gen_alarm_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final out = '${dir.path}/out.wav';
      final r = await Process.run('python3', ['-I', '../../scripts/gen-delivery-alarm.py', ...args, out]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(File(out).readAsBytesSync(), File(committed).readAsBytesSync(),
          reason: 'il file committato deve essere quello prodotto dallo script');
    }

    test('lo script rigenera byte per byte il suono del canale', () async {
      if (!await hasPython()) {
        markTestSkipped('python3 non disponibile');
        return;
      }
      await regenerates([], '$raw/$sound.wav');
    });

    test("lo script rigenera byte per byte il suono dell'app aperta", () async {
      if (!await hasPython()) {
        markTestSkipped('python3 non disponibile');
        return;
      }
      await regenerates(['--inapp'], 'assets/delivery_alert_inapp.wav');
    });

    test('solo libreria standard', () {
      final src = File('../../scripts/gen-delivery-alarm.py').readAsStringSync();
      final imports = RegExp(r'^import (\w+)', multiLine: true).allMatches(src).map((m) => m.group(1)).toSet();
      expect(imports, everyElement(isIn({'math', 'os', 'struct', 'sys', 'wave'})));
      expect(src, isNot(contains('http')));
    });
  });

  group('vecchi suoni protetti (un canale non si cambia: nuovo suono = canale v2)', () {
    test('keep.xml elenca esattamente i suoni presenti in res/raw', () {
      final wavs = Directory(raw).listSync().whereType<File>().map((f) => f.uri.pathSegments.last)
          .where((n) => n.endsWith('.wav')).map((n) => n.replaceAll('.wav', '')).toSet();
      final kept = RegExp(r'@raw/(\w+)').allMatches(keep).map((m) => m.group(1)).toSet();
      expect(kept, wavs);
      expect(wavs, contains(sound));
    });
  });

  group('manifest sorgente', () {
    final permissions = RegExp(r'<uses-permission[^>]*android:name="([^"]+)"').allMatches(manifest).map((m) => m.group(1)!).toSet();

    test('elenco ESATTO dei permessi (Blocchi B e D)', () {
      expect(permissions, {
        'android.permission.INTERNET',
        'android.permission.POST_NOTIFICATIONS',
        // Blocco D: posizione «mentre usi l'app» e servizio in primo piano di tipo location.
        'android.permission.ACCESS_FINE_LOCATION',
        'android.permission.ACCESS_COARSE_LOCATION',
        'android.permission.FOREGROUND_SERVICE',
        'android.permission.FOREGROUND_SERVICE_LOCATION',
      });
    });

    test('il servizio di posizione è quello del plugin geolocator, di tipo location, senza permessi propri', () {
      final config = File('.dart_tool/package_config.json').readAsStringSync();
      final m = RegExp(r'"name":\s*"geolocator_android",\s*"rootUri":\s*"([^"]+)"').firstMatch(config);
      expect(m, isNotNull, reason: 'geolocator_android non trovato (flutter pub get?)');
      var root = m!.group(1)!;
      if (root.startsWith('file://')) root = Uri.parse(root).toFilePath();
      if (!root.startsWith('/')) root = '.dart_tool/$root';
      final plugin = File('$root/android/src/main/AndroidManifest.xml').readAsStringSync();
      expect(plugin, contains('android:name=".GeolocatorLocationService"'));
      expect(plugin, contains('android:foregroundServiceType="location"'));
      expect(plugin, contains('android:exported="false"'));
      expect(plugin, isNot(contains('uses-permission')), reason: 'i permessi li dichiara solo l\'app');
      // La notifica fissa: il plugin crea il suo canale con IMPORTANCE_NONE (nascosta); l'app lo
      // crea prima, con lo stesso id, visibile e silenzioso.
      final service = File('$root/android/src/main/java/com/baseflow/geolocator/GeolocatorLocationService.java')
          .readAsStringSync();
      expect(service, contains('CHANNEL_ID = "geolocator_channel_01"'));
      expect(kt, contains('LOCATION_CHANNEL_ID = "geolocator_channel_01"'));
      expect(kt, contains('NotificationChannel(LOCATION_CHANNEL_ID, "Posizione durante la consegna", NotificationManager.IMPORTANCE_LOW)'));
      expect(kt, contains('listOf(alarm, deliveries, location)'));
    });

    test('permessi vietati in ogni caso', () {
      for (final bad in [
        'ACCESS_BACKGROUND_LOCATION',
        'USE_FULL_SCREEN_INTENT',
        'REQUEST_IGNORE_BATTERY_OPTIMIZATIONS',
        'CALL_PHONE',
        'SCHEDULE_EXACT_ALARM',
        'READ_EXTERNAL_STORAGE',
        'WRITE_EXTERNAL_STORAGE',
        'MANAGE_EXTERNAL_STORAGE',
      ]) {
        expect(manifest, isNot(contains(bad)), reason: bad);
      }
    });

    test('nessun intent-filter oltre al lancio dall\'icona', () {
      expect(RegExp('<intent-filter').allMatches(manifest).length, 1);
      expect(manifest, contains('android.intent.action.MAIN'));
      expect(manifest, contains('android.intent.category.LAUNCHER'));
      expect(manifest, isNot(contains('android.intent.action.VIEW"/>\n                <category')));
      expect(manifest, isNot(contains('android:scheme="hamburgeria"')));
      expect(manifest, contains('flutter_deeplinking_enabled" android:value="false"'));
    });

    test('nessun servizio, ricevitore o provider dichiarato dall\'app (il servizio è del plugin)', () {
      expect(manifest, isNot(contains('<service')));
      expect(manifest, isNot(contains('<receiver')));
      expect(manifest, isNot(contains('<provider')));
    });

    test('niente copie di sicurezza, solo HTTPS, nome e icona delle notifiche', () {
      expect(manifest, contains('android:allowBackup="false"'));
      expect(manifest, contains('android:fullBackupContent="false"'));
      expect(manifest, contains('android:dataExtractionRules="@xml/data_extraction_rules"'));
      expect(manifest, contains('android:usesCleartextTraffic="false"'));
      expect(manifest, isNot(contains('android:debuggable')));
      expect(manifest, contains('android:label="Mister D Rider"'));
      expect(manifest, contains('com.google.firebase.messaging.default_notification_icon'));
      expect(File('android/app/src/main/res/drawable/ic_stat_notification.xml').existsSync(), isTrue);
      expect(File('android/app/src/main/res/xml/data_extraction_rules.xml').existsSync(), isTrue);
    });
  });

  group('build Android', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();

    test('identificatore e namespace it.hamburgeria.rider', () {
      expect(gradle, contains('namespace = "it.hamburgeria.rider"'));
      expect(gradle, contains('applicationId = "it.hamburgeria.rider"'));
      expect(kt, startsWith('package it.hamburgeria.rider'));
      expect(File('android/app/src/main/kotlin/it/hamburgeria/rider/MainActivity.kt').readAsStringSync(),
          contains('package it.hamburgeria.rider'));
      expect(gradle, contains('minSdk = maxOf(flutter.minSdkVersion, 24)'));
    });

    test('build di rilascio bloccata senza key.properties (salvo prova locale esplicita)', () {
      expect(gradle, contains('releaseRequested && !hasReleaseKey && !allowDebugSigning'));
      expect(gradle, contains('throw GradleException'));
      expect(gradle, contains('--android-project-arg=allowDebugSigning=true'));
      expect(gradle, contains('signingConfigs.getByName("release")'));
    });

    test('Google Services solo se esiste google-services.json, che NON è nel repository', () {
      expect(gradle, contains('file("google-services.json")'));
      expect(gradle, contains('if (googleServicesJson.exists())'));
      expect(File('android/settings.gradle.kts').readAsStringSync(),
          contains('id("com.google.gms.google-services") version "4.6.0" apply false'),
          reason: 'senza la dichiarazione la build con google-services.json fallisce');
      final ignore = File('../../.gitignore').readAsStringSync();
      expect(ignore, contains('apps/*/android/app/google-services.json'));
      expect(ignore, contains('key.properties'));
      final example = File('android/app/google-services.json.example').readAsStringSync();
      expect(example, contains('"package_name": "it.hamburgeria.rider"'));
      expect(example, contains('FAKE'));
      expect(File('android/.gitignore').readAsStringSync(), contains('key.properties'));
    });
  });

  group('nessuna mappa, nessun permesso o pacchetto non voluto (decisions §30)', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();

    test('pacchetti vietati assenti', () {
      for (final bad in ['flutter_map', 'latlong2', 'permission_handler', 'flutter_local_notifications', 'google_maps']) {
        expect(pubspec, isNot(contains(bad)), reason: bad);
      }
    });

    test('nessuna variabile MAP_* nel codice', () {
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        expect(f.readAsStringSync(), isNot(contains('MAP_TILE')), reason: f.path);
      }
    });
  });

  group('requisiti documentati (README e decisions)', () {
    test("l'elenco dei requisiti dell'allarme rider è in README e decisions", () {
      final readme = File('../../README.md').readAsStringSync();
      final decisions = File('../../docs/superpowers/decisions.md').readAsStringSync();
      const title = "Requisiti dell'allarme del rider da mantenere nelle versioni future";
      expect(readme, contains(title));
      expect(decisions, contains(title));
      expect(readme, contains('unclaimed_reminder_seconds'));
      expect(readme, contains('new_deliveries_v1'));
      expect(decisions, contains('new_delivery_alarm_v1'));
    });
  });
}
