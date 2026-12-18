import 'dart:async';
import 'dart:typed_data';

import 'package:customer/tracking/tracking_models.dart';
import 'package:customer/tracking/tracking_repository.dart';
import 'package:customer/core/link_opener.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import 'orders_fakes.dart';

const validTileUrl = 'https://tiles.example.com/{z}/{x}/{y}.png?key=abc';

Map<String, dynamic> riderRow({double lat = 40.31, double lng = 18.12, String recordedAt = '2026-12-16T19:59:30+00:00'}) =>
    {'lat': lat, 'lng': lng, 'accuracy_m': 12, 'heading': 90, 'recorded_at': recordedAt};

/// Risposta di `my_order_tracking` (0019, campo `reason` di §20.1).
Map<String, dynamic> trackingRow({
  String orderId = order1Id,
  String status = 'in_consegna',
  Object? dest = const {'lat': 40.3, 'lng': 18.13},
  Map<String, dynamic>? rider,
  String? reason,
}) =>
    {
      'order_id': orderId,
      'status': status,
      'type': 'delivery',
      'promised_time': '2026-12-16T20:30:00+00:00',
      'dest': dest,
      'rider': rider,
      'reason': reason,
    };

class FakeTrackingRepository implements TrackingRepository {
  /// Risposta attuale (si può cambiare fra un polling e l'altro).
  Map<String, dynamic> row = trackingRow(reason: 'none');
  Object? error;
  final List<String> calls = [];
  Completer<void>? gate;

  @override
  Future<Tracking> track(String orderId) async {
    calls.add(orderId);
    await gate?.future;
    if (error != null) throw error!;
    return Tracking.fromJson(row);
  }
}

/// PNG 1×1 trasparente: tessere finte, nessuna rete nei test (come l'admin).
final _png = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

class FakeTileProvider extends TileProvider {
  FakeTileProvider({this.broken = false});

  /// Tessere che non si caricano (chiave errata o scaduta).
  final bool broken;
  final List<TileCoordinates> requested = [];

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    requested.add(coordinates);
    return MemoryImage(broken ? Uint8List.fromList([0, 1, 2, 3]) : _png);
  }
}

class FakeLinkOpener implements LinkOpener {
  final List<Uri> opened = [];

  @override
  Future<bool> open(Uri uri) async {
    opened.add(uri);
    return true;
  }
}
