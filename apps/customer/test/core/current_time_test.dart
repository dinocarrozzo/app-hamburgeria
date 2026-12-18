// Ora dell'interfaccia (aperto/chiuso): si aggiorna all'inizio di ogni minuto e al ritorno
// in primo piano.
import 'package:customer/core/current_time.dart';
import 'package:customer/core/rome_time.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('timer allineato al minuto successivo, poi ogni minuto', (t) async {
    var now = DateTime.utc(2026, 12, 16, 20, 0, 45);
    final c = ProviderContainer(overrides: [clockProvider.overrideWithValue(() => now)]);
    addTearDown(c.dispose);
    final seen = <DateTime>[];
    c.listen(currentTimeProvider, (_, v) => seen.add(v), fireImmediately: true);
    expect(seen.single, now);
    now = DateTime.utc(2026, 12, 16, 20, 1, 0);
    await t.pump(const Duration(seconds: 14));
    expect(seen, hasLength(1), reason: 'non prima dell\'inizio del minuto');
    await t.pump(const Duration(seconds: 1));
    expect(seen.last, now);
    now = DateTime.utc(2026, 12, 16, 20, 2, 0);
    await t.pump(const Duration(seconds: 60));
    expect(seen.last, now);
  });

  testWidgets('ritorno in primo piano: rilegge subito l\'orologio', (t) async {
    var now = DateTime.utc(2026, 12, 16, 20, 0, 10);
    final c = ProviderContainer(overrides: [clockProvider.overrideWithValue(() => now)]);
    addTearDown(c.dispose);
    final seen = <DateTime>[];
    c.listen(currentTimeProvider, (_, v) => seen.add(v), fireImmediately: true);
    now = DateTime.utc(2026, 12, 16, 23, 30, 10);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(seen, hasLength(1));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(seen.last, now);
    c.dispose();
    await t.pump(const Duration(minutes: 2));
  });
}
