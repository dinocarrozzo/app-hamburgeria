import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/role_provider.dart';
import 'notification_permission.dart';
import 'push_registrar.dart';

/// Tiene la registrazione push allineata alla sessione. Quando l'utente diventa
/// null o CAMBIA, azzera lo stato del registrar (niente nuove registrazioni del
/// vecchio utente) e tenta, BEST EFFORT, di annullare il token: a sessione già
/// finita il server non può cancellarlo (serve `auth.uid()`), quindi resta
/// legato al vecchio utente finché la prossima registrazione sul dispositivo ne
/// sposta la proprietà. Poi registra quello del nuovo staff/admin. Le operazioni sono
/// serializzate, così un annullamento non cancella mai la nuova registrazione.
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
  String? _permissionAskedFor;

  void _enqueue(Future<void> Function() job) {
    _chain = _chain.then((_) => job()).catchError((Object e) {
      debugPrint('Push: operazione non riuscita (${e.runtimeType})');
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Tablet tornato in primo piano (es. riacceso con la rete): se la registrazione del token
    // era stata abbandonata dopo i ritenti, si riprova (il registrar non fa nulla altrimenti).
    if (state == AppLifecycleState.resumed) {
      final registrar = ref.read(pushRegistrarProvider);
      _enqueue(registrar.retryIfGaveUp);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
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
      if (changed) _enqueue(ref.read(pushRegistrarProvider).unregister);
    }, fireImmediately: true);
    ref.listenManual<AsyncValue<Profile?>>(currentProfileProvider, (_, next) {
      final profile = next.isLoading ? null : next.value;
      if (profile == null || profile.id != _lastUserId) return;
      if (profile.role == AppRole.customer) return;
      if (profile.role == AppRole.staff && profile.locationId == null) return;
      final registrar = ref.read(pushRegistrarProvider);
      _enqueue(() => registrar.start(profile));
      // Permesso di notifica: solo dopo l'accesso di staff/admin, fuori dalla coda (il dialogo
      // di sistema aspetta l'utente e non deve ritardare un'eventuale uscita).
      if (_permissionAskedFor != profile.id) {
        _permissionAskedFor = profile.id;
        unawaited(ref.read(notificationPermissionProvider.notifier).requestAfterLogin());
      }
    }, fireImmediately: true);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
