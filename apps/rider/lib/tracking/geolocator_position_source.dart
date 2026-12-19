import 'package:geolocator/geolocator.dart';

import 'position_source.dart';

/// Intervallo chiesto al GPS. `distanceFilter` 0: anche da fermi arriva una posizione nuova ogni
/// ~5 s, così il «battito» dei 30 s (decisions §34) invia sempre una posizione fresca e mai una
/// vecchia ripetuta.
const gpsInterval = Duration(seconds: 5);

/// Posizione vera con `geolocator` (piano D1/D6). Il servizio in primo piano di tipo `location`
/// (`GeolocatorLocationService`, dichiarato dal plugin con `foregroundServiceType="location"`) parte
/// quando si ascolta [positions] con `foregroundNotificationConfig` e si ferma alla cancellazione.
class GeolocatorPositionSource implements PositionSource {
  const GeolocatorPositionSource();

  static LocationAccess _map(LocationPermission p) => switch (p) {
    LocationPermission.always || LocationPermission.whileInUse => LocationAccess.granted,
    LocationPermission.deniedForever => LocationAccess.deniedForever,
    _ => LocationAccess.denied,
  };

  @override
  Future<LocationAccess> check() async {
    if (!await Geolocator.isLocationServiceEnabled()) return LocationAccess.serviceOff;
    return _map(await Geolocator.checkPermission());
  }

  @override
  Future<LocationAccess> request() async {
    if (!await Geolocator.isLocationServiceEnabled()) return LocationAccess.serviceOff;
    // Senza ACCESS_BACKGROUND_LOCATION nel manifesto il plugin chiede solo «mentre usi l'app».
    return _map(await Geolocator.requestPermission());
  }

  @override
  Future<bool> isPrecise() async => await Geolocator.getLocationAccuracy() == LocationAccuracyStatus.precise;

  @override
  Stream<Fix> positions({required ForegroundNotice notice}) {
    final settings = AndroidSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 0,
      intervalDuration: gpsInterval,
      foregroundNotificationConfig: ForegroundNotificationConfig(
        notificationTitle: notice.title,
        notificationText: notice.text,
        notificationChannelName: notice.channelName,
        notificationIcon: const AndroidResource(name: 'ic_stat_notification', defType: 'drawable'),
        // Senza wake lock, a schermo spento Android consegna le posizioni a raffica (§16.1 M5).
        enableWakeLock: true,
        setOngoing: true,
      ),
    );
    return Geolocator.getPositionStream(locationSettings: settings).handleError(
      (Object e) => throw PositionStreamError(switch (e) {
        PermissionDeniedException() => LocationAccess.denied,
        LocationServiceDisabledException() => LocationAccess.serviceOff,
        _ => null,
      }),
    ).map(
      (p) => Fix(
        lat: p.latitude,
        lng: p.longitude,
        at: p.timestamp.toUtc(),
        accuracyM: p.accuracy,
        heading: p.heading,
        speedMps: p.speed,
      ),
    );
  }

  @override
  Future<void> openAppSettings() async => Geolocator.openAppSettings();

  @override
  Future<void> openLocationSettings() async => Geolocator.openLocationSettings();
}
