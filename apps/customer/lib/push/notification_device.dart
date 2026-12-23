import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Canali Android usati da send-push per i clienti (push_templates.ts, CustomerApplication.kt).
const customerChannels = {'orders': 'Ordini', 'promotions': 'Promozioni', 'info': 'Avvisi del locale'};

/// Stato delle notifiche visto da Android.
class DeviceNotificationStatus {
  const DeviceNotificationStatus({required this.sdk, required this.channels});

  final int sdk;

  /// id del canale -> acceso. Un canale che manca non è in elenco.
  final Map<String, bool> channels;

  static DeviceNotificationStatus? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final sdk = raw['sdk'];
    final channels = raw['channels'];
    if (sdk is! int || channels is! Map) return null;
    return DeviceNotificationStatus(sdk: sdk, channels: {
      for (final e in channels.entries)
        if (e.key is String && e.value is bool) e.key as String: e.value as bool,
    });
  }
}

/// Lettura dello stato dal sistema (`MainActivity.kt`). null = non disponibile (iOS, web, test).
abstract class NotificationDevice {
  Future<DeviceNotificationStatus?> status();
}

class PlatformNotificationDevice implements NotificationDevice {
  const PlatformNotificationDevice();

  static const channel = MethodChannel('it.hamburgeria.app/notifications');

  @override
  Future<DeviceNotificationStatus?> status() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      return DeviceNotificationStatus.tryParse(await channel.invokeMethod<Object?>('status'));
    } catch (e) {
      debugPrint('Notifiche: stato dei canali non leggibile (${e.runtimeType})');
      return null;
    }
  }
}

final notificationDeviceProvider = Provider<NotificationDevice>((ref) => const PlatformNotificationDevice());
