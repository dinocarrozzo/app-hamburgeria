import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cart/cart_controller.dart' show pendingOrderStoreKey;
import '../core/key_value_store.dart';
import '../orders/orders_repository.dart';
import 'checkout_draft.dart';
import 'place_order_errors.dart';

sealed class SubmitResult {
  const SubmitResult();
}

class Placed extends SubmitResult {
  const Placed(this.orderId);

  final String orderId;
}

class Failed extends SubmitResult {
  const Failed(this.problem);

  final CheckoutProblem problem;
}

/// Non sappiamo se l'ordine è arrivato (rete persa, tempo scaduto, risposta strana): il
/// ritento usa la STESSA chiave e il server restituisce l'ordine già creato, se c'è.
class Unknown extends SubmitResult {
  const Unknown();
}

const unknownResultMessage = 'Non sappiamo se l\'ordine è arrivato. Tocca «Riprova»: non verrà inviato due volte.';

/// Chiave di idempotenza in sospeso con l'impronta dei dati a cui appartiene.
class PendingOrder {
  const PendingOrder(this.key, this.fingerprint);

  final String key;
  final String fingerprint;
}

/// UUID v4 casuale (generatore sicuro).
String randomUuidV4([Random? random]) {
  final r = random ?? Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// Invio dell'ordine con chiave di idempotenza (piano D3/D15): la chiave nasce al primo
/// invio, si salva sul telefono con l'impronta dei dati e si riusa a ogni ritento finché i
/// dati non cambiano; si cancella dopo l'ordine creato, con `idempotency_conflict` e quando
/// il carrello si svuota.
class OrderSubmitter {
  OrderSubmitter({
    required this.repository,
    required this.store,
    String Function()? newKey,
    this.timeout = const Duration(seconds: 20),
  }) : _newKey = newKey ?? randomUuidV4;

  final OrdersRepository repository;
  final KeyValueStore store;
  final String Function() _newKey;
  final Duration timeout;

  PendingOrder? pending() {
    try {
      final raw = store.getString(pendingOrderStoreKey);
      if (raw == null) return null;
      final m = jsonDecode(raw) as Map;
      return PendingOrder(m['key'] as String, m['fingerprint'] as String);
    } catch (_) {
      return null;
    }
  }

  Future<void> _write(PendingOrder p) async {
    try {
      await store.setString(pendingOrderStoreKey, jsonEncode({'key': p.key, 'fingerprint': p.fingerprint}));
    } catch (_) {
      // Resta comunque valida per questo tentativo.
    }
  }

  Future<void> clearPending() async {
    try {
      await store.remove(pendingOrderStoreKey);
    } catch (_) {}
  }

  /// Chiave per questi dati: quella in sospeso se l'impronta è la stessa, altrimenti nuova.
  Future<String> keyFor(CheckoutDraft draft) async {
    final fp = draft.fingerprint();
    final current = pending();
    if (current != null && current.fingerprint == fp) return current.key;
    final next = PendingOrder(_newKey(), fp);
    await _write(next);
    return next.key;
  }

  Future<SubmitResult> submit(CheckoutDraft draft) async {
    final key = await keyFor(draft);
    try {
      final id = await repository.placeOrder({'p_idempotency_key': key, ...draft.params()}).timeout(timeout);
      await clearPending();
      return Placed(id);
    } catch (e) {
      final problem = describePlaceOrderError(e, draft.cart);
      // Errore non riconosciuto (rete, tempo scaduto, risposta inattesa): l'ordine potrebbe
      // essere stato creato. Si tiene la chiave.
      if (problem.kind == CheckoutProblemKind.generic) return const Unknown();
      if (problem.kind == CheckoutProblemKind.idempotencyConflict) await clearPending();
      return Failed(problem);
    }
  }
}

/// Sostituibile nei test (generatore di chiavi, tempo massimo).
final orderSubmitterProvider = Provider<OrderSubmitter>(
  (ref) => OrderSubmitter(repository: ref.watch(ordersRepositoryProvider), store: ref.watch(keyValueStoreProvider)),
);
