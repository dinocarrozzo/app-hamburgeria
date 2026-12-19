// Finti per la posizione (piano Fase 3, D5): NESSUNA posizione reale, nessun GPS, nessuna rete.
import 'dart:async';

import 'package:rider/tracking/location_backend.dart';
import 'package:rider/tracking/position_source.dart';

/// Coordinate di prova inventate (vicino a Lequile, non un indirizzo vero).
const fakeLat = 40.30123;
const fakeLng = 18.13987;

Fix fixAt(DateTime at, {double lat = fakeLat, double lng = fakeLng, double? accuracy = 8}) =>
    Fix(lat: lat, lng: lng, at: at, accuracyM: accuracy, heading: 90, speedMps: 5);

/// Sposta di circa [meters] verso nord.
Fix movedFix(DateTime at, double meters) => fixAt(at, lat: fakeLat + meters / 111195);

class FakePositionSource implements PositionSource {
  FakePositionSource({this.access = LocationAccess.granted, LocationAccess? afterRequest, this.precise = true})
    : afterRequest = afterRequest ?? access;

  LocationAccess access;
  LocationAccess afterRequest;
  bool precise;
  int checks = 0;
  int requests = 0;
  int listens = 0;
  int cancels = 0;
  int appSettings = 0;
  int locationSettings = 0;
  ForegroundNotice? lastNotice;
  StreamController<Fix>? _controller;

  /// Se impostato, `check()` aspetta questo prima di rispondere.
  Completer<void>? checkGate;

  /// Il flusso (servizio in primo piano) è aperto adesso.
  bool get active => _controller != null;

  @override
  Future<LocationAccess> check() async {
    checks++;
    await checkGate?.future;
    return access;
  }

  @override
  Future<LocationAccess> request() async {
    requests++;
    access = afterRequest;
    return access;
  }

  @override
  Future<bool> isPrecise() async => precise;

  @override
  Stream<Fix> positions({required ForegroundNotice notice}) {
    lastNotice = notice;
    late final StreamController<Fix> c;
    c = StreamController<Fix>(
      onListen: () {
        listens++;
        _controller = c;
      },
      onCancel: () {
        cancels++;
        if (identical(_controller, c)) _controller = null;
      },
    );
    return c.stream;
  }

  void emit(Fix fix) => _controller?.add(fix);

  void fail(Object error) => _controller?.addError(error);

  /// Il sistema chiude il flusso.
  Future<void> end() async {
    final c = _controller;
    _controller = null;
    await c?.close();
  }

  @override
  Future<void> openAppSettings() async => appSettings++;

  @override
  Future<void> openLocationSettings() async => locationSettings++;
}

class FakeLocationBackend implements LocationBackend {
  final pushes = <(String, Fix)>[];

  /// Errore per ogni chiamata (null = riuscita).
  Object? error;

  /// Se impostato, ogni invio aspetta questo cancello.
  Completer<void>? gate;

  List<String> get orderIds => [for (final p in pushes) p.$1];

  @override
  Future<void> push(String orderId, Fix fix) async {
    pushes.add((orderId, fix));
    await gate?.future;
    if (error != null) throw error!;
  }
}
