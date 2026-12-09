import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../device/device_controls.dart';
import 'push_token_source.dart';

/// Il banner "notifiche disattivate" si mostra solo se il permesso è negato e
/// l'utente non l'ha già chiuso in questo avvio dell'app.
bool shouldShowNotificationsBanner(PushPermission status, {required bool dismissed}) =>
    status == PushPermission.denied && !dismissed;

@immutable
class NotificationPermissionState {
  const NotificationPermissionState({
    this.status = PushPermission.unknown,
    this.dismissed = false,
    this.requested = false,
  });

  final PushPermission status;
  final bool dismissed;
  final bool requested;

  bool get showBanner => shouldShowNotificationsBanner(status, dismissed: dismissed);

  NotificationPermissionState copyWith({PushPermission? status, bool? dismissed, bool? requested}) =>
      NotificationPermissionState(
        status: status ?? this.status,
        dismissed: dismissed ?? this.dismissed,
        requested: requested ?? this.requested,
      );
}

/// Permesso di notifica (Android 13+). Si chiede solo DOPO l'accesso di staff/admin
/// (`PushLifecycle`), mai all'avvio a freddo; al ritorno dalle impostazioni si rilegge.
class NotificationPermissionController extends Notifier<NotificationPermissionState> {
  @override
  NotificationPermissionState build() => const NotificationPermissionState();

  PushTokenSource get _source => ref.read(pushTokenSourceProvider);

  Future<void> requestAfterLogin() async {
    final status = await _source.requestPermission();
    state = state.copyWith(status: status, requested: true);
  }

  Future<void> refresh() async {
    if (!state.requested) return;
    final status = await _source.permissionStatus();
    state = state.copyWith(status: status);
  }

  void dismiss() => state = state.copyWith(dismissed: true);
}

final notificationPermissionProvider =
    NotifierProvider<NotificationPermissionController, NotificationPermissionState>(
        NotificationPermissionController.new);

/// Banner nella shell quando le notifiche del tablet sono disattivate.
class NotificationsDisabledBanner extends ConsumerStatefulWidget {
  const NotificationsDisabledBanner({super.key});

  @override
  ConsumerState<NotificationsDisabledBanner> createState() => _NotificationsDisabledBannerState();
}

class _NotificationsDisabledBannerState extends ConsumerState<NotificationsDisabledBanner> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Tornando dalle impostazioni del tablet si rilegge il permesso (senza chiedere nulla).
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(ref.read(notificationPermissionProvider.notifier).refresh()),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final show = ref.watch(notificationPermissionProvider.select((s) => s.showBanner));
    if (!show) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Icon(Icons.notifications_off, color: scheme.onErrorContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Le notifiche sono disattivate: apri le impostazioni del tablet per riceverle',
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
            TextButton(
              onPressed: () => ref.read(deviceControlsProvider).openNotificationSettings(),
              child: const Text('Apri impostazioni'),
            ),
            TextButton(
              onPressed: () => ref.read(notificationPermissionProvider.notifier).dismiss(),
              child: const Text('Chiudi'),
            ),
          ],
        ),
      ),
    );
  }
}
