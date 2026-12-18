import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/session.dart';
import 'orders_models.dart';
import 'orders_repository.dart';

/// Elenco degli ordini del cliente con paginazione a cursore (`my_orders`, 0019): il
/// cursore è la coppia (`created_at` così come è arrivato, `id`) dell'ultima riga.
class OrdersListState {
  const OrdersListState({this.orders = const [], this.hasMore = false, this.loadingMore = false, this.moreError});

  final List<CustomerOrder> orders;
  final bool hasMore;
  final bool loadingMore;
  final Object? moreError;

  List<CustomerOrder> get open => [for (final o in orders) if (o.status.isOpen) o];
  List<CustomerOrder> get past => [for (final o in orders) if (!o.status.isOpen) o];

  OrdersListState copyWith({List<CustomerOrder>? orders, bool? hasMore, bool? loadingMore, Object? moreError}) =>
      OrdersListState(
        orders: orders ?? this.orders,
        hasMore: hasMore ?? this.hasMore,
        loadingMore: loadingMore ?? this.loadingMore,
        moreError: moreError,
      );
}

const ordersPageSize = 20;

class OrdersListController extends AsyncNotifier<OrdersListState> {
  @override
  Future<OrdersListState> build() async {
    final userId = await ref.watch(authUserIdProvider.future);
    if (userId == null) return const OrdersListState();
    final rows = await ref.read(ordersRepositoryProvider).myOrders(limit: ordersPageSize);
    return OrdersListState(orders: rows, hasMore: rows.length == ordersPageSize);
  }

  Future<void> loadMore() async {
    final current = state.value;
    if (current == null || !current.hasMore || current.loadingMore || current.orders.isEmpty) return;
    state = AsyncData(current.copyWith(loadingMore: true));
    final last = current.orders.last;
    try {
      final rows = await ref
          .read(ordersRepositoryProvider)
          .myOrders(limit: ordersPageSize, before: last.createdAtRaw, beforeId: last.id);
      final seen = {for (final o in current.orders) o.id};
      state = AsyncData(current.copyWith(
        orders: [...current.orders, for (final o in rows) if (!seen.contains(o.id)) o],
        hasMore: rows.length == ordersPageSize,
        loadingMore: false,
      ));
    } catch (e) {
      state = AsyncData(current.copyWith(loadingMore: false, moreError: e));
    }
  }
}

final ordersListProvider =
    AsyncNotifierProvider<OrdersListController, OrdersListState>(OrdersListController.new, retry: (_, _) => null);
