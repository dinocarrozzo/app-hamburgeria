import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/session.dart';
import '../consent/consent_sheet.dart';
import '../core/key_value_store.dart';
import 'push_token_source.dart';

/// Apre le impostazioni dell'app nel telefono (per riattivare le notifiche negate).
abstract class AppSettingsOpener {
  Future<bool> open();
}

/// `geolocator` (già una dipendenza) apre la pagina delle impostazioni dell'app su Android e
/// iOS: nessun pacchetto nuovo.
class GeolocatorAppSettingsOpener implements AppSettingsOpener {
  const GeolocatorAppSettingsOpener();

  @override
  Future<bool> open() async {
    try {
      return await Geolocator.openAppSettings();
    } catch (_) {
      return false;
    }
  }
}

final appSettingsOpenerProvider = Provider<AppSettingsOpener>((ref) => const GeolocatorAppSettingsOpener());

/// Stato del permesso di notifica, letto senza chiedere nulla. Si rilegge dopo una richiesta
/// e al ritorno dalle impostazioni (profilo).
final notificationPermissionProvider = FutureProvider<PushPermission>(
  (ref) => ref.watch(pushTokenSourceProvider).permissionStatus(),
  retry: (_, _) => null,
);

/// Motivo della richiesta (testo voluto dal titolare, decisions §51). Mai promozioni qui: il
/// consenso marketing è separato e passa solo da `set_marketing_consent`.
const notificationsReason = 'Le notifiche sono necessarie per ricevere aggiornamenti sui tuoi ordini';

/// La prima richiesta (primo avvio, anche da ospite) è già stata fatta su questo telefono.
const notificationFirstAskKey = 'notification_first_ask_v1';

/// Permesso concesso da ospite: la scelta delle promozioni si propone al primo accesso.
const consentOfferPendingKey = 'consent_offer_pending_v1';

bool _canAsk(PushPermission s) => s != PushPermission.granted && s != PushPermission.notApplicable;

/// Accessi NUOVI (da ospite a registrato) in questa esecuzione dell'app: la pagina del
/// permesso e la proposta di rinnovo del consenso si mostrano solo dopo un accesso o una
/// registrazione, mai all'avvio a freddo con una sessione salvata (piano E2, E3).
class NewLogin extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final newLoginProvider = NotifierProvider<NewLogin, int>(NewLogin.new);

/// Decide quando chiedere il permesso di notifica (decisions §51):
/// - primo avvio dell'app su questo telefono: sempre, anche da ospite;
/// - permesso mancante e utente registrato: a OGNI avvio e a OGNI accesso.
/// Una sola richiesta per avvio o accesso, mai a ogni schermata né al ritorno in primo piano.
class NewLoginWatcher extends ConsumerStatefulWidget {
  const NewLoginWatcher({super.key, required this.router, required this.child});

  final GoRouter router;
  final Widget child;

  @override
  ConsumerState<NewLoginWatcher> createState() => _NewLoginWatcherState();
}

/// Schermate su cui la pagina del permesso non si apre (si aspetta la destinazione vera).
const _authPaths = {'/splash', '/login', '/signup', '/verify', '/reset', '/notifications'};

class _NewLoginWatcherState extends ConsumerState<NewLoginWatcher> {
  bool _seen = false;
  String? _last;
  bool _promptPending = false;
  bool _consentPending = false;

  @override
  void initState() {
    super.initState();
    widget.router.routerDelegate.addListener(_maybeShow);
    ref.listenManual<AsyncValue<String?>>(authUserIdProvider, (_, next) {
      if (!next.hasValue) return;
      final id = next.requireValue;
      final coldStart = !_seen;
      final isLogin = _seen && _last == null && id != null;
      _seen = true;
      _last = id;
      if (id == null) _promptPending = _consentPending = false;
      if (isLogin) ref.read(newLoginProvider.notifier).bump();
      if (coldStart || isLogin) unawaited(_check(id));
    }, fireImmediately: true);
  }

  Future<void> _check(String? userId) async {
    final store = ref.read(keyValueStoreProvider);
    if (userId == null && store.getString(notificationFirstAskKey) != null) return;
    final status = await ref.read(pushTokenSourceProvider).permissionStatus();
    if (!mounted || _last != userId) return;
    if (_canAsk(status)) {
      ref.invalidate(notificationPermissionProvider);
      _promptPending = true;
    } else if (userId != null && store.getString(consentOfferPendingKey) != null) {
      if (status == PushPermission.granted) _consentPending = true;
    }
    _maybeShow();
  }

