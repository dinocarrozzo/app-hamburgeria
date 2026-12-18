import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../cart/cart_controller.dart' show pendingOrderStoreKey;
import '../core/key_value_store.dart';
import '../core/rome_time.dart' show clockProvider;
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

/// Non sappiamo se l'ordine è arrivato (rete persa, tempo scaduto, 5xx senza corpo, risposta
/// illeggibile): il ritento deve usare la STESSA chiave ([key]) e la STESSA bozza, e il server
/// restituisce l'ordine già creato, se c'è (revisione D, MJ1).
class Unknown extends SubmitResult {
  const Unknown(this.key);

  final String key;
}

const unknownResultMessage = 'Non sappiamo se l\'ordine è arrivato. Tocca «Riprova»: non verrà inviato due volte.';

/// Dopo quanto la chiave in sospeso non si riusa più per un ordine nuovo con gli stessi dati
/// (revisione D, MJ2): oltre, un ordine uguale è un ordine nuovo.
const pendingOrderTtl = Duration(minutes: 30);

/// Chiave di idempotenza in sospeso: un invio partito senza risposta certa. Sul telefono ci
/// sono solo la chiave, l'impronta (SHA-256, nessun dato personale) e l'ora di creazione.
class PendingOrder {
  const PendingOrder(this.key, this.fingerprint, this.createdAt);

  final String key;
  final String fingerprint;
  final DateTime createdAt;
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

/// L'errore lascia il dubbio che l'ordine sia stato creato? Solo se il server non ha dato una
/// risposta leggibile: rete, tempo scaduto, 5xx senza corpo. Un `PostgrestException` con un
/// codice (P0001, PGRST…, 22P02, 42883, …) è una risposta: la transazione è annullata
/// (revisione D, MD5).
bool isUncertainPlaceOrderError(Object e) {
  if (e is! PostgrestException) return true;
  final code = e.code?.trim() ?? '';
  return code.isEmpty || RegExp(r'^5\d\d$').hasMatch(code);
}

/// Invio dell'ordine con chiave di idempotenza (piano D3/D15): la chiave nasce al primo
/// invio e si salva sul telefono PRIMA della chiamata (se l'app muore a metà, resta); si
/// riusa per gli stessi dati entro [pendingOrderTtl]; si cancella con una risposta certa
/// (ordine creato o errore del server), con `idempotency_conflict`, quando il carrello si
/// svuota e all'uscita dall'account.
class OrderSubmitter {
  OrderSubmitter({
    required this.repository,
    required this.store,
    String Function()? newKey,
    DateTime Function()? clock,
    this.timeout = const Duration(seconds: 20),
  })  : _newKey = newKey ?? randomUuidV4,
        _clock = clock ?? DateTime.now;

  final OrdersRepository repository;
  final KeyValueStore store;
  final String Function() _newKey;
  final DateTime Function() _clock;
  final Duration timeout;

  /// Chiave in sospeso ancora valida (non scaduta), se c'è.
  PendingOrder? pending() {
    try {
      final raw = store.getString(pendingOrderStoreKey);
      if (raw == null) return null;
      final m = jsonDecode(raw) as Map;
      final created = DateTime.tryParse(m['created_at'] as String? ?? '');
      if (created == null) return null;
      final age = _clock().toUtc().difference(created);
      if (age.isNegative || age > pendingOrderTtl) return null;
      return PendingOrder(m['key'] as String, m['fingerprint'] as String, created);
    } catch (_) {
      return null;
    }
  }

  Future<void> _write(PendingOrder p) async {
    try {
      await store.setString(
        pendingOrderStoreKey,
        jsonEncode({'key': p.key, 'fingerprint': p.fingerprint, 'created_at': p.createdAt.toUtc().toIso8601String()}),
      );
    } catch (_) {
      // Resta comunque valida per questo tentativo.
    }
  }

  Future<void> clearPending() async {
    try {
      await store.remove(pendingOrderStoreKey);
    } catch (_) {}
  }

  /// Chiave per questi dati: quella in sospeso se l'impronta è la stessa e non è scaduta,
  /// altrimenti nuova.
  Future<String> keyFor(CheckoutDraft draft) async {
    final fp = draft.fingerprint();
    final current = pending();
    if (current != null && current.fingerprint == fp) return current.key;
    final next = PendingOrder(_newKey(), fp, _clock().toUtc());
    await _write(next);
    return next.key;
  }

  /// Invia [draft]. Con [retryKey] (dopo un [Unknown]) si rimanda con quella chiave, anche se
  /// sul telefono è scaduta: è lo stesso tentativo.
  Future<SubmitResult> submit(CheckoutDraft draft, {String? retryKey}) async {
    final key = retryKey ?? await keyFor(draft);
    try {
      final id = await repository.placeOrder({'p_idempotency_key': key, ...draft.params()}).timeout(timeout);
      await clearPending();
      return Placed(id);
    } catch (e) {
      // Nessuna risposta certa: l'ordine potrebbe essere stato creato. Si tiene la chiave.
      if (isUncertainPlaceOrderError(e)) return Unknown(key);
      // Risposta certa: nessun ordine creato con questa chiave, che non serve più.
      await clearPending();
      return Failed(describePlaceOrderError(e, draft.cart));
    }
  }
}

/// Sostituibile nei test (generatore di chiavi, tempo massimo).
final orderSubmitterProvider = Provider<OrderSubmitter>(
  (ref) => OrderSubmitter(
    repository: ref.watch(ordersRepositoryProvider),
    store: ref.watch(keyValueStoreProvider),
    clock: ref.watch(clockProvider),
  ),
);
