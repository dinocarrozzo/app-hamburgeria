// Adattato da apps/customer/lib/auth/sign_out.dart (piano Fase 3, D1 e B3).
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../push/foreground_alarm.dart';
import '../push/push_registrar.dart';
import '../tracking/tracking_controller.dart';
import 'auth_repository.dart';
import 'session.dart';

/// Uscita dall'app: PRIMA si annulla il token push (l'RPC richiede ancora la sessione del
/// rider), poi `signOut`. GoTrue cancella la sessione locale PRIMA della chiamata remota: se
/// `signOut` lancia ma non c'è più un utente, l'uscita è riuscita. Restituisce false solo se
/// l'utente resta davvero collegato (si riavvia la registrazione del suo token, best effort,
/// perché non resti senza notifiche). Azzera l'email in attesa di codice e l'allarme interno.
/// Vale anche per un account che non è un rider (pagina «non abilitato»): lì non c'è nessun
/// token registrato e l'annullamento non trova nulla da togliere. Non lancia mai.
///
/// Ferma per prima cosa la condivisione della posizione (Blocco D). Il Blocco E aggiunge qui il
/// blocco con una consegna in corso e la pulizia dei dati locali.
Future<bool> signOutWithPushCleanup(Ref ref) async {
  // Prima di tutto si ferma la condivisione della posizione (servizio in primo piano spento),
  // anche se poi l'uscita non riuscisse: si riprende con un tocco (decisions §34).
  try {
    await ref.read(trackingControllerProvider.notifier).stopAll();
  } catch (e) {
    debugPrint('Posizione: arresto all\'uscita non riuscito (${e.runtimeType})');
  }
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
    ref.read(foregroundAlarmProvider.notifier).reset();
    return true;
  } catch (e) {
    if (repo.currentUserId == null) {
      debugPrint('Uscita locale riuscita, chiamata remota fallita (${e.runtimeType})');
      ref.read(foregroundAlarmProvider.notifier).reset();
      return true;
    }
    debugPrint('Uscita non riuscita (${e.runtimeType})');
    if (userId != null) await registrar.start(userId);
    return false;
  }
}

/// Azione di uscita usabile dai widget (`ref.read(signOutProvider)()`).
final signOutProvider = Provider<Future<bool> Function()>((ref) => () => signOutWithPushCleanup(ref));
