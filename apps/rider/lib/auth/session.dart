// Adattato da apps/customer/lib/auth/session.dart (piano Fase 3, D1).
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'account_gate.dart';
import 'auth_repository.dart';

/// Id dell'utente collegato (null = nessuno). Prima il valore attuale, poi solo i cambi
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

/// Email in attesa del codice (primo accesso): passa da un passo all'altro senza finire
/// nell'indirizzo della pagina.
class PendingEmail extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? email) => state = email;
}

final pendingEmailProvider = NotifierProvider<PendingEmail, String?>(PendingEmail.new);
