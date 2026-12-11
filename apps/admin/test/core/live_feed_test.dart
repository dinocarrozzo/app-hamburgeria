// fake_async è una dipendenza transitiva di flutter_test (nessuna nuova dipendenza).
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';

import 'package:admin/core/live_feed.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('carica all\'ascolto, a ogni segnale Realtime e col polling di riserva; si ferma alla cancellazione', () {
    fakeAsync((async) {
      var calls = 0;
      final changes = StreamController<void>.broadcast();
      final feed = LiveFeed<int>(
        fetch: () async => ++calls,
        changes: changes.stream,
        pollInterval: const Duration(seconds: 15),
      );
      final got = <int>[];
      final sub = feed.stream.listen(got.add);
      async.flushMicrotasks();
      expect(got, [1]);
      changes.add(null);
      async.flushMicrotasks();
      expect(got, [1, 2]);
      async.elapse(const Duration(seconds: 15));
      expect(got, [1, 2, 3]);
      sub.cancel();
      async.flushMicrotasks();
      changes.add(null);
      async.elapse(const Duration(seconds: 60));
      expect(calls, 3);
      expect(changes.hasListener, isFalse);
    });
  });

  test('una risposta vecchia arrivata dopo una nuova è scartata; gli errori passano e il flusso continua', () {
    fakeAsync((async) {
      final gates = <Completer<int>>[];
      final feed = LiveFeed<int>(
        fetch: () {
          final c = Completer<int>();
          gates.add(c);
          return c.future;
        },
        changes: const Stream.empty(),
      );
      final got = <Object>[];
      feed.stream.listen(got.add, onError: (Object e) => got.add('errore'));
      async.flushMicrotasks();
      feed.refresh();
      gates[1].complete(2);
      async.flushMicrotasks();
      gates[0].complete(1);
      async.flushMicrotasks();
      expect(got, [2]);
      feed.refresh();
      gates[2].completeError(StateError('x'));
      async.flushMicrotasks();
      feed.refresh();
      gates[3].complete(4);
      async.flushMicrotasks();
      expect(got, [2, 'errore', 4]);
    });
  });
}
