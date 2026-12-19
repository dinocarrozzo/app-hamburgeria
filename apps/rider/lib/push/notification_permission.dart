// Adattato da apps/customer/lib/push/notification_permission.dart (piano Fase 3, B3 e D15):
// niente consenso marketing e niente apertura delle impostazioni (arriva col Blocco D).
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/key_value_store.dart';
import 'messaging_facade.dart';
import 'push_token_source.dart';

/// Testo fisso quando le notifiche non funzionano: un rider senza push non deve credere di
/// essere avvisato (piano D15).
const notificationsOffMessage = 'Notifiche non attive: non sentirai le nuove consegne';

/// Stato del permesso di notifica, letto senza chiedere nulla.
final notificationPermissionProvider = FutureProvider<PushPermission>(
  (ref) => ref.watch(pushTokenSourceProvider).permissionStatus(),
  retry: (_, _) => null,
);

/// La pagina di spiegazione è già stata vista su questo telefono (scelta fatta).
const notificationPromptDoneKey = 'notification_prompt_done_v1';

/// true se le notifiche NON funzionano: Firebase non configurato nella build (nessuna
/// messaggistica) oppure permesso negato o ancora non dato.
bool notificationsOff({required bool pushAvailable, required PushPermission? permission}) {
  if (!pushAvailable) return true;
  return permission == PushPermission.denied || permission == PushPermission.unknown;
}

/// Spiegazione prima del dialogo di sistema: «Attiva le notifiche» / «Non ora».
class NotificationPermissionPage extends ConsumerStatefulWidget {
  const NotificationPermissionPage({super.key});

  @override
  ConsumerState<NotificationPermissionPage> createState() => _NotificationPermissionPageState();
}

class _NotificationPermissionPageState extends ConsumerState<NotificationPermissionPage> {
  bool _busy = false;

  Future<void> _done() => ref.read(keyValueStoreProvider).setString(notificationPromptDoneKey, '1');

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
    await ref.read(pushTokenSourceProvider).requestPermission();
    await _done();
    ref.invalidate(notificationPermissionProvider);
    if (mounted) _close();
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
            ExcludeSemantics(
                child: Icon(Icons.notifications_active_outlined, size: 64, color: theme.colorScheme.primary)),
            const SizedBox(height: 16),
            Text('Vuoi sentire le nuove consegne?', style: theme.textTheme.headlineSmall, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            const Text(
              "Quando c'è una consegna libera l'app suona forte, anche con il telefono bloccato. "
              'Senza le notifiche non ti accorgi delle nuove consegne.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            SizedBox(
              height: 56,
              child: FilledButton(
                key: const Key('notifications-prompt-enable'),
                onPressed: _busy ? null : _enable,
                child: const Text('Attiva le notifiche'),
              ),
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

/// Riquadro fisso «Notifiche non attive» in cima alle schermate dei rider (piano D15).
/// Con il permesso ancora da dare c'è il pulsante «Attiva»; con il permesso negato si rimanda
/// alle impostazioni del telefono; senza Firebase nella build non c'è nulla da attivare.
class NotificationsOffBanner extends ConsumerWidget {
  const NotificationsOffBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pushAvailable = ref.watch(messagingFacadeProvider) != null;
    final permission = ref.watch(notificationPermissionProvider).value;
    if (!notificationsOff(pushAvailable: pushAvailable, permission: permission)) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('notifications-off'),
        width: double.infinity,
        color: scheme.errorContainer,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Icon(Icons.notifications_off_outlined, color: scheme.onErrorContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                pushAvailable && permission == PushPermission.denied
                    ? '$notificationsOffMessage. Riattivale dalle impostazioni del telefono.'
                    : notificationsOffMessage,
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
            if (pushAvailable && permission == PushPermission.unknown)
              TextButton(
                key: const Key('notifications-off-enable'),
                onPressed: () async {
                  await ref.read(pushTokenSourceProvider).requestPermission();
                  ref.invalidate(notificationPermissionProvider);
                },
                style: TextButton.styleFrom(foregroundColor: scheme.onErrorContainer),
                child: const Text('Attiva'),
              ),
          ],
        ),
      ),
    );
  }
}
