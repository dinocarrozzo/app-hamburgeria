import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/role_provider.dart';
import '../core/live_feed.dart';
import '../menu/menu_dialogs.dart' show confirmMenuAction;
import '../orders/order_format.dart' show clockProvider, formatDayHm, formatEuro, formatHm, formatWhen;
import 'rider_models.dart';
import 'riders_repository.dart';
import 'shift_report_dialog.dart';

/// Sezione "Rider e report" (registrata in `main.dart`): staff della propria sede e admin.
/// Turni aperti con le consegne in corso, rilascio di una consegna ferma, chiusura del turno,
/// turni chiusi degli ultimi 7 giorni e report di turno con esportazione CSV.
class RidersPage extends ConsumerWidget {
  const RidersPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider).value;
    if (profile == null) return const Center(child: CircularProgressIndicator());
    if (!profile.usesPanel) return const Center(child: Text('Non autorizzato'));
    return RidersView(key: ValueKey(profile.id), isAdmin: profile.role == AppRole.admin);
  }
}

class RidersView extends ConsumerStatefulWidget {
  const RidersView({super.key, required this.isAdmin});

  final bool isAdmin;

  @override
  ConsumerState<RidersView> createState() => _RidersViewState();
}

class _RidersViewState extends ConsumerState<RidersView> {
  late final RidersRepository _repo;
  late final LiveFeed<RidersOverview> _feed;
  StreamSubscription<RidersOverview>? _sub;
  RidersOverview? _data;
  bool _loadError = false;
  bool _busy = false;
  String? _locationFilter;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(ridersRepositoryProvider);
    // la pagina non mostra le posizioni: il canale non ascolta rider_locations (§19, I2)
    _feed = LiveFeed(fetch: _repo.overview, changes: () => _repo.changes(positions: false));
    _sub = _feed.stream.listen(
      (data) {
        if (mounted) {
          setState(() {
            _data = data;
            _loadError = false;
          });
        }
      },
      // Dopo il primo caricamento un errore lascia i dati precedenti (il polling riprova).
      onError: (Object _) {
        if (mounted && _data == null) setState(() => _loadError = true);
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // sezione nascosta nella shell (IndexedStack): niente caricamenti né canale Realtime
    _feed.visible = Visibility.of(context);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _retry() {
    setState(() => _loadError = false);
    _feed.refresh();
  }

  void _snack(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) _snack(describeRiderError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
      _feed.refresh();
    }
  }

  Map<String, String> get _names => _data?.riderNames ?? const {};

  String _locationName(String id) {
    for (final l in _data?.locations ?? const []) {
      if (l.id == id) return l.name;
    }
    return 'Sede sconosciuta';
  }

  Future<void> _release(ActiveDelivery d) async {
    final who = d.customerName?.trim();
    final ok = await confirmMenuAction(context,
        title: who == null || who.isEmpty ? 'Rilasciare questa consegna?' : 'Rilasciare la consegna di $who?',
        message: 'La consegna torna tra quelle pronte e un altro rider potrà prenderla. '
            'Il rider assegnato riceverà un avviso.',
        yes: 'Rilascia');
    if (!ok || !mounted) return;
    await _run(() => _repo.releaseDelivery(d.orderId));
  }

  Future<void> _closeShift(RiderShift s) async {
    final ok = await confirmMenuAction(context,
        title: 'Chiudere il turno di ${riderLabel(s.riderId, _names)}?',
        message: 'Il rider non potrà prendere consegne finché non apre un nuovo turno.',
        yes: 'Chiudi turno');
    if (!ok || !mounted) return;
    await _run(() => _repo.closeShift(s.id));
  }

  Future<void> _report(RiderShift s) => ShiftReportDialog.show(context,
      shift: s, riderLabel: riderLabel(s.riderId, _names), locationName: _locationName(s.locationId));

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (_loadError) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Impossibile caricare i turni'),
            const SizedBox(height: 8),
            FilledButton(onPressed: _retry, child: const Text('Riprova')),
          ],
        ),
      );
    }
    if (data == null) return const Center(child: CircularProgressIndicator());
    final text = Theme.of(context).textTheme;
    final now = ref.watch(clockProvider)();
    bool inFilter(String locationId) => _locationFilter == null || _locationFilter == locationId;
    final shifts = [for (final s in data.shifts) if (inFilter(s.locationId)) s];
    final open = [for (final s in shifts) if (s.isOpen) s];
    final closed = [for (final s in shifts) if (!s.isOpen) s];
    final openIds = {for (final s in data.shifts) if (s.isOpen) s.id};
    final deliveries = [for (final d in data.deliveries) if (inFilter(d.locationId)) d];
    final orphans = [
      for (final d in deliveries)
        if (d.riderId == null || d.riderShiftId == null || !openIds.contains(d.riderShiftId)) d
    ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Rider e report', style: text.headlineMedium?.copyWith(fontWeight: FontWeight.bold)),
            if (widget.isAdmin)
              DropdownButton<String?>(
                key: const ValueKey('riders-location'),
                value: _locationFilter,
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Tutte le sedi')),
                  for (final l in data.locations) DropdownMenuItem<String?>(value: l.id, child: Text(l.name)),
                ],
                onChanged: (v) => setState(() => _locationFilter = v),
              ),
            IconButton(
              key: const ValueKey('riders-refresh'),
              tooltip: 'Aggiorna',
              onPressed: _feed.refresh,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text('Turni aperti', style: text.titleLarge),
        if (open.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Nessun turno aperto')),
        for (final s in open)
          _openShift(s, [for (final d in deliveries) if (d.riderShiftId == s.id && d.riderId != null) d], now),
        if (orphans.isNotEmpty) ...[
          const SizedBox(height: 16),
          Card(
            key: const ValueKey('orphan-deliveries'),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Consegne in corso senza turno aperto', style: text.titleMedium),
                  const Text('Il rider non ha più un turno aperto o l\'account non esiste più: '
                      'rilasciale così un altro rider può prenderle.'),
                  for (final d in orphans)
                    _deliveryRow(d, now, prefix: d.riderId == null ? 'Senza rider' : riderLabel(d.riderId, _names)),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Text('Turni chiusi (ultimi 7 giorni)', style: text.titleLarge),
        if (closed.isEmpty)
          const Padding(padding: EdgeInsets.all(8), child: Text('Nessun turno negli ultimi 7 giorni')),
        for (final s in closed) _closedShift(s),
      ],
    );
  }

  Widget _openShift(RiderShift s, List<ActiveDelivery> mine, DateTime now) {
    final text = Theme.of(context).textTheme;
    return Card(
      key: ValueKey('shift-${s.id}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(riderLabel(s.riderId, _names), style: text.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                Text('${_locationName(s.locationId)} · In turno dalle ${formatWhen(s.startedAt, now)}'),
                OutlinedButton.icon(
                  key: ValueKey('report-${s.id}'),
                  onPressed: () => _report(s),
                  icon: const Icon(Icons.summarize),
                  label: const Text('Report'),
                ),
                if (s.riderId != null)
                  OutlinedButton.icon(
                    key: ValueKey('close-shift-${s.id}'),
                    onPressed: _busy ? null : () => _closeShift(s),
                    icon: const Icon(Icons.stop_circle_outlined),
                    label: const Text('Chiudi turno'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (mine.isEmpty) const Text('Nessuna consegna in corso'),
            for (final d in mine) _deliveryRow(d, now),
          ],
        ),
      ),
    );
  }

  Widget _deliveryRow(ActiveDelivery d, DateTime now, {String? prefix}) {
    final claimed = d.claimedAt;
    final parts = [
      if (claimed != null) 'presa alle ${formatWhen(claimed, now)}',
      formatEuro(d.totalCents),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          const Icon(Icons.delivery_dining),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text([
                  ?prefix,
                  d.customerName?.trim().isNotEmpty == true ? d.customerName!.trim() : 'Cliente',
                  ?d.address,
                ].join(' · ')),
                Text(parts.join(' · ')),
              ],
            ),
          ),
          TextButton.icon(
            key: ValueKey('release-${d.orderId}'),
            onPressed: _busy ? null : () => _release(d),
            icon: const Icon(Icons.undo),
            label: const Text('Rilascia consegna'),
          ),
        ],
      ),
    );
  }

  Widget _closedShift(RiderShift s) {
    final text = Theme.of(context).textTheme;
    return Card(
      key: ValueKey('shift-${s.id}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(riderLabel(s.riderId, _names), style: text.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
            Text('${_locationName(s.locationId)} · ${formatDayHm(s.startedAt)} – ${formatDayHm(s.endedAt!)}'),
            OutlinedButton.icon(
              key: ValueKey('report-${s.id}'),
              onPressed: () => _report(s),
              icon: const Icon(Icons.summarize),
              label: const Text('Report'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Riga orari del report: `18:00 → 18:25`.
String reportTimes(ShiftReportRow r) {
  final from = r.claimedAt == null ? '—' : formatHm(r.claimedAt!);
  final to = r.deliveredAt == null ? '—' : formatHm(r.deliveredAt!);
  return '$from → $to';
}
