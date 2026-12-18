// Copiato da apps/admin/lib/push/push_lifecycle.dart (piano Fase 2, D1); adattato: registra
// per QUALUNQUE utente collegato (non solo staff/admin) e NON chiede il permesso di notifica
// (nell'app clienti lo si chiede dopo una spiegazione, Blocco E).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/session.dart';
import 'push_registrar.dart';

/// Tiene la registrazione push allineata alla sessione. Quando l'utente diventa null o
/// CAMBIA, azzera lo stato del registrar (niente nuove registrazioni del vecchio utente) e
/// tenta, BEST EFFORT, di annullare il token: a sessione già finita il server non può
/// cancellarlo (serve `auth.uid()`), quindi resta legato al vecchio utente finché la
/// prossima registrazione sul dispositivo ne sposta la proprietà. Poi registra quello del
/// nuovo utente. Le operazioni sono serializzate, così un annullamento non cancella mai la
/// nuova registrazione. L'uscita dall'app passa da `signOutWithPushCleanup`, che annulla il
/// token PRIMA di `signOut`.
class PushLifecycle extends ConsumerStatefulWidget {
  const PushLifecycle({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<PushLifecycle> createState() => _PushLifecycleState();
}

class _PushLifecycleState extends ConsumerState<PushLifecycle> with WidgetsBindingObserver {
  Future<void> _chain = Future<void>.value();
  bool _seenUser = false;
  String? _lastUserId;

  void _enqueue(Future<void> Function() job) {
    _chain = _chain.then((_) => job()).catchError((Object e) {
      debugPrint('Push: operazione non riuscita (${e.runtimeType})');
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Di nuovo in primo piano (es. con la rete): se la registrazione era stata abbandonata
    // dopo i ritenti, si riprova (il registrar non fa nulla altrimenti).
    if (state == AppLifecycleState.resumed) {
      final registrar = ref.read(pushRegistrarProvider);
      _enqueue(registrar.retryIfGaveUp);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.listenManual<AsyncValue<String?>>(authUserIdProvider, (_, next) {
      if (!next.hasValue) return;
      final id = next.requireValue;
      final changed = _seenUser && id != _lastUserId;
      _seenUser = true;
      _lastUserId = id;
      final registrar = ref.read(pushRegistrarProvider);
      if (changed) _enqueue(registrar.unregister);
      if (id != null) _enqueue(() => registrar.start(id));
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
