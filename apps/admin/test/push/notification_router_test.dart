import 'dart:async';

import 'package:admin/push/notification_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Orologio finto per la scadenza delle richieste in attesa.
class _Clock {
  DateTime now = DateTime.utc(2026, 12, 9, 12);
  DateTime call() => now;
  void advance(Duration d) => now = now.add(d);
}

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  test('openOrder emette l\'id a tutti gli ascoltatori (broadcast)', () async {
    final router = NotificationRouter();
    final a = <String>[];
    final b = <String>[];
    router.openOrderRequests.listen(a.add);
    router.openOrderRequests.listen(b.add);
    router.openOrder('o-1');
    router.openOrder('o-2');
    await _flush();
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

  group('buffer finché nessuno ascolta (tap ad app chiusa o prima dell\'accesso)', () {
    late _Clock clock;
    late NotificationRouter router;
    setUp(() {
      clock = _Clock();
      router = NotificationRouter(clock: clock.call);
      addTearDown(router.dispose);
    });

    test('richiesta senza ascoltatori: consegnata al primo ascoltatore che arriva', () async {
      router.openOrder('o-1');
      final got = <String>[];
      router.openOrderRequests.listen(got.add);
      await _flush();
      expect(got, ['o-1']);
    });

    test('tutti gli ascoltatori che si iscrivono nello stesso passaggio ricevono la ripetizione',
        () async {
      // Al login la shell e la pagina Ordini si iscrivono nello stesso frame.
      router.openOrder('o-1');
      final a = <String>[];
      final b = <String>[];
      router.openOrderRequests.listen(a.add);
      router.openOrderRequests.listen(b.add);
      await _flush();
      expect(a, ['o-1']);
      expect(b, ['o-1']);
    });

    test('una volta consegnate non si ripetono a chi arriva dopo', () async {
      router.openOrder('o-1');
      final a = <String>[];
      router.openOrderRequests.listen(a.add);
      await _flush();
      final late_ = <String>[];
      router.openOrderRequests.listen(late_.add);
      await _flush();
      expect(a, ['o-1']);
      expect(late_, isEmpty);
    });

    test('dopo che tutti smettono di ascoltare, le nuove richieste tornano in attesa', () async {
      final first = router.openOrderRequests.listen((_) {});
      await _flush();
      await first.cancel();
      router.openOrder('o-2');
      final got = <String>[];
      router.openOrderRequests.listen(got.add);
      await _flush();
      expect(got, ['o-2']);
    });

    test('al massimo 5 in attesa: si tengono le più recenti, in ordine', () async {
      for (var i = 1; i <= 7; i++) {
        router.openOrder('o-$i');
      }
      final got = <String>[];
      router.openOrderRequests.listen(got.add);
      await _flush();
      expect(got, ['o-3', 'o-4', 'o-5', 'o-6', 'o-7']);
    });

    test('scadenza: oltre 2 minuti una richiesta in attesa si scarta', () async {
      router.openOrder('vecchia');
      clock.advance(const Duration(seconds: 30));
      router.openOrder('al-limite');
      clock.advance(const Duration(seconds: 90)); // vecchia: 120 s esatti
      router.openOrder('nuova');
      clock.advance(const Duration(milliseconds: 1)); // vecchia: 120,001 s; al-limite: 90,001 s
      final got = <String>[];
      router.openOrderRequests.listen(got.add);
      await _flush();
      expect(got, ['al-limite', 'nuova']);
    });

    test('esattamente 2 minuti: ancora consegnata', () async {
      router.openOrder('o-1');
      clock.advance(const Duration(minutes: 2));
      final got = <String>[];
      router.openOrderRequests.listen(got.add);
      await _flush();
      expect(got, ['o-1']);
    });

    test('la stessa richiesta ripetuta mentre è in attesa non si duplica', () async {
      router.openOrder('o-1');
      router.openOrder('o-2');
      router.openOrder('o-1');
      final got = <String>[];
      router.openOrderRequests.listen(got.add);
      await _flush();
      expect(got, ['o-2', 'o-1']);
    });

    test('con un ascoltatore presente niente buffer: consegna diretta', () async {
      final got = <String>[];
      router.openOrderRequests.listen(got.add);
      router.openOrder('o-1');
      await _flush();
      final late_ = <String>[];
      router.openOrderRequests.listen(late_.add);
      await _flush();
      expect(got, ['o-1']);
      expect(late_, isEmpty);
    });

    test('ascoltatore che se ne va prima della ripetizione: le richieste restano in attesa, '
        'con la scadenza originale', () async {
      router.openOrder('o-1');
      final sub = router.openOrderRequests.listen((_) => fail('non deve ricevere'));
      await sub.cancel(); // prima del microtask di ripetizione
      await _flush();
      clock.advance(const Duration(seconds: 119));
      final got = <String>[];
      router.openOrderRequests.listen(got.add);
      await _flush();
      expect(got, ['o-1']);
    });

    test('... e scadono comunque dopo 2 minuti dalla richiesta', () async {
      router.openOrder('o-1');
      final sub = router.openOrderRequests.listen((_) {});
      await sub.cancel();
      await _flush();
      clock.advance(const Duration(seconds: 121));
      final got = <String>[];
      router.openOrderRequests.listen(got.add);
      await _flush();
      expect(got, isEmpty);
    });

    test('dispose con richieste in attesa: nessun errore, nessuna consegna', () async {
      router.openOrder('o-1');
      router.dispose();
      final got = <String>[];
      final done = Completer<void>();
      router.openOrderRequests.listen(got.add, onDone: done.complete);
      await done.future;
      expect(got, isEmpty);
    });
  });
}
