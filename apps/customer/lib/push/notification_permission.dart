import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/session.dart';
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

/// La pagina di spiegazione è già stata vista su questo telefono (scelta fatta).
const notificationPromptDoneKey = 'notification_prompt_done_v1';

/// Accessi NUOVI (da ospite a registrato) in questa esecuzione dell'app: la pagina del
/// permesso e la proposta di rinnovo del consenso si mostrano solo dopo un accesso o una
/// registrazione, mai all'avvio a freddo con una sessione salvata (piano E2, E3).
class NewLogin extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final newLoginProvider = NotifierProvider<NewLogin, int>(NewLogin.new);

/// Il passaggio da ospite a registrato, con il primo valore (avvio a freddo) escluso.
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

  @override
  void initState() {
    super.initState();
    widget.router.routerDelegate.addListener(_maybePrompt);
    ref.listenManual<AsyncValue<String?>>(authUserIdProvider, (_, next) {
      if (!next.hasValue) return;
      final id = next.requireValue;
      final isNew = _seen && _last == null && id != null;
      _seen = true;
      _last = id;
      if (id == null) _promptPending = false;
      if (isNew) {
        ref.read(newLoginProvider.notifier).bump();
        unawaited(_checkPrompt());
      }
    }, fireImmediately: true);
  }

  Future<void> _checkPrompt() async {
    if (ref.read(keyValueStoreProvider).getString(notificationPromptDoneKey) != null) return;
    final status = await ref.read(pushTokenSourceProvider).permissionStatus();
    if (!mounted || status == PushPermission.granted || status == PushPermission.notApplicable) return;
    _promptPending = true;
    _maybePrompt();
  }

  void _maybePrompt() {
    if (!_promptPending || !mounted) return;
    if (_authPaths.contains(widget.router.state.uri.path) || _last == null) return;
    _promptPending = false;
    // dopo il frame: la navigazione verso la destinazione dell'accesso è appena finita
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _last != null) unawaited(widget.router.push('/notifications'));
    });
  }

  @override
  void dispose() {
    widget.router.routerDelegate.removeListener(_maybePrompt);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Spiegazione prima del dialogo di sistema (piano E2): «Attiva le notifiche» / «Non ora».
/// Dopo un sì, se [onGranted] è dato (consenso alle promozioni, E3), lo si chiama.
class NotificationPermissionPage extends ConsumerStatefulWidget {
  const NotificationPermissionPage({super.key});

  @override
  ConsumerState<NotificationPermissionPage> createState() => _NotificationPermissionPageState();
}

/// Chiamato dopo un permesso concesso dalla pagina di spiegazione (il Blocco E la usa per
/// proporre il consenso alle promozioni). Riceve il contesto della pagina sottostante.
final afterNotificationsGrantedProvider =
    Provider<Future<void> Function(BuildContext context)?>((ref) => null);

class _NotificationPermissionPageState extends ConsumerState<NotificationPermissionPage> {
  bool _busy = false;

  Future<void> _done() async {
    await ref.read(keyValueStoreProvider).setString(notificationPromptDoneKey, '1');
  }

  void _close() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go('/');
    }
  }

  Future<void> _enable() async {
    if (_busy) return;
    setState(() => _busy = true);
    final result = await ref.read(pushTokenSourceProvider).requestPermission();
    await _done();
    ref.invalidate(notificationPermissionProvider);
    if (!mounted) return;
    final after = ref.read(afterNotificationsGrantedProvider);
    final router = GoRouter.of(context);
    final rootContext = router.routerDelegate.navigatorKey.currentContext;
    _close();
    if (result == PushPermission.granted && after != null && rootContext != null && rootContext.mounted) {
      await after(rootContext);
    }
  }

  Future<void> _later() async {
    await _done();
    if (mounted) _close();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Notifiche'), automaticallyImplyLeading: false),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            ExcludeSemantics(child: Icon(Icons.notifications_active_outlined, size: 64, color: theme.colorScheme.primary)),
            const SizedBox(height: 16),
            Text('Vuoi sapere quando il tuo ordine è pronto?',
                style: theme.textTheme.headlineSmall, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            const Text(
              'Ti avvisiamo quando il locale accetta l\'ordine, quando è pronto e quando il rider sta arrivando. '
              'Puoi cambiare idea quando vuoi dalle impostazioni del telefono.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton(
              key: const Key('notifications-prompt-enable'),
              onPressed: _busy ? null : _enable,
              child: const Text('Attiva le notifiche'),
            ),
            const SizedBox(height: 8),
            TextButton(
              key: const Key('notifications-prompt-later'),
              onPressed: _busy ? null : _later,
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
    await ref.read(keyValueStoreProvider).setString(notificationPromptDoneKey, '1');
    ref.invalidate(notificationPermissionProvider);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(notificationPermissionProvider).value;
    final (title, subtitle) = switch (status) {
      PushPermission.granted => ('Notifiche attive', 'Ti avvisiamo sullo stato dei tuoi ordini.'),
      PushPermission.denied => ('Notifiche disattivate', 'Riattivale dalle impostazioni del telefono.'),
      PushPermission.unknown => ('Notifiche non attive', 'Attivale per sapere quando il tuo ordine è pronto.'),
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
        if (status == PushPermission.unknown || status == PushPermission.denied)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton(
                key: const Key('notifications-enable'),
                onPressed: _busy ? null : _request,
                child: const Text('Attiva le notifiche'),
              ),
              if (status == PushPermission.denied)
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
