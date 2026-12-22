// Messaggi in italiano semplice per il recupero e il cambio password. Mai il testo del server.
// Adattato da apps/rider/lib/auth/auth_errors.dart (decisions.md §38).
import 'auth_failure.dart';

const genericAuthMessage = 'Qualcosa non ha funzionato. Riprova tra poco.';
const networkAuthMessage =
    "Impossibile collegarsi al server. Controlla la connessione e l'ora del tablet.";

/// Risposta alla richiesta del codice, SEMPRE la stessa (non rivela se l'account esiste).
const passwordResetSentMessage = "Se l'email è registrata, ti abbiamo inviato un codice";

/// Messaggio italiano breve per un errore di codice o di salvataggio della password.
String describeAuthError(Object error) => switch (mapAuthError(error).kind) {
      AuthFailureKind.invalidCredentials => 'Credenziali non valide',
      AuthFailureKind.emailNotConfirmed =>
        'Questo account non è ancora attivo: chiedi al titolare',
      AuthFailureKind.emailAlreadyRegistered => genericAuthMessage,
      AuthFailureKind.invalidCode => 'Codice non valido o scaduto: chiedine uno nuovo',
      AuthFailureKind.tooManyAttempts => 'Troppi tentativi: riprova tra qualche minuto',
      AuthFailureKind.weakPassword =>
        'Password troppo debole: scegline una più lunga e meno comune',
      AuthFailureKind.samePassword => 'La nuova password deve essere diversa da quella attuale',
      AuthFailureKind.reauthenticationNeeded =>
        'Per sicurezza esci e accedi di nuovo, poi riprova a cambiare la password',
      AuthFailureKind.sessionExpired =>
        'La sessione è scaduta: esci e accedi di nuovo, poi riprova',
      AuthFailureKind.network => networkAuthMessage,
      AuthFailureKind.unknown => genericAuthMessage,
    };

/// Esito da mostrare dopo la richiesta del codice. Si distinguono solo la rete e i troppi
/// tentativi (non dicono nulla sull'esistenza dell'account); ogni altro esito, compreso
/// «utente non trovato», dà il messaggio neutro.
String describePasswordResetRequest(Object? error) {
  if (error == null) return passwordResetSentMessage;
  final kind = mapAuthError(error).kind;
  return switch (kind) {
    AuthFailureKind.network || AuthFailureKind.tooManyAttempts => describeAuthError(error),
    _ => passwordResetSentMessage,
  };
}

/// true se l'esito della richiesta va trattato come inviato (si passa al codice).
bool passwordResetRequestAccepted(Object? error) =>
    describePasswordResetRequest(error) == passwordResetSentMessage;
