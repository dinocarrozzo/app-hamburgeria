import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../shift/shift_repository.dart' show rpcTimeout;
import 'available_models.dart';
import 'my_delivery_models.dart';

/// Consegne del rider, solo da RPC (piano D4, migrazioni 0011 e 0024).
///
/// Errori (codici nudi `P0001`): `available()` -> `not_in_shift`, `forbidden`, `not_authenticated`;
/// `claim` -> `already_claimed`, `invalid_transition`, `not_in_shift`, `order_not_found`,
/// `forbidden`, `not_authenticated`; `mine()` -> `not_authenticated`;
/// `release` -> `forbidden`, `invalid_transition`, `order_not_found`, `not_authenticated`;
/// `complete` -> `not_authenticated`, `order_not_found`, `forbidden`, `invalid_payment`,
/// `invalid_transition` (in quest'ordine, migrazione 0011).
abstract class DeliveriesRepository {
  Future<List<AvailableDelivery>> available();
  Future<List<MyDelivery>> mine();
  Future<void> claim(String orderId);
  Future<void> release(String orderId);

  /// «Consegnata»: [paidWith] è `cash` o `pos` (nessun importo: il server usa il totale).
  Future<void> complete(String orderId, String paidWith);
}

class SupabaseDeliveriesRepository implements DeliveriesRepository {
  SupabaseDeliveriesRepository(this._client);

  final SupabaseClient _client;

  List<Map<String, dynamic>> _rows(Object? data) => [
    for (final r in (data as List? ?? const [])) Map<String, dynamic>.from(r as Map),
  ];

  @override
  Future<List<AvailableDelivery>> available() async {
    final data = await _client.rpc('available_deliveries').timeout(rpcTimeout);
    return _rows(data).map(AvailableDelivery.fromRow).toList();
  }

  @override
  Future<List<MyDelivery>> mine() async {
    final data = await _client.rpc('my_deliveries').timeout(rpcTimeout);
    return _rows(data).map(MyDelivery.fromRow).toList();
  }

  @override
  Future<void> claim(String orderId) async {
    await _client.rpc('claim_delivery', params: {'p_order_id': orderId}).timeout(rpcTimeout);
  }

  @override
  Future<void> release(String orderId) async {
    await _client.rpc('release_delivery', params: {'p_order_id': orderId}).timeout(rpcTimeout);
  }

  @override
  Future<void> complete(String orderId, String paidWith) async {
    await _client
        .rpc('complete_delivery', params: {'p_order_id': orderId, 'p_paid_with': paidWith})
        .timeout(rpcTimeout);
  }
}

/// Sovrascritto in `main.dart` (e nei test).
final deliveriesRepositoryProvider = Provider<DeliveriesRepository>(
  (ref) => throw UnimplementedError('deliveriesRepositoryProvider non sovrascritto'),
);

/// «Qualcosa è cambiato» da un canale in tempo reale (Realtime): solo un segnale, mai dati.
/// Con le regole attuali del server (0024 ha tolto al rider la lettura diretta di `orders`)
/// il rider non riceve eventi dalla tabella degli ordini: il segnale resta in attesa di una
/// tabella pubblicata e leggibile, e nel frattempo reggono gli avvisi push e il ricarico di
/// riserva (decisions §33).
abstract class DeliveriesSignal {
  /// Un evento per ogni cambiamento (e uno a ogni (ri)connessione, perché può essersi perso
  /// qualcosa). Ogni ascolto apre un canale, chiuso alla cancellazione.
  Stream<void> changes();
}

class SupabaseDeliveriesSignal implements DeliveriesSignal {
  SupabaseDeliveriesSignal(this._client);

  final SupabaseClient _client;
  int _seq = 0;

  @override
  Stream<void> changes() {
    RealtimeChannel? channel;
    late final StreamController<void> controller;
    controller = StreamController<void>.broadcast(
      onListen: () {
        channel = _client
            .channel('rider-deliveries-${_seq++}')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'orders',
              // Il contenuto non si legge mai: solo il segnale.
              callback: (_) => controller.add(null),
            )
            .subscribe((status, _) {
              if (status == RealtimeSubscribeStatus.subscribed) controller.add(null);
            });
      },
      onCancel: () {
        final c = channel;
        channel = null;
        if (c != null) _client.removeChannel(c);
      },
    );
    return controller.stream;
  }
}

final deliveriesSignalProvider = Provider<DeliveriesSignal>((ref) => const _NoSignal());

class _NoSignal implements DeliveriesSignal {
  const _NoSignal();

  @override
  Stream<void> changes() => const Stream.empty();
}
