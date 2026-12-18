// Adattato da apps/admin/lib/auth/sign_out.dart (piano Fase 2, D1).
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cart/cart_controller.dart' show pendingOrderStoreKey;
import '../checkout/checkout_memory.dart' show checkoutMemoryKey;
import '../core/key_value_store.dart';
import '../push/push_registrar.dart';
import 'auth_repository.dart';
import 'session.dart';

/// Uscita dall'app: PRIMA si annulla il token push (l'RPC richiede ancora la sessione
/// dell'utente: piano §2, domanda 7), poi `signOut`. GoTrue cancella la sessione locale
/// PRIMA della chiamata remota: se `signOut` lancia ma non c'è più un utente, l'uscita è
/// riuscita (stato ospite, nessun ritentativo push). Restituisce false solo se l'utente
/// resta davvero collegato (si riavvia la registrazione del suo token, best effort, perché
/// non resti senza notifiche). Azzera l'email in attesa di codice. A uscita riuscita
/// cancella dal telefono l'ultimo indirizzo usato e la chiave dell'ordine in sospeso
/// (revisione D, MD1: su un telefono condiviso il cliente dopo non li trova); il carrello,
/// anonimo, resta. Non lancia mai.
Future<bool> signOutWithPushCleanup(Ref ref) async {
  final registrar = ref.read(pushRegistrarProvider);
  final repo = ref.read(authRepositoryProvider);
  final userId = repo.currentUserId;
  try {
    await registrar.unregister();
  } catch (e) {
    debugPrint('Token push: uscita senza annullamento (${e.runtimeType})');
  }
  ref.read(pendingEmailProvider.notifier).set(null);
  try {
    await repo.signOut();
    await _forgetCheckoutData(ref);
    return true;
  } catch (e) {
    if (repo.currentUserId == null) {
      debugPrint('Uscita locale riuscita, chiamata remota fallita (${e.runtimeType})');
      await _forgetCheckoutData(ref);
      return true;
    }
    debugPrint('Uscita non riuscita (${e.runtimeType})');
    if (userId != null) await registrar.start(userId);
    return false;
  }
}

Future<void> _forgetCheckoutData(Ref ref) async {
  final store = ref.read(keyValueStoreProvider);
  for (final key in [checkoutMemoryKey, pendingOrderStoreKey]) {
    try {
      await store.remove(key);
    } catch (_) {}
  }
}

/// Azione di uscita usabile dai widget (`ref.read(signOutProvider)()`).
final signOutProvider = Provider<Future<bool> Function()>((ref) => () => signOutWithPushCleanup(ref));
