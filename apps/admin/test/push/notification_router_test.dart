import 'package:admin/push/notification_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('openOrder emette l\'id a tutti gli ascoltatori (broadcast)', () async {
    final router = NotificationRouter();
    final a = <String>[];
    final b = <String>[];
    router.openOrderRequests.listen(a.add);
    router.openOrderRequests.listen(b.add);
    router.openOrder('o-1');
    router.openOrder('o-2');
    await Future<void>.delayed(Duration.zero);
    expect(a, ['o-1', 'o-2']);
    expect(b, ['o-1', 'o-2']);
    router.dispose();
  });

  test('senza ascoltatori non lancia; dopo dispose è un no-op', () {
    final router = NotificationRouter();
    router.openOrder('x');
    router.dispose();
    router.openOrder('y');
  });

  test('il provider espone un router unico', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(notificationRouterProvider), same(c.read(notificationRouterProvider)));
  });
}
