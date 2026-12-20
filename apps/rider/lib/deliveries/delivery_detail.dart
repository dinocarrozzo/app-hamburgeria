import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/link_opener.dart';
import '../core/maps_link.dart';
import '../core/money.dart';
import '../core/rome_time.dart';
import '../core/visibility.dart';
import '../tracking/tracking_controller.dart';
import '../tracking/tracking_status_card.dart';
import 'complete_sheet.dart';
import 'deliveries_controllers.dart';
import 'delivery_labels.dart';
import 'my_delivery_models.dart';

/// Dettaglio di una delle mie consegne. I dati del cliente (telefono, note dell'indirizzo,
/// coordinate) ci sono SOLO per la consegna in corso: per le altre il server non li dà.
/// Per la consegna in corso: riquadro della posizione (solo per la consegna corrente),
/// «Segna come prossima» (con più consegne), «Chiama il cliente», «Apri in Google Maps»,
/// «Consegnata» (contanti o POS) e, in fondo, «Rilascia».
class DeliveryDetailView extends ConsumerStatefulWidget {
  const DeliveryDetailView({super.key, required this.orderId, this.onGone});

  final String orderId;

  /// Dopo un rilascio riuscito (la consegna non è più mia): torna all'elenco.
  final VoidCallback? onGone;

  @override
  ConsumerState<DeliveryDetailView> createState() => _DeliveryDetailViewState();
}

class _DeliveryDetailViewState extends ConsumerState<DeliveryDetailView> {
  String? _linkError;
  String? _copyHint;
  bool _releasing = false;
  String? _releaseError;

  Future<void> _call(String number) async {
    final uri = PhoneLink.uri(number);
    if (uri == null) return;
    final ok = await ref.read(linkOpenerProvider).open(uri);
    if (!mounted) return;
    setState(() => _linkError = ok ? null : 'Non riesco a fare la chiamata. Il numero è $number');
  }

  Future<void> _openMaps(MyDelivery d) async {
    final uri = mapsDirectionsUri(lat: d.destLat, lng: d.destLng, address: d.address);
    if (uri == null) return;
    final ok = await ref.read(linkOpenerProvider).open(uri);
    if (!mounted) return;
    setState(() => _linkError = ok ? null : 'Non riesco ad aprire Google Maps: copia l\'indirizzo');
  }

  Future<void> _copy(String text) async {
    await ref.read(linkOpenerProvider).copy(text);
    if (mounted) setState(() => _copyHint = 'Indirizzo copiato');
  }

