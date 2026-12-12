import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/external_actions.dart';
import '../orders/order_format.dart' show formatDayHm, formatEuro;
import 'rider_models.dart';
import 'riders_page.dart' show reportTimes;
import 'riders_repository.dart';
import 'shift_report_csv.dart';

/// Report di un turno: riepilogo (consegne, durata media, contanti, POS, non indicato,
/// annullate, in corso), una riga per consegna e "Esporta CSV".
class ShiftReportDialog extends ConsumerStatefulWidget {
  const ShiftReportDialog({
    super.key,
    required this.shift,
    required this.riderLabel,
    required this.locationName,
  });

  final RiderShift shift;
  final String riderLabel;
  final String locationName;

  static Future<void> show(BuildContext context,
          {required RiderShift shift, required String riderLabel, required String locationName}) =>
      showDialog<void>(
        context: context,
        builder: (_) => ShiftReportDialog(shift: shift, riderLabel: riderLabel, locationName: locationName),
      );

  @override
  ConsumerState<ShiftReportDialog> createState() => _ShiftReportDialogState();
}

class _ShiftReportDialogState extends ConsumerState<ShiftReportDialog> {
  ShiftReport? _report;
  String? _error;
  bool _exporting = false;

  /// Esito dell'esportazione, mostrato nella finestra (§19, M7); null = nessuno.
  ({String text, bool ok})? _exportStatus;

  @override
  void initState() {
    super.initState();
    ref.read(ridersRepositoryProvider).report(widget.shift.id).then((r) {
      if (mounted) setState(() => _report = r);
    }, onError: (Object e) {
      if (mounted) setState(() => _error = describeRiderError(e));
    });
  }

  Future<void> _export(ShiftReport r) async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _exportStatus = null;
    });
    try {
      final csv = buildShiftReportCsv(riderLabel: widget.riderLabel, summary: r.summary, rows: r.rows);
      final saved = await ref.read(fileSaverProvider).save(
            fileName: shiftReportFileName(r.summary.startedAt),
            bytes: shiftReportCsvBytes(csv),
            mimeType: 'text/csv',
          );
      if (saved && mounted) setState(() => _exportStatus = (text: 'Report salvato', ok: true));
    } catch (_) {
      if (mounted) setState(() => _exportStatus = (text: 'Impossibile salvare il file', ok: false));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _report;
    final s = widget.shift;
    final period = s.endedAt == null
        ? 'dalle ${formatDayHm(s.startedAt)} (turno aperto)'
        : '${formatDayHm(s.startedAt)} – ${formatDayHm(s.endedAt!)}';
    return AlertDialog(
      title: Text('Report turno — ${widget.riderLabel}'),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${widget.locationName} · $period'),
              const SizedBox(height: 12),
              if (_error != null)
                Text(_error!)
              else if (r == null)
                const Center(child: CircularProgressIndicator())
              else
                ..._content(r),
              if (_exportStatus case final st?)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    key: const ValueKey('export-status'),
                    children: [
                      Icon(st.ok ? Icons.check_circle : Icons.error,
                          color: st.ok ? Colors.green.shade700 : Theme.of(context).colorScheme.error),
                      const SizedBox(width: 8),
                      Expanded(child: Text(st.text)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (r != null)
          FilledButton.icon(
            key: const ValueKey('export-csv'),
            onPressed: _exporting ? null : () => _export(r),
            icon: const Icon(Icons.download),
            label: const Text('Esporta CSV'),
          ),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Chiudi')),
      ],
    );
  }

  List<Widget> _content(ShiftReport r) {
    final sum = r.summary;
    final text = Theme.of(context).textTheme;
    return [
      if (sum.partial)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text('Turno ancora aperto: report parziale',
              style: TextStyle(color: Theme.of(context).colorScheme.tertiary, fontWeight: FontWeight.bold)),
        ),
      Wrap(
        key: const ValueKey('report-summary'),
        spacing: 16,
        runSpacing: 4,
        children: [
          Text('Consegne: ${sum.deliveries}'),
          Text('Durata media: ${durationLabel(sum.avgDurationSeconds)}'),
          Text('Contanti: ${formatEuro(sum.cashCents)}'),
          Text('POS: ${formatEuro(sum.posCents)}'),
          Text('Non indicato: ${formatEuro(sum.unspecifiedCents)}'),
          Text('Annullate: ${sum.cancelled}'),
          Text('In corso: ${sum.inProgress}'),
        ],
      ),
      const Divider(height: 24),
      if (r.rows.isEmpty) const Text('Nessuna consegna in questo turno'),
      for (final row in r.rows)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(row.customerName ?? 'Cliente', style: text.titleSmall),
              if (row.address != null) Text(row.address!),
              Text([
                reportTimes(row),
                if (row.status == ReportRowStatus.delivered) durationLabel(row.durationSeconds),
                formatEuro(row.totalCents),
                if (row.status == ReportRowStatus.delivered) paymentLabel(row),
              ].join(' · ')),
              if (row.status != ReportRowStatus.delivered)
                Text(row.status.label,
                    style: TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.bold)),
            ],
          ),
        ),
    ];
  }
}
