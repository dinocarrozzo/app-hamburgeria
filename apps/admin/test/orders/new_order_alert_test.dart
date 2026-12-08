import 'package:admin/orders/new_order_alert.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'orders_fakes.dart';

Future<void> pumpAlert(WidgetTester tester, AlertPlayer player, Set<String> ids) =>
    tester.pumpWidget(ProviderScope(
      overrides: [alertPlayerProvider.overrideWithValue(player)],
      child: MaterialApp(
        home: Scaffold(
          body: NewOrderAlert(newOrderIds: ids, child: const Text('contenuto')),
        ),
      ),
    ));

const banner = 'Attiva l\'audio per ricevere gli avvisi sonori';

void main() {
  testWidgets('nessun ordine nuovo: silenzio', (tester) async {
    final player = FakeAlertPlayer();
    await pumpAlert(tester, player, {});
    await tester.pump(const Duration(minutes: 1));
    expect(player.plays, 0);
  });

  testWidgets('suona subito e poi ogni 10 s finché resta un ordine nuovo', (tester) async {
    final player = FakeAlertPlayer();
    await pumpAlert(tester, player, {});
    await pumpAlert(tester, player, {'o-1'});
    await tester.pump();
    expect(player.plays, 1);
    await tester.pump(const Duration(seconds: 9));
    expect(player.plays, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(player.plays, 2);
    await tester.pump(const Duration(seconds: 10));
    expect(player.plays, 3);
  });

  testWidgets('un solo timer anche con emissioni ripetute', (tester) async {
    final player = FakeAlertPlayer();
    await pumpAlert(tester, player, {'o-1'});
    await tester.pump();
    expect(player.plays, 1);
    for (var i = 0; i < 5; i++) {
      await pumpAlert(tester, player, {'o-1'});
      await tester.pump(const Duration(seconds: 1));
    }
    expect(player.plays, 1);
    await tester.pump(const Duration(seconds: 5)); // 10 s dal primo suono
    expect(player.plays, 2);
    await tester.pump(const Duration(seconds: 10));
    expect(player.plays, 3);
  });

  testWidgets('un nuovo ordine in più suona subito e riparte da un solo timer', (tester) async {
    final player = FakeAlertPlayer();
    await pumpAlert(tester, player, {'o-1'});
    await tester.pump(const Duration(seconds: 4));
    expect(player.plays, 1);
    await pumpAlert(tester, player, {'o-1', 'o-2'});
    await tester.pump();
    expect(player.plays, 2);
    await tester.pump(const Duration(seconds: 10));
    expect(player.plays, 3);
    await tester.pump(const Duration(seconds: 10));
    expect(player.plays, 4);
  });

  testWidgets('si ferma quando non restano ordini nuovi', (tester) async {
    final player = FakeAlertPlayer();
    await pumpAlert(tester, player, {'o-1'});
    await tester.pump(const Duration(seconds: 10));
    expect(player.plays, 2);
    await pumpAlert(tester, player, {});
    await tester.pump(const Duration(minutes: 2));
    expect(player.plays, 2);
  });

  testWidgets('niente suoni dopo dispose', (tester) async {
    final player = FakeAlertPlayer();
    await pumpAlert(tester, player, {'o-1'});
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
    expect(player.plays, 1);
  });

  testWidgets('un lettore che fallisce non lancia e il timer continua', (tester) async {
    final player = FakeAlertPlayer()..throwOnPlay = true;
    await pumpAlert(tester, player, {'o-1'});
    await tester.pump(const Duration(seconds: 20));
    expect(player.plays, 3);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    final sync = SyncThrowingAlertPlayer();
    await pumpAlert(tester, sync, {});
    await pumpAlert(tester, sync, {'o-2'});
    await tester.pump(const Duration(seconds: 10));
    expect(sync.plays, 2);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Attiva audio'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('banner finché non c\'è un tocco; il tocco abilita l\'audio', (tester) async {
    final player = FakeAlertPlayer();
    await pumpAlert(tester, player, {});
    expect(find.text(banner), findsOneWidget);
    await pumpAlert(tester, player, {'o-1'});
    expect(find.text(banner), findsOneWidget);
    await tester.tap(find.text('Attiva audio'));
    await tester.pump();
    expect(player.enables, 1);
    expect(find.text(banner), findsNothing);
  });

  testWidgets('anche un tocco qualunque nasconde il banner', (tester) async {
    final player = FakeAlertPlayer();
    await pumpAlert(tester, player, {});
    await tester.tap(find.text('contenuto'));
    await tester.pump();
    expect(player.enables, 1);
    expect(find.text(banner), findsNothing);
  });
}