  Future<void> _release(MyDelivery d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rilasciare la consegna?'),
        content: const Text('Tornerà a disposizione degli altri rider. Il cliente non riceve avvisi.'),
        actions: [
          TextButton(
            key: const Key('release-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('No, la tengo'),
          ),
          FilledButton(
            key: const Key('release-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Rilascia'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted || _releasing) return;
    setState(() {
      _releasing = true;
      _releaseError = null;
    });
    final outcome = await ref.read(deliveryActionsProvider.notifier).release(d);
    if (!mounted) return;
    setState(() {
      _releasing = false;
      _releaseError = outcome != null && !outcome.success ? outcome.message : null;
    });
    if (outcome != null && outcome.success) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(outcome.message ?? 'Consegna rilasciata')));
      widget.onGone?.call();
    } else if (outcome != null && outcome.gone) {
      // La consegna non è più in corso per altri motivi (annullata o chiusa dal locale): si dice
      // com'è andata e si torna all'elenco (m-4).
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(outcome.message ?? 'Questa consegna non è più in corso'), duration: const Duration(seconds: 6)),
      );
      widget.onGone?.call();
    }
  }

  Future<void> _complete(MyDelivery d) async {
    final result = await showCompleteSheet(context, d);
    if (!mounted || result == null || !result.done) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(result.message ?? 'Consegna registrata'), duration: const Duration(seconds: 6)),
    );
    widget.onGone?.call();
  }

  @override
  Widget build(BuildContext context) {
    final mine = ref.watch(mineControllerProvider);
    final currentId = ref.watch(currentDeliveryIdProvider);
    final busy = ref.watch(deliveryActionsProvider).busyId != null;
    final d = mine.byId(widget.orderId);
    final theme = Theme.of(context);
    if (d == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            mine.loaded ? 'Questa consegna non è più nella tua lista.' : 'Carico la consegna…',
            key: const Key('detail-missing'),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    final phoneUri = d.phone == null ? null : PhoneLink.uri(d.phone);
    final mapsUri = d.inProgress ? mapsDirectionsUri(lat: d.destLat, lng: d.destLng, address: d.address) : null;
    // Tutto costruito subito (non pigro): il dettaglio è corto e i pulsanti in fondo restano
    // raggiungibili anche dai lettori di schermo.
    return SingleChildScrollView(
      key: const Key('delivery-detail'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            statusLabel(d),
            key: const Key('detail-status'),
            style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary),
          ),
          Text(
            d.customerName.isEmpty ? 'Cliente' : d.customerName,
            key: const Key('detail-name'),
            style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text(d.address, key: const Key('detail-address'), style: theme.textTheme.titleLarge),
          if (d.addressNotes != null) ...[
            const SizedBox(height: 4),
            Text(
              'Citofono, scala, piano: ${d.addressNotes}',
              key: const Key('detail-notes'),
              style: theme.textTheme.titleMedium,
            ),
          ],
          const SizedBox(height: 12),
          if (d.inProgress && d.id == currentId) const TrackingStatusCard(),
          if (d.inProgress && currentId != null && d.id != currentId) ...[
            Text(
              'La posizione si condivide per la consegna «Prossima».',
              key: const Key('detail-not-next'),
              style: theme.textTheme.bodyLarge,
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 56,
              child: OutlinedButton.icon(
                key: const Key('detail-make-next'),
                icon: const Icon(Icons.flag_outlined),
                onPressed: () => ref.read(nextDeliveryChoiceProvider.notifier).choose(d.id),
                label: const Text('Segna come prossima', style: TextStyle(fontSize: 18)),
              ),
            ),
          ],
          const SizedBox(height: 8),
          if (d.inProgress && d.phone != null)
            phoneUri != null
                ? SizedBox(
                    height: 64,
                    child: FilledButton.icon(
                      key: const Key('detail-call'),
                      icon: const Icon(Icons.call),
                      onPressed: () => _call(d.phone!),
                      label: const Text('Chiama il cliente', style: TextStyle(fontSize: 18)),
                    ),
                  )
                : Text('Telefono non valido: ${d.phone}', key: const Key('detail-phone-invalid')),
          if (mapsUri != null) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 64,
              child: OutlinedButton.icon(
                key: const Key('detail-maps'),
                icon: const Icon(Icons.navigation),
                onPressed: () => _openMaps(d),
                label: const Text('Apri in Google Maps', style: TextStyle(fontSize: 18)),
              ),
            ),
          ],
          if (_linkError != null) ...[
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: Text(
                _linkError!,
                key: const Key('detail-link-error'),
                style: TextStyle(color: theme.colorScheme.error, fontSize: 16),
              ),
            ),
            if (d.inProgress)
              TextButton(key: const Key('detail-copy'), onPressed: () => _copy(d.address), child: const Text('Copia')),
          ],
          if (_copyHint != null) Text(_copyHint!, key: const Key('detail-copied')),
          if (d.inProgress) ...[
            const SizedBox(height: 16),
            SizedBox(
              height: 72,
              child: FilledButton.icon(
                key: const Key('detail-complete'),
                icon: const Icon(Icons.task_alt, size: 28),
                onPressed: busy ? null : () => _complete(d),
                label: const Text('Consegnata', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
          const Divider(height: 32),
          Text('Ordine', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          for (final item in d.items) _ItemLine(item),
          const Divider(height: 32),
          if (d.inProgress)
            Semantics(
              label: 'Da incassare ${euroSpeech(d.totalCents)}, contanti o POS',
              child: ExcludeSemantics(
                child: Text(
                  'Da incassare ${formatEuro(d.totalCents)} · contanti o POS',
                  key: const Key('detail-total'),
                  style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
            )
          else
            Text(
              d.status == DeliveryStatus.completato
                  ? 'Totale ${formatEuro(d.totalCents)} · ${paidWithLabel(d.paidWith)}'
                  : 'Totale ${formatEuro(d.totalCents)}',
              key: const Key('detail-total'),
              style: theme.textTheme.titleLarge,
            ),
          if (d.claimedAt != null) Text('Presa alle ${formatRomeHm(d.claimedAt!)}'),
          if (d.deliveredAt != null) Text('Consegnata alle ${formatRomeHm(d.deliveredAt!)}'),
          if (d.inProgress) ...[
            const SizedBox(height: 32),
            if (_releaseError != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  _releaseError!,
                  key: const Key('release-error'),
                  style: TextStyle(color: theme.colorScheme.error, fontSize: 16),
                ),
              ),
            OutlinedButton(
              key: const Key('detail-release'),
              onPressed: _releasing || busy ? null : () => _release(d),
              child: Text(_releasing ? 'Rilascio…' : 'Rilascia la consegna'),
            ),
          ],
        ],
      ),
    );
  }
}

class _ItemLine extends StatelessWidget {
  const _ItemLine(this.item);

  final DeliveryItem item;

  @override
  Widget build(BuildContext context) {
    final lines = <String>[
      if (item.removedIngredients.isNotEmpty) 'SENZA ${item.removedIngredients.join(', ')}',
      if (item.addons.isNotEmpty) 'Con ${item.addons.join(', ')}',
      if (item.isReward) 'Premio fedeltà',
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${item.quantity} × ${item.productName}', style: Theme.of(context).textTheme.titleMedium),
          for (final l in lines) Text(l),
        ],
      ),
    );
  }
}

/// Pagina del dettaglio (telefono): barra con «indietro». Conta come schermata visibile (le
/// mie consegne si rileggono finché è aperta).
class DeliveryDetailScreen extends StatelessWidget {
  const DeliveryDetailScreen({super.key, required this.orderId, required this.onBack});

  final String orderId;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => ScreenVisibility(
    container: ProviderScope.containerOf(context, listen: false),
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Consegna'),
        leading: IconButton(
          key: const Key('detail-back'),
          tooltip: 'Indietro',
          icon: const Icon(Icons.arrow_back),
          onPressed: onBack,
        ),
      ),
      body: SafeArea(
        child: DeliveryDetailView(orderId: orderId, onGone: onBack),
      ),
    ),
  );
}
