import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../profile/profile_repository.dart';
import 'account_gate.dart';
import 'auth_repository.dart';

/// Id dell'utente collegato (null = ospite). Prima il valore attuale, poi solo i cambi
/// veri (un rinnovo del token non riemette nulla). Nessun retry automatico (Riverpod 3).
final authUserIdProvider = StreamProvider<String?>(
  (ref) async* {
    final repo = ref.watch(authRepositoryProvider);
    yield repo.currentUserId;
    yield* repo.userIdChanges();
  },
  retry: (_, _) => null,
);

/// Stato della sessione per il router.
final sessionStatusProvider = Provider<SessionStatus>((ref) {
  final id = ref.watch(authUserIdProvider);
  if (!id.hasValue) return SessionStatus.loading;
  return id.requireValue == null ? SessionStatus.guest : SessionStatus.signedIn;
});

/// Profilo dell'utente collegato; null per l'ospite. Dipende solo dall'id: un rinnovo del
/// token non lo ricarica.
final currentCustomerProvider = FutureProvider<CustomerProfile?>(
  (ref) async {
    final userId = await ref.watch(authUserIdProvider.future);
    if (userId == null) return null;
    return ref.watch(profileRepositoryProvider).load(userId);
  },
  retry: (_, _) => null,
);

/// Email in attesa del codice (registrazione o accesso con email non confermata): passa da
/// una schermata all'altra senza finire nell'indirizzo della pagina (cronologia del browser).
class PendingEmail extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? email) => state = email;
}

final pendingEmailProvider = NotifierProvider<PendingEmail, String?>(PendingEmail.new);
