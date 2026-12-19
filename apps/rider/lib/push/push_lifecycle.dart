// Adattato da apps/customer/lib/push/push_lifecycle.dart (piano Fase 3, D1 e B3): il token si
// registra SOLO per un utente con ruolo rider confermato (`riderAccessProvider`); un account di
// altro ruolo non registra mai nulla. Non chiede il permesso di notifica (lo fa la pagina di
// spiegazione, notification_permission.dart).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/rider_access.dart';
import 'push_registrar.dart';

/// Tiene la registrazione push allineata alla sessione. Quando il rider cambia o perde il
/// ruolo, azzera lo stato del registrar (niente nuove registrazioni del vecchio utente) e
/// tenta, BEST EFFORT, di annullare il token: a sessione già finita il server non può
/// cancellarlo (serve `auth.uid()`), quindi resta legato al vecchio utente finché la prossima
/// registrazione sul dispositivo ne sposta la proprietà. Le operazioni sono serializzate, così
/// un annullamento non cancella mai la nuova registrazione. L'uscita dall'app passa da
/// `signOutWithPushCleanup`, che annulla il token PRIMA di `signOut`.
class PushLifecycle extends ConsumerStatefulWidget {
  const PushLifecycle({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<PushLifecycle> createState() => _PushLifecycleState();
}

class _PushLifecycleState extends ConsumerState<PushLifecycle> with WidgetsBindingObserver {
  Future<void> _chain = Future<void>.value();
  String? _registeredFor;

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
    ref.listenManual<RiderAccess>(riderAccessProvider, (_, next) {
      final want = next.pushUserId;
      if (want == _registeredFor) return;
      final registrar = ref.read(pushRegistrarProvider);
      if (_registeredFor != null) _enqueue(registrar.unregister);
      _registeredFor = want;
      if (want != null) _enqueue(() => registrar.start(want));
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
