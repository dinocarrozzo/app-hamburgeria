import 'dart:async';

import 'package:customer/tracking/tracking_models.dart';
import 'package:customer/tracking/tracking_repository.dart';
import 'package:customer/core/link_opener.dart';

import 'orders_fakes.dart';

/// `rider` di `my_order_tracking` dalla 0026 (decisions §36): solo l'ora dell'ultimo aggiornamento.
Map<String, dynamic> riderRow({String recordedAt = '2026-12-16T19:59:30+00:00'}) => {'recorded_at': recordedAt};

/// `rider` come lo mandava la 0019 (coordinate e direzione): solo per provare che, se un server
/// vecchio le mandasse ancora, il modello le ignora.
Map<String, dynamic> legacyRiderRow({String recordedAt = '2026-12-16T19:59:30+00:00'}) =>
    {'lat': 40.31, 'lng': 18.12, 'accuracy_m': 12, 'heading': 90, 'recorded_at': recordedAt};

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

class FakeLinkOpener implements LinkOpener {
  final List<Uri> opened = [];

  @override
  Future<bool> open(Uri uri) async {
    opened.add(uri);
    return true;
  }
}
