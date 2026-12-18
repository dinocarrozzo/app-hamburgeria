/// Regole di accesso alle schermate (funzioni pure, usate dal redirect del router).
library;

/// Stato della sessione visto dal router.
enum SessionStatus {
  /// Sessione non ancora letta (avvio).
  loading,

  /// Nessun utente: ospite.
  guest,

  /// Utente registrato con sessione.
  signedIn,
}

/// Schermate per soli registrati (piano B4): il percorso o i suoi figli.
const accountOnlyPaths = ['/checkout', '/orders', '/profile/delete', '/profile/edit'];

/// Schermate di accesso: un utente già registrato non ci resta (va a `next`).
const signInOnlyPaths = ['/login', '/signup'];

/// Schermate che non hanno senso come destinazione di ritorno dopo l'accesso.
const _notReturnable = ['/splash', '/login', '/signup', '/verify', '/reset'];

bool _matches(String path, String prefix) => path == prefix || path.startsWith('$prefix/');

bool requiresAccount(String path) => accountOnlyPaths.any((p) => _matches(path, p));

/// Destinazione di ritorno accettata solo se è un percorso interno dell'app: deve iniziare
/// con una sola `/`, senza schema, senza barre inverse e non verso le schermate di accesso.
/// Altrimenti null (si va alla home).
String? safeNext(String? next) {
  if (next == null || next.isEmpty) return null;
  if (!next.startsWith('/') || next.startsWith('//')) return null;
  if (next.contains('://') || next.contains('\\')) return null;
  final path = Uri.tryParse(next)?.path;
  if (path == null) return null;
  if (_notReturnable.any((p) => _matches(path, p))) return null;
  return next;
}

/// Percorso di accesso che dopo l'accesso torna a [location].
String loginLocation(String location) =>
    Uri(path: '/login', queryParameters: {'next': location}).toString();

/// Redirect del router: null = nessun cambio.
/// - sessione in lettura e schermata riservata -> splash, che poi torna qui;
/// - ospite e schermata riservata -> accesso con `next`;
/// - registrato su accesso/registrazione -> `next` (se sicuro) o home.
String? accountRedirect({required Uri uri, required SessionStatus status}) {
  final path = uri.path;
  final location = uri.toString();
  if (requiresAccount(path)) {
    return switch (status) {
      SessionStatus.loading =>
        Uri(path: '/splash', queryParameters: {'next': location}).toString(),
      SessionStatus.guest => loginLocation(location),
      SessionStatus.signedIn => null,
    };
  }
  if (status == SessionStatus.signedIn && signInOnlyPaths.contains(path)) {
    return safeNext(uri.queryParameters['next']) ?? '/';
  }
  return null;
}
