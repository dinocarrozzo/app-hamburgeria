import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/load_errors.dart';
import '../core/rome_time.dart';
import '../widgets/price_text.dart';
import '../widgets/states.dart';
import 'order_status_text.dart';
import 'orders_list.dart';
import 'orders_models.dart';

/// Ordini del cliente (`/orders`, solo registrati): «In corso» e «Passati», «Carica altri».
class OrdersPage extends ConsumerWidget {
  const OrdersPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(ordersListProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('I miei ordini')),
      body: switch (list) {
        AsyncData(:final value) => RefreshIndicator(
            onRefresh: () => ref.refresh(ordersListProvider.future),
            child: _OrdersList(state: value),
          ),
        AsyncError(:final error) when !list.hasValue =>
          ErrorView(message: describeLoadError(error), onRetry: () => ref.invalidate(ordersListProvider)),
        _ when list.hasValue => _OrdersList(state: list.requireValue),
        _ => const LoadingView(label: 'Caricamento degli ordini'),
      },
    );
  }
}

class _OrdersList extends ConsumerWidget {
  const _OrdersList({required this.state});

  final OrdersListState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (state.orders.isEmpty) {
      return ListView(
        children: [
          const SizedBox(height: 48),
          const EmptyView(message: 'Non hai ancora fatto ordini.', icon: Icons.receipt_long, compact: true),
          Center(child: FilledButton(onPressed: () => context.go('/menu'), child: const Text('Guarda il menu'))),
        ],
      );
    }
    final theme = Theme.of(context);
    final now = ref.read(clockProvider)();
    Widget header(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Semantics(header: true, child: Text(text, style: theme.textTheme.titleMedium)),
        );
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        if (state.open.isNotEmpty) header('In corso'),
        for (final o in state.open) OrderSummaryTile(order: o, now: now),
        if (state.past.isNotEmpty) header('Passati'),
        for (final o in state.past) OrderSummaryTile(order: o, now: now),
        if (state.moreError != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(describeLoadError(state.moreError!), textAlign: TextAlign.center),
          ),
        if (state.hasMore)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: OutlinedButton(
                key: const Key('orders-load-more'),
                onPressed: state.loadingMore ? null : () => ref.read(ordersListProvider.notifier).loadMore(),
                child: Text(state.loadingMore ? 'Caricamento…' : 'Carica altri'),
              ),
            ),
          ),
      ],
    );
  }
}

class OrderSummaryTile extends StatelessWidget {
  const OrderSummaryTile({super.key, required this.order, required this.now});

  final CustomerOrder order;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final o = order;
    final kind = o.isDelivery ? 'Consegna' : 'Asporto';
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: ListTile(
        key: Key('order-${o.id}'),
        minVerticalPadding: 12,
        title: Text(orderStatusText(o.status, isDelivery: o.isDelivery, waitingForOpening: o.waitingForOpening(now))),
        subtitle: Text('$kind a ${o.locationName} · ${formatRomeDate(o.createdAt)} alle ${formatRomeHm(o.createdAt)}\n'
            '${orderTimeText(o, now)}'),
        isThreeLine: true,
        trailing: PriceText(o.totalCents),
        onTap: () => context.push('/orders/${o.id}'),
      ),
    );
  }
}
