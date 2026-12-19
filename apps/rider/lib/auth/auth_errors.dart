// Adattato da apps/customer/lib/auth/auth_errors.dart (piano Fase 3, D1): niente registrazione.
import '../core/errors.dart';
import 'auth_failure.dart';

/// Risposta del recupero password, SEMPRE la stessa (non rivela se l'account esiste).
const passwordResetSentMessage = "Se l'email è registrata, ti abbiamo inviato un codice";

/// Messaggio italiano breve per un errore di accesso o di codice.
String describeAuthError(Object error) => switch (mapAuthError(error).kind) {
      AuthFailureKind.invalidCredentials => 'Email o password non corrette',
      AuthFailureKind.emailNotConfirmed => 'Questo account non è ancora attivo: chiedi al locale',
      AuthFailureKind.emailAlreadyRegistered => genericErrorMessage,
      AuthFailureKind.invalidCode => 'Codice non valido o scaduto: chiedine uno nuovo',
      AuthFailureKind.tooManyAttempts => 'Troppi tentativi: riprova tra qualche minuto',
      AuthFailureKind.weakPassword => 'Password troppo debole: scegline una più lunga e meno comune',
      AuthFailureKind.samePassword => 'La nuova password deve essere diversa da quella attuale',
      AuthFailureKind.network => networkErrorMessage,
      AuthFailureKind.unknown => genericErrorMessage,
    };

/// Esito da mostrare dopo la richiesta del codice di recupero. Si distinguono solo la
/// rete e i troppi tentativi (non dicono nulla sull'esistenza dell'account); ogni altro
/// esito, compreso "utente non trovato", dà il messaggio neutro.
String describePasswordResetRequest(Object? error) {
  if (error == null) return passwordResetSentMessage;
  final kind = mapAuthError(error).kind;
  return switch (kind) {
    AuthFailureKind.network || AuthFailureKind.tooManyAttempts => describeAuthError(error),
    _ => passwordResetSentMessage,
  };
}

/// true se l'esito della richiesta di recupero va trattato come inviato (si passa al codice).
bool passwordResetRequestAccepted(Object? error) =>
    describePasswordResetRequest(error) == passwordResetSentMessage;
