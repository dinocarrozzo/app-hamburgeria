import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:go_router/go_router.dart';

import '../core/rome_time.dart';
import '../report/report_providers.dart';
import '../report/report_text.dart';
import 'shift_controller.dart';

/// Altezza dei pulsanti principali del turno: grandi, per l'uso con i guanti o in moto.
const bigButtonHeight = 72.0;

/// Pagina «Turno»: «Inizia il turno» / «Chiudi il turno» (con conferma), sede, ora di inizio e
/// durata. La sede è quella del profilo: il server non permette di sceglierla (decisions §33).
class ShiftPage extends ConsumerStatefulWidget {
  const ShiftPage({super.key});

  @override
  ConsumerState<ShiftPage> createState() => _ShiftPageState();
}

class _ShiftPageState extends ConsumerState<ShiftPage> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // La durata si aggiorna da sola (ogni 30 s basta: i minuti).
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _confirmEnd() async {
    // Con una consegna in corso il turno non si chiude: messaggio subito, senza chiedere conferma.
    if (!await ref.read(shiftControllerProvider.notifier).guardEnd()) return;
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Chiudere il turno?'),
        content: const Text('Non vedrai più le consegne libere e non riceverai più gli avvisi.'),
        actions: [
          TextButton(
            key: const Key('shift-end-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('No, resto in turno'),
          ),
          FilledButton(
            key: const Key('shift-end-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Chiudi il turno'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await ref.read(shiftControllerProvider.notifier).end();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(shiftControllerProvider);
    // Turno chiuso dal rider: si apre il suo report (una volta sola).
    ref.listen(shiftControllerProvider.select((s) => s.reportShiftId), (_, id) {
      if (id == null) return;
      ref.read(shiftControllerProvider.notifier).consumeReportRequest();
      context.go('/shift/report/$id');
    });
    final now = ref.watch(clockProvider)();
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Turno')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (s.closedBySystem) ...[
              Card(
                key: const Key('shift-closed-by-system'),
                color: scheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          'Il tuo turno è stato chiuso dal locale o dal sistema. '
                          'Per vedere le consegne apri un nuovo turno.',
                          style: TextStyle(color: scheme.onErrorContainer),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        key: const Key('shift-closed-ok'),
                        onPressed: ref.read(shiftControllerProvider.notifier).dismissSystemNotice,
                        child: const Text('Ho capito'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            switch (s.status) {
              ShiftStatus.loading => const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator(semanticsLabel: 'Carico il turno')),
              ),
              ShiftStatus.error => _ErrorCard(message: s.message),
              ShiftStatus.closed => _ClosedCard(state: s),
              ShiftStatus.open => _OpenCard(state: s, now: now, onEnd: _confirmEnd),
            },
            const SizedBox(height: 16),
            const _RecentReports(),
          ],
        ),
      ),
    );
  }
}

class _ErrorCard extends ConsumerWidget {
  const _ErrorCard({this.message});

  final String? message;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(message ?? 'Non riesco a leggere il turno.'),
          const SizedBox(height: 12),
          FilledButton(
            key: const Key('shift-retry'),
            onPressed: ref.read(shiftControllerProvider.notifier).retry,
            child: const Text('Riprova'),
          ),
        ],
      ),
    ),
  );
}

class _ClosedCard extends ConsumerWidget {
  const _ClosedCard({required this.state});

  final ShiftState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Turno chiuso', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          const Text('Apri il turno per vedere le consegne e ricevere gli avvisi.'),
          const SizedBox(height: 16),
          SizedBox(
            height: bigButtonHeight,
            child: FilledButton(
              key: const Key('shift-start'),
              onPressed: state.busy ? null : ref.read(shiftControllerProvider.notifier).start,
              child: state.busy
                  ? const Text('Apro il turno…', style: TextStyle(fontSize: 20))
                  : const Text('Inizia il turno', style: TextStyle(fontSize: 20)),
            ),
          ),
          if (state.message != null) _Message(state.message!),
        ],
      ),
    ),
  );
}

class _OpenCard extends ConsumerWidget {
  const _OpenCard({required this.state, required this.now, required this.onEnd});

  final ShiftState state;
  final DateTime now;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shift = state.shift!;
    final elapsed = now.difference(shift.startedAt);
    final scheme = Theme.of(context).colorScheme;
    final long = elapsed >= forgottenShiftAfter;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    ExcludeSemantics(child: Icon(Icons.check_circle, color: scheme.primary)),
                    const SizedBox(width: 8),
                    Expanded(child: Text('Turno aperto', style: Theme.of(context).textTheme.headlineSmall)),
                  ],
                ),
                const SizedBox(height: 12),
                if (state.locationName != null) Text('Sede: ${state.locationName}', key: const Key('shift-location')),
                Text('Iniziato alle ${formatRomeHm(shift.startedAt)}', key: const Key('shift-started')),
                Text('Durata: ${formatDuration(elapsed)}', key: const Key('shift-duration')),
              ],
            ),
          ),
        ),
        if (long) ...[
          const SizedBox(height: 12),
          Card(
            key: const Key('shift-long-warning'),
            color: scheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Il turno è aperto da ${elapsed.inHours} ore: vuoi chiuderlo?',
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        SizedBox(
          height: bigButtonHeight,
          child: OutlinedButton(
            key: const Key('shift-end'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, bigButtonHeight)),
            onPressed: state.busy ? null : onEnd,
            child: Text(state.busy ? 'Chiudo il turno…' : 'Chiudi il turno', style: const TextStyle(fontSize: 20)),
          ),
        ),
        if (state.message != null) _Message(state.message!),
        const SizedBox(height: 12),
        SizedBox(
          height: 56,
          child: OutlinedButton.icon(
            key: const Key('shift-report-current'),
            onPressed: () => context.go('/shift/report/${shift.id}'),
            icon: const Icon(Icons.receipt_long_outlined),
            label: const Text('Vedi il report fin qui'),
          ),
        ),
      ],
    );
  }
}

/// Report dei turni degli ultimi 7 giorni (il riepilogo c'è sempre; i nomi dei clienti solo entro
/// 12 ore dalla presa della consegna).
class _RecentReports extends ConsumerWidget {
  const _RecentReports();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recent = ref.watch(recentShiftsProvider);
    return recent.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'Non riesco a leggere i turni recenti.',
                  key: Key('recent-error'),
                ),
              ),
              TextButton(
                key: const Key('recent-retry'),
                onPressed: () => ref.invalidate(recentShiftsProvider),
                child: const Text('Riprova'),
              ),
            ],
          ),
        ),
      ),
      data: (list) {
        if (list.isEmpty) return const SizedBox.shrink();
        return Card(
          key: const Key('recent-reports'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Semantics(
                  header: true,
                  child: Text(
                    'Report degli ultimi 7 giorni',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
              for (final s in list)
                ListTile(
                  key: Key('recent-${s.id}'),
                  minVerticalPadding: 12,
                  title: Text(shiftLabel(s)),
                  trailing: const ExcludeSemantics(
                    child: Icon(Icons.chevron_right),
                  ),
                  onTap: () => context.go('/shift/report/${s.id}'),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Semantics(
      liveRegion: true,
      child: Text(
        text,
        key: const Key('shift-message'),
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    ),
  );
}
