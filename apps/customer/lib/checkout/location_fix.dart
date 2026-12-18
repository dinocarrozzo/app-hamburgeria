import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

/// Posizione facoltativa di consegna (piano D16): «Sono all'indirizzo di consegna: usa la
/// mia posizione». Permesso solo «mentre usi l'app»; una posizione meno precisa di 100 m si
/// scarta. Nessuna geocodifica: l'indirizzo scritto resta obbligatorio.
sealed class LocationFixResult {
  const LocationFixResult();
}

class LocationFound extends LocationFixResult {
  const LocationFound(this.lat, this.lng, this.accuracyMeters);

  final double lat;
  final double lng;
  final double accuracyMeters;
}

enum LocationFixProblem { serviceOff, denied, deniedForever, inaccurate, failed }

class LocationNotFound extends LocationFixResult {
  const LocationNotFound(this.problem);

  final LocationFixProblem problem;
}

/// Precisione massima accettata (metri).
const maxFixAccuracyMeters = 100.0;

String locationFixMessage(LocationFixProblem p) => switch (p) {
      LocationFixProblem.serviceOff => 'La posizione del telefono è spenta: attivala e riprova',
      LocationFixProblem.denied => 'Non hai dato il permesso di usare la posizione',
      LocationFixProblem.deniedForever =>
        'Il permesso della posizione è negato: puoi attivarlo dalle impostazioni del telefono',
      LocationFixProblem.inaccurate =>
        'La posizione non è abbastanza precisa: riprova all\'aperto o lascia solo l\'indirizzo',
      LocationFixProblem.failed => 'Non riusciamo a leggere la posizione: lascia solo l\'indirizzo',
    };

abstract class LocationFix {
  Future<LocationFixResult> current();
}

class GeolocatorLocationFix implements LocationFix {
  @override
  Future<LocationFixResult> current() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return const LocationNotFound(LocationFixProblem.serviceOff);
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) return const LocationNotFound(LocationFixProblem.denied);
      if (permission == LocationPermission.deniedForever || permission == LocationPermission.unableToDetermine) {
        return const LocationNotFound(LocationFixProblem.deniedForever);
      }
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)),
      );
      return acceptFix(p.latitude, p.longitude, p.accuracy);
    } catch (_) {
      return const LocationNotFound(LocationFixProblem.failed);
    }
  }
}

/// Coordinate accettate solo se valide e con precisione entro [maxFixAccuracyMeters].
LocationFixResult acceptFix(double lat, double lng, double accuracy) {
  if (lat.isNaN || lng.isNaN || lat.abs() > 90 || lng.abs() > 180) {
    return const LocationNotFound(LocationFixProblem.failed);
  }
  if (accuracy.isNaN || accuracy <= 0 || accuracy > maxFixAccuracyMeters) {
    return const LocationNotFound(LocationFixProblem.inaccurate);
  }
  return LocationFound(lat, lng, accuracy);
}

/// Sovrascritto in `main.dart` (e nei test).
final locationFixProvider = Provider<LocationFix>((ref) => GeolocatorLocationFix());
