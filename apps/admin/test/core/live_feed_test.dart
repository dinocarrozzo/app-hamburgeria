// fake_async è una dipendenza transitiva di flutter_test (nessuna nuova dipendenza).
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';

import 'package:admin/core/live_feed.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

/// Sorgente di segnali che conta le sottoscrizioni (ogni ascolto = un canale Realtime).
class Signals {
  final controller = StreamController<FeedSignal>.broadcast();
  int subscriptions = 0;

  Stream<FeedSignal> open() {
    subscriptions++;
    return controller.stream;
  }

  void add(FeedSignal s) => controller.add(s);
}

void main() {
  const cooldown = Duration(milliseconds: 2500);

  test('carica all\'ascolto, a ogni segnale Realtime e col polling di riserva; si ferma alla cancellazione', () {
    fakeAsync((async) {
      var calls = 0;
      final s = Signals();
      final feed = LiveFeed<int>(
        fetch: () async => ++calls,
        changes: s.open,
        pollInterval: const Duration(seconds: 15),
      );
      final got = <int>[];
      final sub = feed.stream.listen(got.add);
      async.flushMicrotasks();
      expect(got, [1]);
      async.elapse(cooldown);
      s.add(FeedSignal.full);
      async.flushMicrotasks();
      expect(got, [1, 2]);
      async.elapse(const Duration(seconds: 15));
      expect(got, [1, 2, 3]);
      sub.cancel();
      async.flushMicrotasks();
      s.add(FeedSignal.full);
      async.elapse(const Duration(seconds: 60));
      expect(calls, 3);
      expect(s.controller.hasListener, isFalse);
    });
  });

  test('raggruppa i segnali: 20 eventi in un secondo -> un solo caricamento in più, dopo la pausa minima', () {
    fakeAsync((async) {
      var calls = 0;
      final s = Signals();
      final feed = LiveFeed<int>(fetch: () async => ++calls, changes: s.open, minInterval: cooldown);
      final got = <int>[];
      feed.stream.listen(got.add);
      async.flushMicrotasks();
      expect(calls, 1);
      for (var i = 0; i < 20; i++) {
        s.add(FeedSignal.full);
        async.elapse(const Duration(milliseconds: 50));
      }
      expect(calls, 1, reason: 'nessun caricamento prima della pausa minima');
      async.elapse(cooldown);
      expect(calls, 2);
      async.elapse(const Duration(seconds: 10));
      expect(calls, 2, reason: 'nessun segnale nuovo: nessun caricamento');
      expect(got, [1, 2]);
    });
  });

  test('mai due caricamenti insieme: i segnali durante un caricamento lento ne producono uno solo dopo', () {
    fakeAsync((async) {
      final gates = <Completer<int>>[];
      final s = Signals();
      final feed = LiveFeed<int>(
        fetch: () {
          final c = Completer<int>();
          gates.add(c);
          return c.future;
        },
        changes: s.open,
        minInterval: cooldown,
      );
      final got = <int>[];
      feed.stream.listen(got.add);
      async.flushMicrotasks();
      expect(gates, hasLength(1));
      async.elapse(const Duration(seconds: 5));
      s.add(FeedSignal.full);
      s.add(FeedSignal.full);
      feed.refresh();
      async.elapse(const Duration(seconds: 5));
      expect(gates, hasLength(1), reason: 'il primo è ancora in corso');
      gates[0].complete(1);
      async.flushMicrotasks();
      expect(gates, hasLength(2), reason: 'uno solo, subito dopo (pausa minima già trascorsa)');
      gates[1].complete(2);
      async.elapse(const Duration(seconds: 5));
      expect(gates, hasLength(2));
      expect(got, [1, 2]);
    });
  });

  test('«Aggiorna» (refresh) non aspetta la pausa minima', () {
    fakeAsync((async) {
      var calls = 0;
      final feed = LiveFeed<int>(fetch: () async => ++calls, changes: Signals().open, minInterval: cooldown);
      feed.stream.listen((_) {});
      async.flushMicrotasks();
      feed.refresh();
      async.flushMicrotasks();
      expect(calls, 2);
    });
  });

  test('pagina nascosta: niente caricamenti né canale; tornando visibile si ricarica e si riascolta', () {
    fakeAsync((async) {
      var calls = 0;
      final s = Signals();
      final feed = LiveFeed<int>(
        fetch: () async => ++calls,
        changes: s.open,
        pollInterval: const Duration(seconds: 15),
        minInterval: cooldown,
      );
      feed.stream.listen((_) {});
      async.flushMicrotasks();
      expect((calls, s.subscriptions), (1, 1));
      feed.visible = false;
      async.flushMicrotasks();
      expect(s.controller.hasListener, isFalse, reason: 'canale chiuso a pagina nascosta');
      feed.refresh();
      async.elapse(const Duration(minutes: 5));
      expect(calls, 1, reason: 'né polling né «Aggiorna» a pagina nascosta');
      feed.visible = true;
      async.flushMicrotasks();
      expect((calls, s.subscriptions), (2, 2));
      async.elapse(const Duration(seconds: 15));
      expect(calls, 3, reason: 'il polling riparte');
    });
  });

  test('segnale parziale: aggiorna con patch sull\'ultimo valore; uno completo in attesa prevale', () {
    fakeAsync((async) {
      var fulls = 0;
      final patched = <int>[];
      final s = Signals();
      final feed = LiveFeed<int>(
        fetch: () async => (++fulls) * 100,
        patch: (current) async {
          patched.add(current);
          return current + 1;
        },
        changes: s.open,
        minInterval: cooldown,
      );
      final got = <int>[];
      feed.stream.listen(got.add);
      async.flushMicrotasks();
      async.elapse(cooldown);
      s.add(FeedSignal.partial);
      async.flushMicrotasks();
      expect(fulls, 1);
      expect(patched, [100]);
      // tre segnali durante la pausa minima: diventano un solo caricamento completo
      s.add(FeedSignal.partial);
      s.add(FeedSignal.full);
      s.add(FeedSignal.partial);
      async.elapse(cooldown);
      expect(fulls, 2);
      expect(patched, [100]);
      expect(got, [100, 101, 200]);
    });
  });

  test('errori: passano allo stream e il flusso continua; un patch fallito chiede un caricamento completo', () {
    fakeAsync((async) {
      var n = 0;
      final s = Signals();
      final feed = LiveFeed<int>(
        fetch: () async {
          n++;
          if (n == 2) throw StateError('x');
          return n;
        },
        patch: (c) async => throw StateError('patch'),
        changes: s.open,
        minInterval: cooldown,
      );
      final got = <Object>[];
      feed.stream.listen(got.add, onError: (Object e) => got.add('errore'));
      async.flushMicrotasks();
      feed.refresh();
      async.flushMicrotasks();
      expect(got, [1, 'errore']);
      async.elapse(cooldown);
      s.add(FeedSignal.partial);
      async.flushMicrotasks();
      expect(got, [1, 'errore', 3], reason: 'dopo un errore non c\'è un valore da correggere: il parziale diventa completo');
      s.add(FeedSignal.partial);
      async.elapse(cooldown * 2);
      expect(got, [1, 'errore', 3, 4], reason: 'patch fallito -> caricamento completo, nessun errore mostrato');
    });
  });
}
