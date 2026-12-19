// Adattato da apps/customer/lib/auth/account_gate.dart (piano Fase 3, B2): l'app è TUTTA
// riservata ai rider, quindi ogni schermata tranne accesso e recupero chiede sessione e ruolo.
/// Regole di accesso alle schermate (funzioni pure, usate dal redirect del router).
library;

import 'rider_access.dart';

/// Stato della sessione visto dal router.
enum SessionStatus {
  /// Sessione non ancora letta (avvio).
  loading,

  /// Nessun utente collegato.
  guest,

  /// Utente con sessione.
  signedIn,
}

/// Schermata di avvio, accesso e recupero: raggiungibili senza sessione.
const openPaths = ['/splash', '/login', '/reset'];

/// Schermate che spiegano perché l'app non si apre (account non rider, profilo non letto).
const notRiderPath = '/not-rider';
const accessErrorPath = '/access-error';
const gatePaths = [notRiderPath, accessErrorPath];

/// Pagina iniziale dopo l'accesso (i Blocchi C–E la riempiono).
const homePath = '/shift';

bool _matches(String path, String prefix) => path == prefix || path.startsWith('$prefix/');

bool isOpenPath(String path) => openPaths.any((p) => _matches(path, p));
bool isGatePath(String path) => gatePaths.contains(path);

/// Destinazione di ritorno accettata solo se è un percorso interno dell'app: deve iniziare
/// con una sola `/`, senza schema, senza barre inverse e non verso schermate di accesso. Altrimenti null.
String? safeNext(String? next) {
  if (next == null || next.isEmpty) return null;
  if (!next.startsWith('/') || next.startsWith('//')) return null;
  if (next.contains('://') || next.contains('\\')) return null;
  final path = Uri.tryParse(next)?.path;
  if (path == null) return null;
  if (path == '/' || isOpenPath(path) || isGatePath(path)) return null;
  return next;
}

String _withNext(String path, Uri uri) => safeNext(uri.toString()) == null
    ? path
    : Uri(path: path, queryParameters: {'next': uri.toString()}).toString();

/// Redirect del router: null = nessun cambio.
/// - sessione in lettura -> splash (le schermate riservate);
/// - nessuna sessione -> accesso con `next` (le schermate riservate);
/// - sessione, profilo in lettura -> splash che poi torna qui;
/// - sessione di un NON rider -> «Questo account non è abilitato» e basta (anche da accesso/recupero);
/// - sessione e profilo non letto -> pagina con «Riprova»;
/// - rider -> pagina iniziale; da accesso o pagine di gate si va a `next` (se sicuro) o alla pagina iniziale.
String? riderRedirect({
  required Uri uri,
  required SessionStatus session,
  required RiderAccessStatus access,
}) {
  final path = uri.path;
  switch (session) {
    case SessionStatus.loading:
      return (isOpenPath(path)) ? null : _withNext('/splash', uri);
    case SessionStatus.guest:
      return isOpenPath(path) ? null : _withNext('/login', uri);
    case SessionStatus.signedIn:
      switch (access) {
        case RiderAccessStatus.loading:
          // Il recupero resta aperto: la sessione nasce dal codice e la password si sceglie dopo.
          if (path == '/reset' || path == '/splash') return null;
          return _withNext('/splash', uri);
        case RiderAccessStatus.notRider:
          return path == notRiderPath ? null : notRiderPath;
        case RiderAccessStatus.error:
          return path == accessErrorPath ? null : accessErrorPath;
        case RiderAccessStatus.ok:
          if (path == '/login' || isGatePath(path)) {
            return safeNext(uri.queryParameters['next']) ?? '/';
          }
          if (path == '/') return homePath;
          return null;
      }
  }
}
