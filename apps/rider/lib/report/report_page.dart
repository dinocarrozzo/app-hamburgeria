import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/errors.dart';
import '../core/money.dart';
import '../core/rome_time.dart';
import '../core/text_sharer.dart';
import '../shift/shift_controller.dart' show formatDuration;
import 'report_models.dart';
import 'report_providers.dart';
import 'report_text.dart';

const reportHiddenNamesMessage =
    'Per riservatezza i nomi dei clienti sono visibili per 12 ore dalla presa della consegna.';
const reportPartialMessage =
    'Il turno è ancora aperto: i numeri sono parziali.';

/// Report di fine turno: totali contanti e POS, numero di consegne, orari e l'elenco delle
/// consegne con **il nome del cliente**. Leggibile, e condivisibile **solo con un tocco del rider**
/// come testo semplice nel foglio di condivisione di sistema (decisions §35).
class ShiftReportPage extends ConsumerWidget {
  const ShiftReportPage({
    super.key,
    required this.shiftId,
    required this.onBack,
  });

  final String shiftId;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final report = ref.watch(shiftReportProvider(shiftId));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Report del turno'),
        leading: BackButton(key: const Key('report-back'), onPressed: onBack),
      ),
      body: SafeArea(
        child: report.when(
          data: (r) => _ReportBody(report: r),
          loading: () => const Center(
            child: CircularProgressIndicator(
              semanticsLabel: 'Carico il report',
            ),
          ),
          error: (e, _) => ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  isNetworkError(e)
                      ? networkErrorMessage
                      : 'Non riesco a leggere il report del turno.',
                  key: const Key('report-error'),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 56,
                child: FilledButton(
                  key: const Key('report-retry'),
                  onPressed: () => ref.invalidate(shiftReportProvider(shiftId)),
                  child: const Text('Riprova'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReportBody extends ConsumerStatefulWidget {
  const _ReportBody({required this.report});

  final ShiftReport report;

  @override
  ConsumerState<_ReportBody> createState() => _ReportBodyState();
}

class _ReportBodyState extends ConsumerState<_ReportBody> {
  bool _busy = false;
  String? _message;

  Future<void> _share() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final outcome = await ref
        .read(textSharerProvider)
        .share(
          subject: 'Report di fine turno',
          text: buildReportText(widget.report),
        );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (outcome == ShareOutcome.failed) {
        _message = 'Non riesco ad aprire la condivisione. Riprova.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.report;
    final s = r.summary;
    final theme = Theme.of(context);
    final end = s.endedAt;
    // Non una lista pigra: tutte le consegne esistono sempre (lettori di schermo, test).
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            key: const Key('report-summary'),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      formatRomeDate(s.startedAt),
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    end == null
                        ? 'Dalle ${formatRomeHm(s.startedAt)} · ancora aperto'
                        : 'Dalle ${formatRomeHm(s.startedAt)} alle ${formatRomeHm(end)} · '
                              '${formatDuration(end.difference(s.startedAt))}',
                    key: const Key('report-times'),
                  ),
                  const SizedBox(height: 16),
                  _Line(
                    label: 'Consegne',
                    value: '${s.deliveries}',
                    k: 'report-deliveries',
                  ),
                  _Line(
                    label: 'Contanti da consegnare',
                    value: formatEuro(s.cashCents),
                    k: 'report-cash',
                    strong: true,
                  ),
                  _Line(
                    label: 'Pagato con il POS',
                    value: formatEuro(s.posCents),
                    k: 'report-pos',
                    strong: true,
                  ),
                  if (s.unspecifiedCents > 0)
                    _Line(
                      label: 'Pagamento non indicato',
                      value: formatEuro(s.unspecifiedCents),
                      k: 'report-unspecified',
                    ),
                  if (s.cancelled > 0)
                    _Line(
                      label: 'Annullate',
                      value: '${s.cancelled}',
                      k: 'report-cancelled',
                    ),
                  if (s.inProgress > 0)
                    _Line(
                      label: 'Ancora in corso',
                      value: '${s.inProgress}',
                      k: 'report-in-progress',
                    ),
                  if (s.avgDurationSeconds != null)
                    _Line(
                      label: 'Durata media',
                      value: formatDuration(
                        Duration(seconds: s.avgDurationSeconds!),
                      ),
                      k: 'report-avg',
                    ),
                ],
              ),
            ),
          ),
          if (s.partial || end == null) ...[
            const SizedBox(height: 12),
            Text(reportPartialMessage, key: const Key('report-partial-note')),
          ],
          const SizedBox(height: 12),
          SizedBox(
            height: 56,
            child: FilledButton.icon(
              key: const Key('report-share'),
              onPressed: _busy ? null : _share,
              icon: const Icon(Icons.share_outlined),
              label: const Text('Condividi il report'),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Si condivide come testo, con i nomi dei clienti e gli importi. Mandalo solo a chi ti serve.',
            style: theme.textTheme.bodySmall,
          ),
          if (_message != null) ...[
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: Text(
                _message!,
                key: const Key('report-share-error'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          ],
          const SizedBox(height: 16),
          if (r.namesHidden)
            Card(
              key: const Key('report-hidden-note'),
              color: theme.colorScheme.surfaceContainerHighest,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(reportHiddenNamesMessage),
              ),
            ),
          if (r.rows.isNotEmpty) ...[
            Semantics(
              header: true,
              child: Text(
                'Consegne del turno',
                style: theme.textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: 8),
            for (final row in r.rows) _RowCard(row: row),
          ] else if (!r.namesHidden)
            const Text(
              'Nessuna consegna in questo turno.',
              key: Key('report-empty'),
            ),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({
    required this.label,
    required this.value,
    required this.k,
    this.strong = false,
  });

  final String label;
  final String value;
  final String k;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final style = strong ? Theme.of(context).textTheme.titleMedium : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: MergeSemantics(
        child: Row(
          children: [
            Expanded(child: Text(label, style: style)),
            Text(value, key: Key(k), style: style),
          ],
        ),
      ),
    );
  }
}

class _RowCard extends StatelessWidget {
  const _RowCard({required this.row});

  final ReportRow row;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final at = rowTime(row);
    final name = row.customerName.isEmpty ? 'Cliente' : row.customerName;
    final outcome = rowOutcomeLabel(row);
    final duration = row.durationSeconds == null
        ? null
        : formatDuration(Duration(seconds: row.durationSeconds!));
    final details = [
      if (row.address.isNotEmpty) row.address,
      if (at != null) 'alle ${formatRomeHm(at)}',
      ?duration,
    ].join(' · ');
    return Card(
      key: Key('report-row-${row.orderId}'),
      child: Semantics(
        container: true,
        label:
            '$name. $outcome. ${euroSpeech(row.totalCents)}${details.isEmpty ? '' : '. $details'}',
        child: ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: theme.textTheme.titleMedium),
                      if (details.isNotEmpty)
                        Text(details, style: theme.textTheme.bodyMedium),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      formatEuro(row.totalCents),
                      style: theme.textTheme.titleMedium,
                    ),
                    Text(outcome, style: theme.textTheme.bodyMedium),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
