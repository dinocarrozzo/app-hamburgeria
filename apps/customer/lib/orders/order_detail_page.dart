import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/session.dart';
import '../cart/cart_page.dart' show optionsLine, removedLine;
import '../checkout/order_submitter.dart' show pendingOrderTtl;
import '../core/errors.dart';
import '../core/load_errors.dart';
import '../core/money.dart';
import '../core/rome_time.dart';
import '../loyalty/loyalty_repository.dart';
import '../menu/location_status.dart' show openingText, outsideHoursNote;
import '../push/push_open.dart';
import '../tracking/tracking_view.dart';
import '../widgets/price_text.dart';
import '../widgets/states.dart';
import 'order_refresh.dart';
import 'order_status_text.dart';
import 'orders_list.dart';
import 'orders_models.dart';
import 'orders_repository.dart';

/// Testo per un annullamento non riuscito (`cancel_order`, 0004).
String describeCancelError(Object e) => switch (rpcErrorCode(e)) {
      'forbidden' => "Il locale ha già preso in carico l'ordine: per annullarlo chiamalo",
      'invalid_transition' => "L'ordine è già concluso o annullato",
      'order_not_found' => 'Ordine non trovato',
      _ => isNetworkError(e) ? networkErrorMessage : genericErrorMessage,
    };

/// Dettaglio dell'ordine in tempo reale (`/orders/:id`): la Realtime di `orders` è solo
/// un segnale (si rilegge con `my_order`), più un polling di riserva mentre la schermata è
/// visibile e l'ordine è aperto. In `in_consegna` mostra il tracciamento del rider (Blocco E,
/// [TrackingView]), che si ferma quando lo stato letto qui cambia.
class OrderDetailPage extends ConsumerStatefulWidget {
  const OrderDetailPage({super.key, required this.orderId, this.justPlaced = false});

  final String orderId;
  final bool justPlaced;

  @override
  ConsumerState<OrderDetailPage> createState() => _OrderDetailPageState();
}

class _OrderDetailPageState extends ConsumerState<OrderDetailPage> with WidgetsBindingObserver {
  CustomerOrder? _order;
  Object? _error;
  bool _notFound = false;
  bool _cancelling = false;
  late final SerialRefresher _refresher = SerialRefresher(_load);
  StreamSubscription<void>? _changes;
  String? _changesUser;
  Timer? _poll;
  bool _appVisible = true;
  bool _routeVisible = true;

  bool get _visible => _appVisible && _routeVisible;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresher.trigger();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ticker = TickerMode.valuesOf(context).enabled;
    final route = ModalRoute.of(context)?.isCurrent ?? true;
    final visible = ticker && route;
    if (visible != _routeVisible) {
      _routeVisible = visible;
      _syncLive(refreshNow: visible);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = state == AppLifecycleState.resumed;
    if (visible == _appVisible) return;
    _appVisible = visible;
    _syncLive(refreshNow: visible);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refresher.dispose();
    _poll?.cancel();
    _changes?.cancel();
    super.dispose();
  }

  bool get _live => _visible && (_order?.status.isOpen ?? true) && !_notFound;

  /// Avvia o ferma Realtime e polling secondo visibilità e stato dell'ordine.
  void _syncLive({bool refreshNow = false}) {
    if (!_live) {
      _poll?.cancel();
      _poll = null;
      _changes?.cancel();
      _changes = null;
      _changesUser = null;
      return;
    }
    final interval = ref.read(orderPollIntervalProvider);
    _poll ??= Timer.periodic(interval, (_) => _refresher.trigger());
    final userId = ref.read(authUserIdProvider).value;
    if (userId != null && _changesUser != userId) {
      _changes?.cancel();
      _changesUser = userId;
      _changes = ref.read(ordersRepositoryProvider).changes(userId).listen((_) => _refresher.trigger());
    }
    if (refreshNow) _refresher.trigger();
  }

