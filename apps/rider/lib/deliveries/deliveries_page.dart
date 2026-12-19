import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/rome_time.dart';
import '../core/visibility.dart';
import '../shift/shift_controller.dart';
import '../tracking/sharing_flow.dart';
import '../tracking/tracking_controller.dart';
import '../tracking/tracking_status_card.dart';
import 'available_models.dart';
import 'claim_sheet.dart';
import 'deliveries_controllers.dart';
import 'delivery_cards.dart';
import 'delivery_detail.dart';

/// Larghezza da cui elenco e dettaglio stanno affiancati (tablet, piano D14).
const twoPaneBreakpoint = 720.0;

/// Sezione «Consegne»: in cima «In corso», sotto «Libere», in fondo «Concluse».
class DeliveriesPage extends ConsumerStatefulWidget {
  const DeliveriesPage({super.key, this.notice});

  /// `cancelled` o `released` dal tocco su una notifica: avviso sulla consegna interessata.
  final String? notice;

  @override
  ConsumerState<DeliveriesPage> createState() => _DeliveriesPageState();
}

class _DeliveriesPageState extends ConsumerState<DeliveriesPage> {
  String? _selected;
  bool _noticeDismissed = false;

  Future<void> _refresh() async {
    ref.read(availableControllerProvider.notifier).refresh();
    ref.read(mineControllerProvider.notifier).refresh();
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }

  Future<void> _openClaim(AvailableDelivery d) async {
    final claimed = await showClaimSheet(context, d);
    if (claimed != true || !mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(const SnackBar(content: Text('Consegna presa: è tra quelle in corso')));
    _open(d.id);
    // La presa è un tocco del rider con l'app visibile: qui può partire la condivisione (D6).
    // (La pagina dell'elenco resta sotto il dettaglio: il suo contesto è ancora valido.)
    await startSharingFlow(context, ref);
  }

  void _open(String id) {
    final wide = MediaQuery.sizeOf(context).width >= twoPaneBreakpoint;
    if (wide) {
      setState(() => _selected = id);
    } else {
      context.go('/deliveries/$id');
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= twoPaneBreakpoint;
    final list = _DeliveriesList(
      notice: _noticeDismissed ? null : widget.notice,
      onDismissNotice: () => setState(() => _noticeDismissed = true),
      onRefresh: _refresh,
      onClaim: _openClaim,
      onOpen: _open,
      selected: _selected,
    );
    return ScreenVisibility(
      container: ProviderScope.containerOf(context, listen: false),
      child: Scaffold(
        appBar: AppBar(title: const Text('Consegne')),
        body: SafeArea(
          child: wide
              ? Row(
                  children: [
                    Expanded(flex: 2, child: list),
                    const VerticalDivider(width: 1),
                    Expanded(
                      flex: 3,
                      child: _selected == null
                          ? const Center(child: Text('Scegli una consegna per vederne i dettagli'))
                          : DeliveryDetailView(orderId: _selected!, onGone: () => setState(() => _selected = null)),
                    ),
                  ],
                )
              : list,
        ),
      ),
    );
  }
}

class _DeliveriesList extends ConsumerWidget {
  const _DeliveriesList({
    required this.notice,
    required this.onDismissNotice,
    required this.onRefresh,
    required this.onClaim,
    required this.onOpen,
    required this.selected,
  });

  final String? notice;
  final VoidCallback onDismissNotice;
  final Future<void> Function() onRefresh;
  final void Function(AvailableDelivery) onClaim;
  final void Function(String id) onOpen;
  final String? selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shift = ref.watch(shiftControllerProvider);
    final available = ref.watch(availableControllerProvider);
    final mine = ref.watch(mineControllerProvider);
    final actions = ref.watch(deliveryActionsProvider);
    final now = ref.watch(clockProvider)();
    final theme = Theme.of(context);
    final inProgress = mine.inProgress;
    final finished = mine.finished;
    final currentId = ref.watch(currentDeliveryIdProvider);
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        key: const Key('deliveries-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          if (notice != null) _NoticeCard(kind: notice!, onDismiss: onDismissNotice),
          if (shift.closedBySystem)
            Card(
              key: const Key('deliveries-closed-by-system'),
              color: theme.colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    'Il tuo turno è stato chiuso dal locale o dal sistema.',
                    style: TextStyle(color: theme.colorScheme.onErrorContainer),
                  ),
                ),
              ),
            ),
          if (inProgress.isNotEmpty) ...[
            _Header('In corso (${inProgress.length})'),
            const TrackingStatusCard(),
            for (var i = 0; i < inProgress.length; i++)
              MineCard(
                delivery: inProgress[i],
                next: inProgress.length > 1 && inProgress[i].id == currentId,
                selected: selected == inProgress[i].id,
                onTap: () => onOpen(inProgress[i].id),
              ),
          ],
          if (mine.error != null && !mine.loaded) _ErrorLine(mine.error!),
          if (shift.status == ShiftStatus.loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator(semanticsLabel: 'Carico')),
            )
          else if (!shift.isOpen) ...[
            _Header('Libere'),
            Card(
              key: const Key('deliveries-shift-closed'),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Apri il turno per vedere le consegne', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 12),
                    FilledButton(
                      key: const Key('deliveries-go-shift'),
                      onPressed: () => GoRouter.of(context).go('/shift'),
                      child: const Text('Vai al turno'),
                    ),
                  ],
                ),
              ),
            ),
          ] else ...[
            _Header('Libere (${available.items.length})'),
            if (available.error != null)
              _ErrorLine(available.error!, onRetry: ref.read(availableControllerProvider.notifier).refresh),
            if (available.loaded && available.items.isEmpty && available.error == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Nessuna consegna libera adesso. Ti avviso appena ne arriva una.',
                  key: Key('deliveries-empty'),
                ),
              ),
            if (!available.loaded && available.error == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator(semanticsLabel: 'Carico le consegne')),
              ),
            for (final d in available.items)
              AvailableCard(delivery: d, now: now, enabled: actions.busyId == null, onTap: () => onClaim(d)),
          ],
          if (finished.isNotEmpty) ...[
            const SizedBox(height: 8),
            Theme(
              data: theme.copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                key: const Key('finished-section'),
                tilePadding: EdgeInsets.zero,
                title: Text('Concluse (${finished.length})', style: theme.textTheme.titleMedium),
                children: [
                  for (final d in finished)
                    MineCard(delivery: d, selected: selected == d.id, onTap: () => onOpen(d.id)),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      child: Text(text, style: Theme.of(context).textTheme.titleLarge),
    ),
  );
}

class _ErrorLine extends StatelessWidget {
  const _ErrorLine(this.text, {this.onRetry});

  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text(
              text,
              key: const Key('deliveries-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ),
        if (onRetry != null)
          TextButton(key: const Key('deliveries-retry'), onPressed: onRetry, child: const Text('Riprova')),
      ],
    ),
  );
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({required this.kind, required this.onDismiss});

  final String kind;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = switch (kind) {
      'cancelled' => 'Una consegna è stata annullata dal locale: non portarla.',
      'released' => 'Una consegna è stata riassegnata dal locale: non portarla.',
      _ => null,
    };
    if (text == null) return const SizedBox.shrink();
    return Card(
      key: const Key('deliveries-notice'),
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(text, style: TextStyle(color: scheme.onErrorContainer, fontSize: 16)),
            ),
            TextButton(key: const Key('deliveries-notice-ok'), onPressed: onDismiss, child: const Text('Ho capito')),
          ],
        ),
      ),
    );
  }
}
