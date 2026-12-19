import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/errors.dart';
import '../shift/shift_repository.dart' show rpcTimeout;
import 'report_models.dart';

/// Report di turno (migrazione 0014) e turni recenti. Errori delle RPC: `not_authenticated`,
/// `shift_not_found`, `forbidden` (le righe con i nomi si negano al rider oltre 12 ore dalla fine
/// del turno).
abstract class ReportRepository {
  /// `shift_report_summary(p_shift_id)`: sempre disponibile al rider del turno.
  Future<ReportSummary> summary(String shiftId);

  /// `shift_report_rows(p_shift_id)`: nomi e indirizzi, solo nella finestra di 12 ore.
  Future<List<ReportRow>> rows(String shiftId);

  /// I miei turni degli ultimi [days] giorni, dal più recente.
  Future<List<ShiftRef>> recentShifts({int days = 7});
}

class SupabaseReportRepository implements ReportRepository {
  SupabaseReportRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<ReportSummary> summary(String shiftId) async {
    final json = await _client
        .rpc('shift_report_summary', params: {'p_shift_id': shiftId})
        .timeout(rpcTimeout);
    return ReportSummary.fromJson(Map<String, dynamic>.from(json as Map));
  }

  @override
  Future<List<ReportRow>> rows(String shiftId) async {
    final json = await _client
        .rpc('shift_report_rows', params: {'p_shift_id': shiftId})
        .timeout(rpcTimeout);
    return [
      for (final r in (json as List))
        ReportRow.fromJson(Map<String, dynamic>.from(r as Map)),
    ];
  }

  @override
  Future<List<ShiftRef>> recentShifts({int days = 7}) async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) throw StateError('nessuna sessione');
    final since = DateTime.now()
        .toUtc()
        .subtract(Duration(days: days))
        .toIso8601String();
    final rows = await _client
        .from('rider_shifts')
        .select('id, started_at, ended_at')
        .eq('rider_id', uid)
        .gte('started_at', since)
        .order('started_at', ascending: false)
        .timeout(rpcTimeout);
    return [
      for (final r in rows) ShiftRef.fromRow(Map<String, dynamic>.from(r)),
    ];
  }
}

/// Sovrascritto in `main.dart` (e nei test).
final reportRepositoryProvider = Provider<ReportRepository>(
  (ref) =>
      throw UnimplementedError('reportRepositoryProvider non sovrascritto'),
);

/// Legge riepilogo e righe. Le righe che il server nega (`forbidden`: oltre 12 ore) o non trova
/// non fanno fallire il report: restano i totali e il messaggio sulla riservatezza. Un errore di
/// rete su una delle due letture invece sì (si riprova: non si mostra mai un report a metà).
Future<ShiftReport> loadShiftReport(
  ReportRepository repo,
  String shiftId,
) async {
  final summary = await repo.summary(shiftId);
  var rows = const <ReportRow>[];
  var hidden = false;
  try {
    rows = await repo.rows(shiftId);
  } catch (e) {
    final code = rpcErrorCode(e);
    if (code == 'forbidden') {
      hidden = true;
    } else {
      rethrow;
    }
  }
  // Il server elenca meno righe del previsto: le ha tolte per riservatezza (consegne di oltre 12 ore).
  if (!hidden && rows.length < summary.listedCount) hidden = true;
  return ShiftReport(summary: summary, rows: rows, namesHidden: hidden);
}
