import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'shift_models.dart';

/// Turni del rider (migrazione 0010). Errori delle RPC: `shift_already_open`, `forbidden`,
/// `not_authenticated` (start); `delivery_in_progress`, `no_open_shift`, `not_authenticated` (end).
abstract class ShiftRepository {
  /// Il turno aperto (`rider_id = me`, `ended_at is null`) o null.
  Future<Shift?> current();

  /// `start_shift()`: apre il turno nella sede del profilo.
  Future<void> start();

  /// `end_shift()`.
  Future<void> end();

  /// Nome della sede (tabella `locations`, lettura pubblica) o null se non si legge.
  Future<String?> locationName(String locationId);
}

/// Tempo massimo di una chiamata: oltre, l'esito è «incerto» e si rilegge (decisions §33).
const rpcTimeout = Duration(seconds: 15);

class SupabaseShiftRepository implements ShiftRepository {
  SupabaseShiftRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<Shift?> current() async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) throw StateError('nessuna sessione');
    final row = await _client
        .from('rider_shifts')
        .select('id, location_id, started_at')
        .eq('rider_id', uid)
        .isFilter('ended_at', null)
        .maybeSingle()
        .timeout(rpcTimeout);
    return row == null ? null : Shift.fromRow(row);
  }

  @override
  Future<void> start() async {
    await _client.rpc('start_shift').timeout(rpcTimeout);
  }

  @override
  Future<void> end() async {
    await _client.rpc('end_shift').timeout(rpcTimeout);
  }

  @override
  Future<String?> locationName(String locationId) async {
    final row = await _client.from('locations').select('name').eq('id', locationId).maybeSingle().timeout(rpcTimeout);
    return row?['name'] as String?;
  }
}

/// Sovrascritto in `main.dart` (e nei test).
final shiftRepositoryProvider = Provider<ShiftRepository>(
  (ref) => throw UnimplementedError('shiftRepositoryProvider non sovrascritto'),
);