  void _maybeShow() {
    if (!mounted || !(_promptPending || _consentPending)) return;
    if (_authPaths.contains(widget.router.state.uri.path)) return;
    final prompt = _promptPending;
    _promptPending = _consentPending = false;
    // dopo il frame: la navigazione verso la destinazione dell'accesso è appena finita
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final store = ref.read(keyValueStoreProvider);
      if (prompt) {
        unawaited(store.setString(notificationFirstAskKey, '1'));
        unawaited(widget.router.push('/notifications'));
        return;
      }
      final root = widget.router.routerDelegate.navigatorKey.currentContext;
      if (_last == null || root == null) return;
      unawaited(store.remove(consentOfferPendingKey));
      unawaited(showConsentSheet(root));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    widget.router.routerDelegate.removeListener(_maybeShow);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Spiegazione prima del dialogo di sistema (piano E2): «Attiva le notifiche» / «Non ora».
/// Se il sistema non mostra più il dialogo il pulsante apre le impostazioni dell'app, e al
/// ritorno con il permesso concesso la pagina si chiude. Dopo un sì si propone una volta la
/// scelta delle promozioni (E3), agli ospiti al primo accesso.
class NotificationPermissionPage extends ConsumerStatefulWidget {
  const NotificationPermissionPage({super.key});

  @override
  ConsumerState<NotificationPermissionPage> createState() => _NotificationPermissionPageState();
}

class _NotificationPermissionPageState extends ConsumerState<NotificationPermissionPage> {
  bool _busy = false;
  bool _closed = false;

  void _close() {
    if (_closed) return;
    _closed = true;
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go('/');
    }
  }

  Future<void> _granted() async {
    if (_closed || !mounted) return;
    final rootContext = GoRouter.of(context).routerDelegate.navigatorKey.currentContext;
    final signedIn = ref.read(authUserIdProvider).value != null;
    final store = ref.read(keyValueStoreProvider);
    _close();
    if (!signedIn) {
      await store.setString(consentOfferPendingKey, '1');
    } else if (rootContext != null && rootContext.mounted) {
      await showConsentSheet(rootContext);
    }
  }

  Future<void> _enable() async {
    if (_busy) return;
    setState(() => _busy = true);
    final result = await ref.read(pushTokenSourceProvider).requestPermission();
    ref.invalidate(notificationPermissionProvider);
    if (!mounted) return;
    switch (result) {
      case PushPermission.granted:
        await _granted();
      case PushPermission.permanentlyDenied:
        // il dialogo può non essere comparso: la pagina resta e offre le impostazioni
        setState(() => _busy = false);
      case PushPermission.denied || PushPermission.unknown || PushPermission.notApplicable:
        _close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Di ritorno dalle impostazioni (PushLifecycle rilegge il permesso).
    ref.listen<AsyncValue<PushPermission>>(notificationPermissionProvider, (previous, next) {
      final before = previous?.value;
      if (!_busy && before != null && before != PushPermission.granted && next.value == PushPermission.granted) {
        unawaited(_granted());
      }
    });
    final blocked = ref.watch(notificationPermissionProvider).value == PushPermission.permanentlyDenied;
    return Scaffold(
      appBar: AppBar(title: const Text('Attiva le notifiche'), automaticallyImplyLeading: false),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            ExcludeSemantics(child: Icon(Icons.notifications_active_outlined, size: 64, color: theme.colorScheme.primary)),
            const SizedBox(height: 16),
            Text(notificationsReason, style: theme.textTheme.headlineSmall, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            Text(
              blocked
                  ? 'Le notifiche di questa app sono bloccate sul telefono: apri le impostazioni, tocca «Notifiche» e attivale.'
                  : 'Ti avvisiamo quando il locale accetta l\'ordine, quando è pronto e quando il rider sta arrivando.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            if (blocked)
              FilledButton(
                key: const Key('notifications-prompt-settings'),
                onPressed: () => unawaited(ref.read(appSettingsOpenerProvider).open()),
                child: const Text('Apri impostazioni'),
              )
            else
              FilledButton(
                key: const Key('notifications-prompt-enable'),
                onPressed: _busy ? null : _enable,
                child: const Text('Attiva le notifiche'),
              ),
            const SizedBox(height: 8),
            TextButton(
              key: const Key('notifications-prompt-later'),
              onPressed: _busy ? null : _close,
              child: const Text('Non ora'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Riquadro delle notifiche nel profilo: stato e azione (chiedere il permesso o aprire le
/// impostazioni del telefono se è stato negato).
class NotificationsTile extends ConsumerStatefulWidget {
  const NotificationsTile({super.key});

  @override
  ConsumerState<NotificationsTile> createState() => _NotificationsTileState();
}

class _NotificationsTileState extends ConsumerState<NotificationsTile> with WidgetsBindingObserver {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // di ritorno dalle impostazioni del telefono
    if (state == AppLifecycleState.resumed) ref.invalidate(notificationPermissionProvider);
  }

  Future<void> _request() async {
    if (_busy) return;
    setState(() => _busy = true);
    await ref.read(pushTokenSourceProvider).requestPermission();
    ref.invalidate(notificationPermissionProvider);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(notificationPermissionProvider).value;
    final (title, subtitle) = switch (status) {
      PushPermission.granted => ('Notifiche attive', 'Ti avvisiamo sullo stato dei tuoi ordini.'),
      PushPermission.denied || PushPermission.permanentlyDenied => ('Notifiche disattivate', notificationsReason),
      PushPermission.unknown => ('Notifiche non attive', notificationsReason),
      PushPermission.notApplicable => ('Notifiche non disponibili su questo dispositivo', null),
      null => ('Notifiche', null),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          key: const Key('notifications-tile'),
          leading: Icon(status == PushPermission.granted ? Icons.notifications_active : Icons.notifications_off_outlined),
          title: Text(title),
          subtitle: subtitle == null ? null : Text(subtitle),
        ),
        if (status != null && _canAsk(status))
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              if (status != PushPermission.permanentlyDenied)
                OutlinedButton(
                  key: const Key('notifications-enable'),
                  onPressed: _busy ? null : _request,
                  child: const Text('Attiva le notifiche'),
                ),
              if (status != PushPermission.unknown)
                TextButton(
                  key: const Key('notifications-settings'),
                  onPressed: () => unawaited(ref.read(appSettingsOpenerProvider).open()),
                  child: const Text('Apri impostazioni'),
                ),
            ]),
          ),
      ],
    );
  }
}
