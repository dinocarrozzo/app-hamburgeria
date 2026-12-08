import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../push/push_registrar.dart';
import 'role_provider.dart';

/// Uscita in-app: PRIMA si annulla il token push (l'RPC richiede ancora la
/// sessione dell'utente), poi `signOut`. Tutto limitato e senza eccezioni.
/// Se `signOut` fallisce l'utente resta connesso: si riavvia la registrazione
/// push del suo profilo (best effort) perché non resti senza token.
Future<void> signOutWithPushCleanup(WidgetRef ref, {Profile? profile}) async {
  final registrar = ref.read(pushRegistrarProvider);
  final repo = ref.read(authRepositoryProvider);
  try {
    await registrar.unregister();
  } catch (e) {
    debugPrint('Token push: uscita senza annullamento (${e.runtimeType})');
  }
  try {
    await repo.signOut();
  } catch (e) {
    debugPrint('Uscita non riuscita (${e.runtimeType})');
    if (profile != null && profile.role != AppRole.customer) {
      await registrar.start(profile);
    }
  }
}
