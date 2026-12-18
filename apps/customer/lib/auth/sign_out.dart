// Adattato da apps/admin/lib/auth/sign_out.dart (piano Fase 2, D1).
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../push/push_registrar.dart';
import 'auth_repository.dart';

/// Uscita dall'app: PRIMA si annulla il token push (l'RPC richiede ancora la sessione
/// dell'utente: piano §2, domanda 7), poi `signOut`. Restituisce false se `signOut` è
/// fallito (l'utente resta collegato: si riavvia la registrazione del suo token, best
/// effort, perché non resti senza notifiche). Non lancia mai.
Future<bool> signOutWithPushCleanup(Ref ref) async {
  final registrar = ref.read(pushRegistrarProvider);
  final repo = ref.read(authRepositoryProvider);
  final userId = repo.currentUserId;
  try {
    await registrar.unregister();
  } catch (e) {
    debugPrint('Token push: uscita senza annullamento (${e.runtimeType})');
  }
  try {
    await repo.signOut();
    return true;
  } catch (e) {
    debugPrint('Uscita non riuscita (${e.runtimeType})');
    if (userId != null) await registrar.start(userId);
    return false;
  }
}

/// Azione di uscita usabile dai widget (`ref.read(signOutProvider)()`).
final signOutProvider = Provider<Future<bool> Function()>((ref) => () => signOutWithPushCleanup(ref));
