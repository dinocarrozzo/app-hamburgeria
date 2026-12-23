// Copiato da apps/admin/lib/push/push_lifecycle.dart (piano Fase 2, D1); adattato: registra
// per QUALUNQUE utente collegato (non solo staff/admin) e NON chiede il permesso di notifica
// (nell'app clienti lo si chiede dopo una spiegazione, Blocco E).
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/session.dart';
import 'notification_permission.dart';
import 'push_registrar.dart';
import 'push_setup.dart';
import 'push_token_source.dart';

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
    // Di nuovo in primo piano (es. con la rete, o di ritorno dalle impostazioni): si rilegge il
    // permesso, si riprova Firebase se non era partito e la registrazione se manca ancora.
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(notificationPermissionProvider);
      unawaited(ref.read(pushSetupProvider.notifier).retry());
      _retry();
    }
  }

  void _retry() => _enqueue(() async {
        if (mounted) await ref.read(pushRegistrarProvider).retryIfNeeded();
      });

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.listenManual<AsyncValue<String?>>(authUserIdProvider, (_, next) {
      if (!next.hasValue) return;
      final id = next.requireValue;
      // Solo se c'era DAVVERO un altro utente: all'accesso di un ospite annullare il token
      // cancellerebbe la riga (e il consenso) di chi sta entrando e ritarderebbe la registrazione.
      final changed = _seenUser && _lastUserId != null && id != _lastUserId;
      _seenUser = true;
      _lastUserId = id;
      final registrar = ref.read(pushRegistrarProvider);
      if (changed) _enqueue(registrar.unregister);
      if (id != null) _enqueue(() => registrar.start(id));
    }, fireImmediately: true);
    // Firebase partito in ritardo: nuova sorgente del token, quindi nuovo registrar da avviare.
    ref.listenManual<PushRegistrar>(pushRegistrarProvider, (_, next) {
      final id = _lastUserId;
      if (id != null) _enqueue(() => next.start(id));
    });
    ref.listenManual<AsyncValue<PushPermission>>(notificationPermissionProvider, (previous, next) {
      if (next.value == PushPermission.granted && previous?.value != PushPermission.granted) _retry();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
