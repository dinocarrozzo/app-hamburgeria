import 'dart:async';

import 'package:admin/orders/order_models.dart';
import 'package:admin/orders/orders_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'orders_fakes.dart';

PostgrestException pg(String code) => PostgrestException(message: code, code: 'P0001');

/// Fetch controllabile: ogni chiamata restituisce un Completer in coda.
class _Fetches {
  final List<Completer<List<Order>>> pending = [];
  Future<List<Order>> call() {
    final c = Completer<List<Order>>();
    pending.add(c);
    return c.future;
  }
}

void main() {
  group('describeOrderError', () {
    const expected = {
      'not_authenticated': 'Sessione scaduta: accedi di nuovo',
      'order_not_found': 'Ordine non trovato',
      'location_not_found': 'Sede non trovata',
      'forbidden': 'Operazione non consentita',
      'invalid_transition': 'L\'ordine è già stato aggiornato: controlla lo stato',
      'promised_time_required': 'Indica un orario',
      'invalid_time': 'L\'orario deve essere futuro',
      'orders_not_supported': 'Questa sede non gestisce ordini online',
      'invalid_request': 'Richiesta non valida',
    };

    test('ogni codice ha il suo messaggio', () {
      expected.forEach((code, msg) => expect(describeOrderError(pg(code)), msg, reason: code));
    });

    test('codici sconosciuti e altri errori -> messaggio generico, mai testo grezzo', () {
      const generic = 'Operazione non riuscita. Riprova.';
      expect(describeOrderError(pg('duplicate key value violates unique constraint')), generic);
      expect(describeOrderError(Exception('SocketException: rete giù')), generic);
      expect(describeOrderError(StateError('x')), generic);
      expect(describeOrderError(PostgrestException(message: ' forbidden ')),
          'Operazione non consentita');
    });
  });

  test('ordersRepositoryProvider va sovrascritto', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(() => c.read(ordersRepositoryProvider), throwsA(anything));
  });

  test('SupabaseOrdersRepository implementa OrdersRepository (solo tipo)', () {
    // Nessuna rete: verifica di tipo a compilazione.
    OrdersRepository Function(SupabaseClient) make = SupabaseOrdersRepository.new;
    expect(make, isNotNull);
  });

  group('OrdersFeed', () {
    testWidgets('ogni emissione porta la generazione del suo caricamento', (tester) async {
      final fetches = _Fetches();
      var counter = 100; // contatore condiviso (come nel repository)
      final feed = OrdersFeed(
          fetch: fetches.call, changes: const Stream.empty(), nextGeneration: () => ++counter);
      final got = <int>[];
      final sub = feed.stream.listen((s) => got.add(s.generation));
      await tester.pump();
      final g = feed.refresh();
      expect(g, 102);
      fetches.pending[0].complete(const []);
      await tester.pump();
      fetches.pending[1].complete(const []);
      await tester.pump();
      expect(got, [101, 102]);
      await sub.cancel();
      expect(feed.refresh(), isNull); // non attivo: nessun caricamento
    });

    final a = [buildOrder(id: 'a')];
    final b = [buildOrder(id: 'b')];

    testWidgets('primo caricamento all\'ascolto, refetch a ogni cambiamento', (tester) async {
      final fetches = _Fetches();
      final changes = StreamController<void>.broadcast();
      final feed = OrdersFeed(fetch: fetches.call, changes: changes.stream);
      final got = <List<String>>[];
      final sub = feed.stream.listen((l) => got.add(l.orders.map((o) => o.id).toList()));
      await tester.pump();
      expect(fetches.pending, hasLength(1));
      fetches.pending[0].complete(a);
      await tester.pump();
      expect(got, [
        ['a']
      ]);
      changes.add(null);
      await tester.pump();
      expect(fetches.pending, hasLength(2));
      fetches.pending[1].complete(b);
      await tester.pump();
      expect(got.last, ['b']);
      await sub.cancel();
      expect(changes.hasListener, isFalse);
    });

    testWidgets('polling di riserva ogni 30 s e niente dopo la cancellazione', (tester) async {
      final fetches = _Fetches();
      final feed = OrdersFeed(fetch: fetches.call, changes: const Stream.empty());
      final sub = feed.stream.listen((_) {});
      await tester.pump();
      fetches.pending[0].complete(a);
      await tester.pump(const Duration(seconds: 29));
      expect(fetches.pending, hasLength(1));
      await tester.pump(const Duration(seconds: 1));
      expect(fetches.pending, hasLength(2));
      fetches.pending[1].complete(a);
      await tester.pump(const Duration(seconds: 30));
      expect(fetches.pending, hasLength(3));
      fetches.pending[2].complete(a);
      await sub.cancel();
      await tester.pump(const Duration(minutes: 5));
      expect(fetches.pending, hasLength(3));
    });

    testWidgets('risposta vecchia arrivata dopo una più recente viene scartata', (tester) async {
      final fetches = _Fetches();
      final feed = OrdersFeed(fetch: fetches.call, changes: const Stream.empty());
      final got = <List<String>>[];
      final sub = feed.stream.listen((l) => got.add(l.orders.map((o) => o.id).toList()));
      await tester.pump();
      feed.refresh();
      expect(fetches.pending, hasLength(2));
      fetches.pending[1].complete(b); // più recente prima
      await tester.pump();
      fetches.pending[0].complete(a); // vecchia: scartata
      await tester.pump();
      expect(got, [
        ['b']
      ]);
      await sub.cancel();
    });

    testWidgets('errori come errori dello stream; un errore vecchio è scartato', (tester) async {
      final fetches = _Fetches();
      final feed = OrdersFeed(fetch: fetches.call, changes: const Stream.empty());
      final errors = <Object>[];
      final got = <List<String>>[];
      final sub = feed.stream
          .listen((l) => got.add(l.orders.map((o) => o.id).toList()), onError: errors.add);
      await tester.pump();
      fetches.pending[0].completeError(Exception('rete'));
      await tester.pump();
      expect(errors, hasLength(1));
      // Lo stream continua: il polling recupera.
      await tester.pump(const Duration(seconds: 30));
      feed.refresh();
      fetches.pending[2].complete(a);
      await tester.pump();
      fetches.pending[1].completeError(Exception('vecchio'));
      await tester.pump();
      expect(errors, hasLength(1));
      expect(got, [
        ['a']
      ]);
      await sub.cancel();
    });
  });
}
