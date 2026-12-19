import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'tracking_models.dart';

/// Posizione del rider SOLO da `my_order_tracking` (piano D5: il cliente non legge più la
/// tabella delle posizioni).
abstract class TrackingRepository {
  Future<Tracking> track(String orderId);
}

class SupabaseTrackingRepository implements TrackingRepository {
  SupabaseTrackingRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<Tracking> track(String orderId) async {
    final json = await _client.rpc('my_order_tracking', params: {'p_order_id': orderId});
    return Tracking.fromJson(Map<String, dynamic>.from(json as Map));
  }
}

/// Sovrascritto in `main.dart` (e nei test).
final trackingRepositoryProvider = Provider<TrackingRepository>(
  (ref) => throw UnimplementedError('trackingRepositoryProvider non sovrascritto'),
);

/// Aggiornamento del riquadro del tracciamento: 15 s (era 5 s quando c'era la mappa; senza mappa
/// basta l'ora dell'ultimo aggiornamento, decisions §35), solo con la schermata visibile e
/// l'ordine in consegna.
final trackingPollIntervalProvider = Provider<Duration>((ref) => const Duration(seconds: 15));
