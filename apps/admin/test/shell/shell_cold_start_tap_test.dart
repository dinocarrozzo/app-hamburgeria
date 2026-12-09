import 'package:admin/auth/role_provider.dart';
import 'package:admin/orders/new_order_alert.dart';
import 'package:admin/orders/order_format.dart';
import 'package:admin/orders/orders_page.dart';
import 'package:admin/orders/orders_repository.dart';
import 'package:admin/push/notification_router.dart';
import 'package:admin/push/push_registrar.dart';
import 'package:admin/shell/admin_shell.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../orders/orders_fakes.dart';
import '../orders/page_harness.dart' show lequile;
import '../support/fakes.dart';

void main() {
  testWidgets(
      'tap ad app chiusa, poi accesso: la shell (che si iscrive per prima) e la pagina Ordini '
      'ricevono entrambe la richiesta e l\'ordine si apre', (tester) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = NotificationRouter();
    final repo = FakeOrdersRepository()..locations = const [lequile];
    router.openOrder('n'); // prima dell'accesso: nessun ascoltatore
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
        pushBackendProvider.overrideWithValue(FakePushBackend()),
        notificationRouterProvider.overrideWithValue(router),
        ordersRepositoryProvider.overrideWithValue(repo),
        currentProfileProvider.overrideWithValue(const AsyncValue.data(staffProfile)),
        clockProvider.overrideWithValue(FakeClock(DateTime(2026, 12, 8, 12, 0)).call),
        alertPlayerProvider.overrideWithValue(FakeAlertPlayer()),
      ],
      child: MaterialApp(
        home: AdminShell(
          profile: staffProfile,
          pages: {AdminSection.orders: (_) => const OrdersPage()},
        ),
      ),
    ));
    await tester.pump();
    repo.emit([buildOrder(id: 'n')]);
    await tester.pumpAndSettle();
    expect(find.text('Accetta ordine'), findsOneWidget);
  });
}
