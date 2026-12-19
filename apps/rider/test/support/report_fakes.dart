// Finti per report di turno e condivisione (piano Fase 3, E4): nessuna rete, esiti decisi dal test.
import 'dart:async';

import 'package:rider/core/text_sharer.dart';
import 'package:rider/report/report_models.dart';
import 'package:rider/report/report_repository.dart';

import 'delivery_fakes.dart';

ReportRow reportRow(
  String id, {
  String name = 'Mario Rossi',
  String address = 'Via Roma 12, Lequile',
  ReportRowStatus status = ReportRowStatus.completed,
  String? paidWith = 'cash',
  int cents = 2350,
  DateTime? claimed,
  DateTime? delivered,
  int? seconds = 1200,
}) => ReportRow(
  orderId: id,
  status: status,
  customerName: name,
  address: address,
  totalCents: cents,
  paidWith: paidWith,
  claimedAt: claimed ?? t0.add(const Duration(minutes: 10)),
  deliveredAt: status == ReportRowStatus.completed
      ? (delivered ?? t0.add(const Duration(minutes: 30)))
      : null,
  durationSeconds: status == ReportRowStatus.completed ? seconds : null,
);

ReportSummary reportSummary({
  String shiftId = 'sh-1',
  DateTime? start,
  DateTime? end,
  bool partial = false,
  int deliveries = 2,
  int? avg = 1200,
  int cash = 2350,
  int pos = 1800,
  int unspecified = 0,
  int cancelled = 0,
  int inProgress = 0,
}) => ReportSummary(
  shiftId: shiftId,
  startedAt: start ?? t0,
  endedAt: partial
      ? null
      : (end ?? t0.add(const Duration(hours: 3, minutes: 10))),
  partial: partial,
  deliveries: deliveries,
  avgDurationSeconds: avg,
  cashCents: cash,
  posCents: pos,
  unspecifiedCents: unspecified,
  cancelled: cancelled,
  inProgress: inProgress,
);

class FakeReportRepository implements ReportRepository {
  final Map<String, ReportSummary> summaries = {'sh-1': reportSummary()};
  final Map<String, List<ReportRow>> rowsByShift = {
    'sh-1': [
      reportRow('o-1'),
      reportRow(
        'o-2',
        name: 'Anna Verdi',
        paidWith: 'pos',
        cents: 1800,
        delivered: t0.add(const Duration(hours: 1)),
      ),
    ],
  };
  List<ShiftRef> recent = [
    ShiftRef(
      id: 'sh-1',
      startedAt: t0,
      endedAt: t0.add(const Duration(hours: 3, minutes: 10)),
    ),
  ];

  Object? summaryError;
  Object? rowsError;
  Object? recentError;
  int summaryCalls = 0;
  int rowsCalls = 0;
  Completer<void>? gate;

  @override
  Future<ReportSummary> summary(String shiftId) async {
    summaryCalls++;
    await gate?.future;
    if (summaryError != null) throw summaryError!;
    return summaries[shiftId] ?? (throw rpcError('shift_not_found'));
  }

  @override
  Future<List<ReportRow>> rows(String shiftId) async {
    rowsCalls++;
    if (rowsError != null) throw rowsError!;
    return List.of(rowsByShift[shiftId] ?? const []);
  }

  @override
  Future<List<ShiftRef>> recentShifts({int days = 7}) async {
    if (recentError != null) throw recentError!;
    return List.of(recent);
  }
}

class FakeTextSharer implements TextSharer {
  final List<({String subject, String text})> shared = [];
  ShareOutcome outcome = ShareOutcome.shared;
  Completer<void>? gate;

  @override
  Future<ShareOutcome> share({
    required String subject,
    required String text,
  }) async {
    shared.add((subject: subject, text: text));
    await gate?.future;
    return outcome;
  }
}
