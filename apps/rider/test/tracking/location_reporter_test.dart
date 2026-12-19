// LocationReporter con orologio e GPS finti (piano Fase 3, D5): nessuna posizione reale.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rider/tracking/location_reporter.dart';
import 'package:rider/tracking/position_source.dart';

import '../support/delivery_fakes.dart';
import '../support/position_fakes.dart';

class Rig {
  Rig(this.async) {
    reporter = LocationReporter(
      source: source,
      backend: backend,
      clock: now,
      onStatus: statuses.add,
      onServerStop: serverStops.add,
      log: logs.add,
    );
  }

  final FakeAsync async;
  final source = FakePositionSource();
  final backend = FakeLocationBackend();
  final statuses = <ReporterStatus>[];
  final serverStops = <String>[];
  final logs = <String>[];
  late final LocationReporter reporter;

  DateTime now() => t0.add(async.elapsed);

  /// Una posizione fresca adesso (spostata di [meters] dal punto di partenza).
  void fresh([double meters = 0]) {
    source.emit(movedFix(now(), meters));
    async.flushMicrotasks();
  }

  void wait(int seconds) => async.elapse(Duration(seconds: seconds));
}

void run(void Function(Rig rig) body) => fakeAsync((async) {
  final rig = Rig(async);
  body(rig);
  unawaited(rig.reporter.stop());
  async.flushMicrotasks();
});

