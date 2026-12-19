// Adattato da apps/customer/lib/auth/sign_out.dart (piano Fase 3, D1 e B3).
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../deliveries/deliveries_controllers.dart';
import '../deliveries/delivery_guard.dart';
import '../push/foreground_alarm.dart';
import '../push/push_registrar.dart';
import '../report/report_providers.dart';
import '../shift/shift_controller.dart';
import '../tracking/tracking_controller.dart';
import 'auth_repository.dart';
import 'rider_access.dart';
import 'session.dart';

/// Esito dell'uscita dall'app.
enum SignOutResult {
  /// Uscito (anche se la chiamata remota è fallita ma la sessione locale non c'è più).
  done,

  /// Una consegna è in corso: non si esce (decisions §35). Nessun effetto collaterale.
  blockedByDelivery,

  /// Non si riesce a sapere se c'è una consegna in corso (rete): per un rider abilitato non si esce.
  couldNotCheck,

  /// `signOut` non riuscito e l'utente è ancora collegato.
  failed,
}

/// Uscita dall'app, **bloccata con una consegna in corso** (si rilegge `my_deliveries()` dal
/// server: l'elenco in memoria può essere vecchio). Poi: si ferma la condivisione della posizione;
/// PRIMA si annulla il token push (l'RPC richiede ancora la sessione del rider), poi `signOut`.
/// GoTrue cancella la sessione locale PRIMA della chiamata remota: se `signOut` lancia ma non c'è
/// più un utente, l'uscita è riuscita. Se l'utente resta davvero collegato si riavvia la
/// registrazione del suo token (best effort, perché non resti senza notifiche). A uscita riuscita
/// si **puliscono i dati locali** (consegne, elenco libere, turno, report, «prossima», allarme):
/// niente nomi di clienti in memoria per il rider successivo. Un account che non è un rider
/// (pagina «non abilitato») non fa nessun controllo né chiamata rider. Non lancia mai.
Future<SignOutResult> signOutWithPushCleanup(Ref ref) async {
  final access = ref.read(riderAccessProvider);
  if (access.status != RiderAccessStatus.notRider) {
    final check = await checkDeliveryInProgress(ref);
    if (check == InProgressCheck.yes) return SignOutResult.blockedByDelivery;
    // Profilo non ancora letto o in errore: il rider non è confermato, non si resta intrappolati.
    if (check == InProgressCheck.unknown && access.isOk) return SignOutResult.couldNotCheck;
  }
  // Si ferma la condivisione della posizione (servizio in primo piano spento), anche se poi
  // l'uscita non riuscisse: si riprende con un tocco (decisions §34).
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
    _clearLocalData(ref);
    return SignOutResult.done;
  } catch (e) {
    if (repo.currentUserId == null) {
      debugPrint('Uscita locale riuscita, chiamata remota fallita (${e.runtimeType})');
      _clearLocalData(ref);
      return SignOutResult.done;
    }
    debugPrint('Uscita non riuscita (${e.runtimeType})');
    if (userId != null) await registrar.start(userId);
    return SignOutResult.failed;
  }
}

/// Dati locali dell'uscita: tutto ciò che l'app tiene in memoria su consegne e clienti. Sul disco
/// l'app non salva mai consegne, nomi o posizioni (solo le prese visione per utente: versione
/// dell'informativa, nessun dato personale).
void _clearLocalData(Ref ref) {
  ref.read(foregroundAlarmProvider.notifier).reset();
  ref.invalidate(mineControllerProvider);
  ref.invalidate(availableControllerProvider);
  ref.invalidate(shiftControllerProvider);
  ref.invalidate(nextDeliveryChoiceProvider);
  ref.invalidate(recentShiftsProvider);
  ref.invalidate(shiftReportProvider);
}

/// Azione di uscita usabile dai widget (`ref.read(signOutProvider)()`).
final signOutProvider = Provider<Future<SignOutResult> Function()>((ref) => () => signOutWithPushCleanup(ref));
