import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/errors.dart';
import 'position_source.dart';

/// Tempo massimo per un invio: oltre, l'invio si considera perso (nessun nuovo tentativo con la
/// stessa posizione: la prossima sarà più fresca).
const pushLocationTimeout = Duration(seconds: 10);

/// Invio della posizione per una consegna (`push_location`, migrazione 0013).
abstract class LocationBackend {
  Future<void> push(String orderId, Fix fix);
}

class SupabaseLocationBackend implements LocationBackend {
  SupabaseLocationBackend(this._client);

  final SupabaseClient _client;

  @override
  Future<void> push(String orderId, Fix fix) async {
    await _client.rpc('push_location', params: {
      'p_order_id': orderId,
      'p_lat': fix.lat,
      'p_lng': fix.lng,
      'p_accuracy_m': validAccuracy(fix.accuracyM),
      'p_heading': validHeading(fix.heading),
      'p_speed_mps': validSpeed(fix.speedMps),
    }).timeout(pushLocationTimeout);
  }
}

/// I limiti del server (`push_location`, 0013): fuori intervallo il server risponde
/// `invalid_location` e scarterebbe tutta la posizione; meglio mandare null per il solo campo.
double? validAccuracy(double? v) => v != null && v.isFinite && v >= 0 && v <= 100000 ? v : null;
double? validHeading(double? v) => v != null && v.isFinite && v >= 0 && v <= 360 ? v : null;
double? validSpeed(double? v) => v != null && v.isFinite && v >= 0 && v <= 100 ? v : null;

final locationBackendProvider = Provider<LocationBackend>(
  (ref) => throw UnimplementedError('locationBackendProvider non sovrascritto'),
);

/// Che cosa fare dopo un invio fallito (piano D2).
enum PushFailureKind {
  /// La consegna non è più in corso, il turno è chiuso, la consegna non è (più) del rider, non
  /// esiste o la sessione è scaduta: **si ferma tutto**.
  stop,

  /// Il server ha rifiutato solo questa posizione (`invalid_location`): si scarta e si continua.
  drop,

  /// Rete o errore sconosciuto: si scarta questa posizione e si continua.
  transient,
}

const stopCodes = {'not_in_delivery', 'not_in_shift', 'forbidden', 'order_not_found', 'not_authenticated'};

PushFailureKind classifyPushError(Object error) {
  if (isNetworkError(error)) return PushFailureKind.transient;
  final code = rpcErrorCode(error);
  if (stopCodes.contains(code)) return PushFailureKind.stop;
  if (code == 'invalid_location') return PushFailureKind.drop;
  return PushFailureKind.transient;
}

/// Perché il server ha fermato la condivisione, in parole semplici (mai il codice grezzo).
String stopReasonText(String? code) => switch (code) {
  'not_in_delivery' => 'La consegna non è più in corso: condivisione fermata',
  'not_in_shift' => 'Il turno è chiuso: condivisione fermata',
  'forbidden' => 'Questa consegna non è più tua: condivisione fermata',
  'order_not_found' => 'Questa consegna non esiste più: condivisione fermata',
  'not_authenticated' => 'Sessione scaduta: esci e accedi di nuovo',
  _ => 'Condivisione fermata',
};
