import 'package:admin/auth/role_provider.dart';
import 'package:admin/orders/accept_order_dialog.dart';
import 'package:admin/orders/new_order_alert.dart';
import 'package:admin/orders/order_format.dart';
import 'package:admin/orders/order_models.dart';
import 'package:admin/orders/orders_page.dart';
import 'package:admin/orders/orders_repository.dart';
import 'package:admin/push/notification_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'orders_fakes.dart';

const lequile = LocationInfo(id: 'loc-1', name: 'Lequile', ordersEnabled: true, ordersSupported: true);
const lecce = LocationInfo(id: 'loc-2', name: 'Lecce', ordersEnabled: false, ordersSupported: false);
const maglie = LocationInfo(id: 'loc-3', name: 'Maglie', ordersEnabled: false, ordersSupported: true);

class PageHarness {
  PageHarness({
    FakeOrdersRepository? repo,
    FakeClock? clock,
    FakeAlertPlayer? player,
  })  : repo = repo ?? (FakeOrdersRepository()..locations = const [lequile, lecce, maglie]),
        clock = clock ?? FakeClock(DateTime(2026, 12, 8, 12, 0)),
        player = player ?? FakeAlertPlayer();

  final FakeOrdersRepository repo;
  final FakeClock clock;
  final FakeAlertPlayer player;
  final router = NotificationRouter();
  TimeOfDay? nextPicked;
  final List<TimeOfDay> pickerInitials = [];

  Future<void> pump(WidgetTester tester,
      {required Profile profile, Size size = const Size(900, 1800)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        ordersRepositoryProvider.overrideWithValue(repo),
        currentProfileProvider.overrideWithValue(AsyncValue.data(profile)),
        clockProvider.overrideWithValue(clock.call),
        alertPlayerProvider.overrideWithValue(player),
        notificationRouterProvider.overrideWithValue(router),
        timePickerProvider.overrideWithValue((context, initial) async {
          pickerInitials.add(initial);
          return nextPicked;
        }),
      ],
      child: const MaterialApp(home: Scaffold(body: OrdersPage())),
    ));
    await tester.pump();
  }

  Future<void> emit(WidgetTester tester, List<Order> orders, {int? generation}) async {
    repo.emit(orders, generation: generation);
    await tester.pump();
    await tester.pump();
  }
}

Finder card(String id) => find.byKey(ValueKey('order-$id'));

Finder button(String id, String label) => find.descendant(
      of: card(id),
      matching: find.ancestor(
          of: find.text(label), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)),
    );

bool enabled(WidgetTester tester, String id, String label) =>
    tester.widget<ButtonStyleButton>(button(id, label)).onPressed != null;

bool anyEnabled(WidgetTester tester, String id) => find
    .descendant(of: card(id), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton))
    .evaluate()
    .any((e) => (e.widget as ButtonStyleButton).onPressed != null);

List<String> visibleOrderIds(WidgetTester tester) {
  final cards = find.byWidgetPredicate(
      (w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('order-'));
  final list = cards.evaluate().toList()
    ..sort((a, b) {
      final pa = tester.getTopLeft(find.byWidget(a.widget));
      final pb = tester.getTopLeft(find.byWidget(b.widget));
      return pa.dy != pb.dy ? pa.dy.compareTo(pb.dy) : pa.dx.compareTo(pb.dx);
    });
  return [for (final e in list) (e.widget.key as ValueKey<String>).value.substring(6)];
}