void main() {
  group('nessun invio senza consegna corrente', () {
    test('senza start nessun flusso è aperto e nulla parte', () => run((r) {
      r.fresh();
      r.wait(60);
      r.fresh(100);
      expect(r.source.listens, 0);
      expect(r.source.active, isFalse);
      expect(r.backend.pushes, isEmpty);
      expect(r.reporter.running, isFalse);
    }));

    test('dopo stop: flusso chiuso, nessun invio, memoria vuota', () => run((r) {
      r.reporter.start('o1');
      r.fresh();
      expect(r.backend.orderIds, ['o1']);
      unawaited(r.reporter.stop());
      r.async.flushMicrotasks();
      expect(r.source.active, isFalse);
      expect(r.source.cancels, 1);
      r.fresh(500);
      r.wait(60);
      expect(r.backend.pushes, hasLength(1));
      expect(r.reporter.status.phase, ReporterPhase.off);
      expect(r.reporter.target, isNull);
    }));
  });

  group('solo la consegna corrente', () {
    test('ogni invio porta l\'ordine corrente', () => run((r) {
      r.reporter.start('o1');
      r.fresh();
      r.wait(31);
      r.fresh();
      expect(r.backend.orderIds, ['o1', 'o1']);
    }));

    test('cambio di consegna («Segna come prossima»): da subito solo il nuovo ordine, stesso servizio', () => run((r) {
      r.reporter.start('o1');
      r.fresh();
      r.reporter.start('o2');
      r.fresh(1); // nuovo ordine: si invia subito, senza aspettare i 5 s dell'altro
      r.wait(6);
      r.fresh(100);
      expect(r.backend.orderIds, ['o1', 'o2', 'o2']);
      expect(r.source.listens, 1, reason: 'il servizio in primo piano non si riavvia');
    }));

    test('un invio in volo per il vecchio ordine non vale per il nuovo', () => run((r) {
      r.backend.gate = Completer<void>();
      r.reporter.start('o1');
      r.fresh();
      r.reporter.start('o2');
      r.backend.gate!.complete();
      r.backend.gate = null;
      r.async.flushMicrotasks();
      expect(r.reporter.status.phase, ReporterPhase.waitingFix, reason: 'nessun «inviata» per o1');
      r.fresh(1);
      expect(r.backend.orderIds, ['o1', 'o2']);
    }));
  });

  group('frequenza: al massimo ogni 5 s, ogni 30 s da fermo', () {
    test('in movimento: mai due invii a meno di 5 s', () => run((r) {
      r.reporter.start('o1');
      for (var i = 0; i < 20; i++) {
        r.fresh(i * 50.0); // 50 m al secondo
        r.wait(1);
      }
      // 0, 5, 10, 15 s
      expect(r.backend.pushes, hasLength(4));
      final times = [for (final p in r.backend.pushes) p.$2.at];
      for (var i = 1; i < times.length; i++) {
        expect(times[i].difference(times[i - 1]), greaterThanOrEqualTo(const Duration(seconds: 5)));
      }
    }));

    test('da fermo: solo il battito ogni 30 s', () => run((r) {
      r.reporter.start('o1');
      for (var i = 0; i <= 65; i += 5) {
        r.fresh(2); // spostamenti di pochi metri (rumore del GPS)
        r.wait(5);
      }
      // 0, 30, 60 s
      expect(r.backend.pushes, hasLength(3));
    }));

    test('spostamento ≥ 15 m dopo 5 s: si invia senza aspettare il battito', () => run((r) {
      r.reporter.start('o1');
      r.fresh();
      r.wait(6);
      r.fresh(10);
      expect(r.backend.pushes, hasLength(1), reason: '10 m: non basta');
      r.wait(1);
      r.fresh(30);
      expect(r.backend.pushes, hasLength(2));
    }));
  });

  group('posizioni scartate (mai inviate)', () {
    test('più vecchia di 60 s (anche dal battito)', () => run((r) {
      r.reporter.start('o1');
      r.source.emit(fixAt(r.now().subtract(const Duration(seconds: 61))));
      r.async.flushMicrotasks();
      expect(r.backend.pushes, isEmpty);
      r.source.emit(fixAt(r.now().subtract(const Duration(seconds: 59))));
      r.async.flushMicrotasks();
      expect(r.backend.pushes, hasLength(1));
      // il battito non ripete mai una posizione vecchia: senza posizioni nuove, niente invii
      r.wait(120);
      expect(r.backend.pushes, hasLength(1));
    }));

    test('(0,0), imprecisa oltre 500 m, coordinate non valide', () => run((r) {
      r.reporter.start('o1');
      for (final f in [
        fixAt(r.now(), lat: 0, lng: 0),
        fixAt(r.now(), accuracy: 600),
        fixAt(r.now(), lat: double.nan),
        fixAt(r.now(), lat: 91),
        fixAt(r.now(), lng: -181),
      ]) {
        r.source.emit(f);
      }
      r.async.flushMicrotasks();
      expect(r.backend.pushes, isEmpty);
      r.source.emit(fixAt(r.now(), accuracy: 500));
      r.async.flushMicrotasks();
      expect(r.backend.pushes, hasLength(1));
    }));
  });

  group('nessuna coda', () {
    test('un solo invio in volo: le posizioni intermedie si saltano, niente arretrati', () => run((r) {
      r.backend.gate = Completer<void>();
      r.reporter.start('o1');
      r.fresh();
      for (var i = 1; i <= 6; i++) {
        r.wait(5);
        r.fresh(i * 100.0);
      }
      expect(r.backend.pushes, hasLength(1));
      r.backend.gate!.complete();
      r.backend.gate = null;
      r.async.flushMicrotasks();
      expect(r.backend.pushes, hasLength(1), reason: 'nessun recupero delle posizioni saltate');
      r.wait(5);
      r.fresh(900);
      expect(r.backend.pushes, hasLength(2));
    }));
  });

  group('errori del server', () {
    for (final code in ['not_in_delivery', 'not_in_shift', 'forbidden', 'order_not_found', 'not_authenticated']) {
      test('$code ferma tutto', () => run((r) {
        r.backend.error = rpcError(code);
        r.reporter.start('o1');
        r.fresh();
        expect(r.source.active, isFalse);
        expect(r.reporter.running, isFalse);
        expect(r.reporter.status.phase, ReporterPhase.stoppedByServer);
        expect(r.reporter.status.message, isNot(contains(code)));
        expect(r.serverStops, [code]);
        r.backend.error = null;
        r.wait(40);
        r.fresh(100);
        expect(r.backend.pushes, hasLength(1));
      }));
    }

    test('invalid_location: si scarta e si continua', () => run((r) {
      r.backend.error = rpcError('invalid_location');
      r.reporter.start('o1');
      r.fresh();
      expect(r.source.active, isTrue);
      r.backend.error = null;
      r.wait(5);
      r.fresh(100);
      expect(r.backend.pushes, hasLength(2));
      expect(r.reporter.status.phase, ReporterPhase.sending);
    }));

    test('rete assente: dopo 5 insuccessi avviso, tentativi ogni 30 s, poi si riprende', () => run((r) {
      r.backend.error = FakeSocketException();
      r.reporter.start('o1');
      for (var i = 0; i < 5; i++) {
        r.fresh(i * 100.0);
        r.wait(5);
      }
      expect(r.backend.pushes, hasLength(5));
      expect(r.reporter.status.phase, ReporterPhase.failing);
      expect(r.reporter.status.message, 'Posizione non inviata: controlla la connessione');
      expect(r.source.active, isTrue, reason: 'non si ferma');
      for (var i = 0; i < 5; i++) {
        r.fresh(1000 + i * 100.0); // 25…45 s: a meno di 30 s dall'ultimo tentativo (20 s)
        r.wait(5);
      }
      expect(r.backend.pushes, hasLength(5), reason: 'con la rete giù si prova solo ogni 30 s (batteria)');
      r.fresh(2000); // 50 s
      expect(r.backend.pushes, hasLength(6));
      r.backend.error = null;
      r.wait(30);
      r.fresh(5000);
      expect(r.reporter.status.phase, ReporterPhase.sending);
    }));
  });

  group('fine dal sistema o dal permesso', () {
    test('permesso tolto: flusso chiuso', () => run((r) {
      r.reporter.start('o1');
      r.source.fail(const PositionStreamError(LocationAccess.denied));
      r.async.flushMicrotasks();
      expect(r.reporter.running, isFalse);
      expect(r.source.active, isFalse);
      expect(r.reporter.status.phase, ReporterPhase.permissionLost);
    }));

    test('posizione spenta: flusso chiuso', () => run((r) {
      r.reporter.start('o1');
      r.source.fail(const PositionStreamError(LocationAccess.serviceOff));
      r.async.flushMicrotasks();
      expect(r.reporter.status.phase, ReporterPhase.serviceOff);
      expect(r.reporter.running, isFalse);
    }));

    test('flusso chiuso dal sistema: «tocca per riprendere», nessun invio dopo', () => run((r) {
      r.reporter.start('o1');
      unawaited(r.source.end());
      r.async.flushMicrotasks();
      expect(r.reporter.status.phase, ReporterPhase.systemStopped);
      expect(r.reporter.status.message, 'Condivisione ferma: tocca per riprendere');
      expect(r.reporter.running, isFalse);
    }));

    test('nessuna posizione dal GPS per 60 s: avviso', () => run((r) {
      r.reporter.start('o1');
      r.wait(70);
      expect(r.reporter.status.message, contains('GPS'));
    }));
  });

  group('privacy: mai coordinate nei log e nei messaggi', () {
    test('log e messaggi senza coordinate né dati del cliente', () => run((r) {
      r.reporter.start('o1');
      r.backend.error = FakeSocketException();
      for (var i = 0; i < 6; i++) {
        r.fresh(i * 100.0);
        r.wait(5);
      }
      r.backend.error = rpcError('invalid_location');
      r.wait(30);
      r.fresh(2000);
      r.backend.error = rpcError('not_in_delivery');
      r.wait(30);
      r.fresh(3000);
      final texts = [...r.logs, for (final s in r.statuses) ?s.message];
      expect(texts, isNotEmpty);
      for (final t in texts) {
        expect(t, isNot(contains('40.3')), reason: t);
        expect(t, isNot(contains('18.1')), reason: t);
        expect(t, isNot(contains('Fix(')), reason: t);
      }
      expect(fixAt(t0).toString(), isNot(contains('40')));
    }));
  });
}
