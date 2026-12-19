import 'package:fake_async/fake_async.dart';

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rider/core/refresh_feed.dart';

void main() {
  RefreshFeed<int> make(
    Future<int> Function() fetch, {
    List<int>? data,
    List<Object>? errors,
    Duration interval = const Duration(seconds: 10),
  }) => RefreshFeed<int>(
    fetch: fetch,
    onData: (v) => (data ?? []).add(v),
    onError: (e) => (errors ?? []).add(e),
    interval: interval,
  );

  test('un caricamento alla volta: la richiesta in volo si accoda e ne scatta uno solo', () {
    fakeAsync((async) {
      final gate = Completer<int>();
      var calls = 0;
      final feed = make(() {
        calls++;
        return calls == 1 ? gate.future : Future.value(calls);
      });
      feed.trigger();
      feed.trigger();
      feed.trigger();
      async.flushMicrotasks();
      expect(calls, 1);
      gate.complete(1);
      async.flushMicrotasks();
      expect(calls, 2, reason: 'una sola rilettura per le tre richieste');
      feed.dispose();
    });
  });

  test('risposta vecchia scartata dopo invalidate', () {
    fakeAsync((async) {
      final first = Completer<int>();
      final data = <int>[];
      var calls = 0;
      final feed = make(() {
        calls++;
        return calls == 1 ? first.future : Future.value(99);
      }, data: data);
      feed.trigger();
      async.flushMicrotasks();
      feed.invalidate(); // un'azione nostra ha cambiato i dati
      first.complete(1); // la risposta partita prima arriva dopo
      async.flushMicrotasks();
      expect(data, [99], reason: 'il valore 1 è vecchio e non deve comparire');
      feed.dispose();
    });
  });

  test('ricarico di riserva solo da attivo; fermo da nascosto', () {
    fakeAsync((async) {
      var calls = 0;
      final feed = make(() async => ++calls);
      async.elapse(const Duration(seconds: 60));
      expect(calls, 0, reason: 'mai attivo: nessun caricamento');
      feed.active = true;
      async.flushMicrotasks();
      expect(calls, 1, reason: 'subito al diventare attivo');
      async.elapse(const Duration(seconds: 10));
      expect(calls, 2);
      feed.active = false;
      async.elapse(const Duration(seconds: 60));
      expect(calls, 2, reason: 'nascosto: nessun giro');
      feed.dispose();
    });
  });

  test('un segnale recente fa saltare il giro di riserva («solo se serve»)', () {
    fakeAsync((async) {
      var calls = 0;
      final feed = make(() async => ++calls);
      feed.active = true;
      async.elapse(const Duration(milliseconds: 100));
      expect(calls, 1);
      async.elapse(const Duration(seconds: 8)); // 8,1 s dal caricamento: giro delle 10 s
      feed.trigger(); // segnale a 8,1 s
      async.elapse(const Duration(milliseconds: 100));
      expect(calls, 2);
      async.elapse(const Duration(seconds: 2)); // giro di riserva a 10 s: il caricamento è di 2 s fa
      expect(calls, 2, reason: 'saltato');
      async.elapse(const Duration(seconds: 10));
      expect(calls, 3, reason: 'al giro successivo riparte');
      feed.dispose();
    });
  });

  test('errore: va a onError e i giri successivi continuano', () {
    fakeAsync((async) {
      final errors = <Object>[];
      final data = <int>[];
      var calls = 0;
      final feed = make(
        () async {
          calls++;
          if (calls == 1) throw StateError('rete');
          return calls;
        },
        errors: errors,
        data: data,
      );
      feed.active = true;
      async.elapse(const Duration(seconds: 10));
      expect(errors, hasLength(1));
      expect(data, [2]);
      feed.dispose();
    });
  });

  test('dopo dispose non succede più nulla', () {
    fakeAsync((async) {
      var calls = 0;
      final gate = Completer<int>();
      final data = <int>[];
      final feed = make(() {
        calls++;
        return gate.future;
      }, data: data);
      feed.active = true;
      async.flushMicrotasks();
      feed.dispose();
      gate.complete(5);
      async.elapse(const Duration(seconds: 60));
      expect(calls, 1);
      expect(data, isEmpty);
    });
  });
}
