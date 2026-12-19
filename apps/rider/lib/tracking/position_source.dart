import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Una posizione letta dal telefono. Vive **solo in memoria**: non si scrive mai su disco, nei
/// log o nei messaggi d'errore (piano Fase 3, D3 punto 5). [toString] non mostra le coordinate.
class Fix {
  const Fix({
    required this.lat,
    required this.lng,
    required this.at,
    this.accuracyM,
    this.heading,
    this.speedMps,
  });

  final double lat;
  final double lng;

  /// Quando il telefono l'ha misurata.
  final DateTime at;
  final double? accuracyM;
  final double? heading;
  final double? speedMps;

  @override
  String toString() => 'Fix(…)';
}

/// Permesso di posizione, in parole dell'app.
enum LocationAccess {
  /// «Mentre usi l'app» (o «sempre», che l'app non chiede mai).
  granted,

  /// Rifiutato: si può chiedere di nuovo.
  denied,

  /// Rifiutato per sempre: solo dalle impostazioni del telefono.
  deniedForever,

  /// La posizione del telefono è spenta.
  serviceOff,
}

/// Errore del flusso delle posizioni, già tradotto (nessun dettaglio tecnico, nessuna coordinata).
class PositionStreamError implements Exception {
  const PositionStreamError(this.access);

  /// `deniedForever`/`denied` = permesso revocato; `serviceOff` = posizione del telefono spenta.
  /// null = altro errore del GPS.
  final LocationAccess? access;

  @override
  String toString() => 'PositionStreamError(${access?.name ?? 'other'})';
}

/// La fonte delle posizioni (il GPS del telefono, o un finto nei test). L'app chiede solo il
/// permesso «mentre usi l'app» e non dichiara `ACCESS_BACKGROUND_LOCATION`.
abstract class PositionSource {
  /// Stato del permesso e della posizione del telefono, senza chiedere nulla.
  Future<LocationAccess> check();

  /// Mostra la richiesta di Android («Mentre usi l'app» / «Solo questa volta» / «Non consentire»).
  Future<LocationAccess> request();

  /// false se il rider ha concesso solo la posizione approssimata (Android 12+).
  Future<bool> isPrecise();

  /// Flusso delle posizioni. Con l'implementazione vera apre il **servizio in primo piano** di tipo
  /// `location` con la notifica fissa [foregroundNotice]; cancellare l'ascolto lo chiude.
  /// Errore nel flusso = permesso revocato o posizione spenta; fine del flusso = chiuso dal sistema.
  Stream<Fix> positions({required ForegroundNotice notice});

  Future<void> openAppSettings();
  Future<void> openLocationSettings();
}

/// Testo della notifica fissa del servizio in primo piano.
class ForegroundNotice {
  const ForegroundNotice({required this.title, required this.text, required this.channelName});

  final String title;
  final String text;
  final String channelName;
}

const trackingNotice = ForegroundNotice(
  title: 'Consegna in corso',
  text: 'La tua posizione è condivisa con il locale',
  channelName: 'Posizione durante la consegna',
);

/// Sovrascritto in `main.dart` con la fonte vera (`geolocator`); nei test con un finto.
final positionSourceProvider = Provider<PositionSource>((ref) => const NoPositionSource());

/// Nessuna posizione (ambienti senza GPS): permesso sempre negato, nessun flusso.
class NoPositionSource implements PositionSource {
  const NoPositionSource();

  @override
  Future<LocationAccess> check() async => LocationAccess.denied;

  @override
  Future<LocationAccess> request() async => LocationAccess.denied;

  @override
  Future<bool> isPrecise() async => false;

  @override
  Stream<Fix> positions({required ForegroundNotice notice}) => const Stream.empty();

  @override
  Future<void> openAppSettings() async {}

  @override
  Future<void> openLocationSettings() async {}
}