  Future<void> _load() async {
    try {
      final o = await ref.read(ordersRepositoryProvider).myOrder(widget.orderId);
      if (!mounted) return;
      final statusChanged = _order != null && _order!.status != o.status;
      setState(() {
        _order = o;
        _error = null;
      });
      if (statusChanged) ref.invalidate(ordersListProvider);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (rpcErrorCode(e) == 'order_not_found') _notFound = true;
        _error = e;
      });
    }
    if (mounted) _syncLive();
  }

  Future<void> _cancel() async {
    if (_cancelling) return;
    // Guardia PRIMA della finestra: due tocchi nello stesso frame ne aprono una sola (mn7).
    setState(() => _cancelling = true);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Annullare l'ordine?"),
        content: const Text("Il locale non l'ha ancora accettato. Se lo annulli non verrà preparato."),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('No, tienilo')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Sì, annulla')),
        ],
      ),
    );
    if (!mounted) return;
    if (ok != true) {
      setState(() => _cancelling = false);
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(ordersRepositoryProvider).cancel(widget.orderId);
      messenger.showSnackBar(const SnackBar(content: Text('Ordine annullato')));
      ref.invalidate(loyaltyBalanceProvider);
      ref.invalidate(loyaltyMovementsProvider);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(describeCancelError(e))));
    }
    if (!mounted) return;
    setState(() => _cancelling = false);
    ref.invalidate(ordersListProvider);
    await _refresher.trigger();
  }

  @override
  Widget build(BuildContext context) {
    // Notifica di questo ordine con l'app aperta: si rilegge subito (piano E2).
    ref.listen(orderPushSignalProvider, (_, next) {
      if (next != null && next.orderId == widget.orderId) unawaited(_refresher.trigger());
    });
    final o = _order;
    Widget body;
    if (o == null) {
      body = _notFound
          ? const EmptyView(message: 'Ordine non trovato', icon: Icons.search_off)
          : _error != null
              ? ErrorView(message: describeLoadError(_error!), onRetry: _refresher.trigger)
              : const LoadingView(label: "Caricamento dell'ordine");
    } else {
      body = RefreshIndicator(onRefresh: _refresher.trigger, child: _details(context, o));
    }
    return Scaffold(appBar: AppBar(title: const Text('Il tuo ordine')), body: body);
  }

  Widget _details(BuildContext context, CustomerOrder o) {
    final theme = Theme.of(context);
    final now = ref.read(clockProvider)();
    final hasPromised = o.promisedTime != null;
    final waitingForOpening = o.waitingForOpening(now);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (widget.justPlaced)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: _PlacedBanner(alreadyThere: _wasAlreadyThere(o, now), waitingForOpening: waitingForOpening),
          ),
        Semantics(
          liveRegion: true,
          child: Text(orderStatusText(o.status, isDelivery: o.isDelivery, waitingForOpening: waitingForOpening),
              key: const Key('order-status'), style: theme.textTheme.headlineSmall),
        ),
        const SizedBox(height: 8),
        Text(
          orderTimeText(o, now),
          key: const Key('order-time'),
          style: hasPromised ? theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold) : theme.textTheme.bodyLarge,
        ),
        if (waitingForOpening) ...[
          const SizedBox(height: 12),
          NoticeCard(key: const Key('outside-hours-note'), text: '$outsideHoursNote. ${openingText(o.opensAt!, now)}.'),
        ],
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text('Non riusciamo ad aggiornare: ${describeLoadError(_error!)}', key: const Key('order-stale')),
        ],
        if (o.status == OrderStatus.inConsegna && o.isDelivery) ...[
          const SizedBox(height: 16),
          TrackingView(key: ValueKey('tracking-${o.id}'), orderId: o.id),
        ],
        const SizedBox(height: 16),
        Text('${o.isDelivery ? 'Consegna a domicilio' : 'Asporto'} · ${o.locationName}'),
        Text('Inviato il ${formatRomeDate(o.createdAt)} alle ${formatRomeHm(o.createdAt)}'),
        if (o.isDelivery && o.address != null) ...[
          const SizedBox(height: 8),
          Text('Indirizzo: ${o.address}'),
          if (o.addressNotes != null) Text(o.addressNotes!),
        ],
        if (o.note != null) ...[const SizedBox(height: 8), Text('Note per la cucina: ${o.note}')],
        const Divider(height: 32),
        for (final i in o.items) _ItemRow(item: i),
        const Divider(height: 24),
        _Amount('Prodotti', o.subtotalCents),
        if (o.isDelivery) _Amount('Consegna', o.deliveryFeeCents),
        _Amount('Totale', o.totalCents, bold: true),
        const SizedBox(height: 8),
        Text(o.isDelivery
            ? 'Da pagare alla consegna, in contanti o con carta (POS).'
            : 'Da pagare al ritiro, in contanti o con carta (POS).'),
        if (o.status == OrderStatus.nuovo) ...[
          const SizedBox(height: 24),
          OutlinedButton(
            key: const Key('cancel-order'),
            onPressed: _cancelling ? null : _cancel,
            child: const Text('Annulla ordine'),
          ),
          const SizedBox(height: 4),
          const Text("Puoi annullarlo finché il locale non l'ha accettato."),
        ],
      ],
    );
  }
}

/// L'ordine restituito da `place_order` era già sul server prima di questo invio (stessa
/// chiave di un tentativo precedente): già lavorato dal locale o creato oltre la validità
/// della chiave in sospeso (revisione D, MJ2).
bool _wasAlreadyThere(CustomerOrder o, DateTime now) =>
    o.status != OrderStatus.nuovo || now.difference(o.createdAt) > pendingOrderTtl;

class _PlacedBanner extends StatelessWidget {
  const _PlacedBanner({required this.alreadyThere, required this.waitingForOpening});

  final bool alreadyThere;
  final bool waitingForOpening;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('order-placed'),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(12)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(alreadyThere ? 'Questo ordine era già arrivato' : 'Ordine inviato!',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(color: scheme.onSecondaryContainer)),
            const SizedBox(height: 4),
            Text(
                alreadyThere
                    ? "L'avevi già inviato prima e il locale l'ha ricevuto: non ne abbiamo creato un altro."
                    : waitingForOpening
                        ? "Ti avviseremo quando il locale lo conferma, dopo l'apertura."
                        : "Il locale deve ancora confermarlo: ti avviseremo con l'orario.",
                style: TextStyle(color: scheme.onSecondaryContainer)),
          ],
        ),
      ),
    );
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.item});

  final OrderItem item;

  @override
  Widget build(BuildContext context) {
    final withLine = optionsLine([for (final a in item.addons) a.name]);
    final withoutLine = removedLine(item.removedIngredients);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.isReward ? 'Premio: ${item.productName}' : '${item.quantity} × ${item.productName}'),
                if (withLine != null) Text(withLine),
                if (withoutLine != null) Text(withoutLine, style: const TextStyle(fontWeight: FontWeight.bold)),
              ],
            ),
          ),
          if (item.isReward) const Text('omaggio') else PriceText(item.totalCents),
        ],
      ),
    );
  }
}

class _Amount extends StatelessWidget {
  const _Amount(this.label, this.cents, {this.bold = false});

  final String label;
  final int cents;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final style = bold ? Theme.of(context).textTheme.titleMedium : null;
    return Row(children: [
      Expanded(child: Text(label, style: style)),
      Text(formatEuro(cents), style: style, semanticsLabel: euroSpeech(cents)),
    ]);
  }
}
