import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/rider_access.dart';
import '../auth/sign_out.dart';
import '../core/app_info.dart';
import '../core/link_opener.dart';
import '../deliveries/delivery_guard.dart';
import '../push/messaging_facade.dart';
import '../push/notification_permission.dart';
import '../push/push_token_source.dart';
import '../shift/shift_controller.dart';
import '../tracking/position_source.dart';

/// Profilo: chi sei (nome, email in sola lettura), notifiche, informativa privacy, guida batteria,
/// i tuoi dati e «Esci». L'uscita è **bloccata con una consegna in corso** (decisions §35).
class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key});

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage>
    with WidgetsBindingObserver {
  bool _busy = false;
  String? _error;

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
    // Tornando dalle impostazioni del telefono lo stato delle notifiche si rilegge.
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(notificationPermissionProvider);
    }
  }

  /// Scelta del rider quando il turno è ancora aperto.
  Future<_ExitChoice?> _askAboutOpenShift() => showDialog<_ExitChoice>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Il turno è ancora aperto'),
      content: const Text(
        'Se esci e lasci il turno aperto, il locale ti vede ancora in turno. Vuoi chiuderlo prima?',
      ),
      actions: [
        TextButton(
          key: const Key('exit-cancel'),
          onPressed: () => Navigator.of(context).pop(_ExitChoice.cancel),
          child: const Text('Annulla'),
        ),
        TextButton(
          key: const Key('exit-anyway'),
          onPressed: () => Navigator.of(context).pop(_ExitChoice.leave),
          child: const Text('Esci lo stesso'),
        ),
        FilledButton(
          key: const Key('exit-close-shift'),
          onPressed: () => Navigator.of(context).pop(_ExitChoice.closeAndLeave),
          child: const Text('Chiudi il turno ed esci'),
        ),
      ],
    ),
  );

  Future<void> _signOut() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // 1. Una consegna in corso blocca l'uscita (lettura fresca dal server).
      final check = await ref.read(deliveryInProgressProvider)();
      final access = ref.read(riderAccessProvider);
      if (check == InProgressCheck.yes) {
        _fail(exitBlockedByDeliveryMessage);
        return;
      }
      if (check == InProgressCheck.unknown && access.isOk) {
        _fail(exitCannotCheckMessage);
        return;
      }
      // 2. Turno ancora aperto: si chiede se chiuderlo.
      if (ref.read(shiftControllerProvider).isOpen) {
        final choice = await _askAboutOpenShift();
        if (!mounted) return;
        if (choice == null || choice == _ExitChoice.cancel) {
          setState(() => _busy = false);
          return;
        }
        if (choice == _ExitChoice.closeAndLeave) {
          await ref
              .read(shiftControllerProvider.notifier)
              .end(openReport: false);
          if (!mounted) return;
          final shift = ref.read(shiftControllerProvider);
          if (shift.isOpen) {
            _fail(
              shift.message ??
                  'Non sono riuscito a chiudere il turno: riprova.',
            );
            return;
          }
        }
      }
      // 3. Uscita (rilegge ancora la consegna: un'azione fatta nel frattempo non la scavalca).
      final result = await ref.read(signOutProvider)();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = switch (result) {
          SignOutResult.done => null,
          SignOutResult.blockedByDelivery => exitBlockedByDeliveryMessage,
          SignOutResult.couldNotCheck => exitCannotCheckMessage,
          SignOutResult.failed =>
            'Uscita non riuscita: controlla la connessione e riprova',
        };
      });
    } catch (_) {
      _fail('Uscita non riuscita: controlla la connessione e riprova');
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = message;
    });
  }

  Future<void> _writeToLocale() async {
    final uri = privacyMailto(ref.read(privacyContactEmailProvider));
    if (uri == null) return;
    final ok = await ref.read(linkOpenerProvider).open(uri);
    if (!ok && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            'Non riesco ad aprire la posta. Scrivi a ${ref.read(privacyContactEmailProvider)}.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(riderAccessProvider).profile;
    final theme = Theme.of(context);
    final mailto = privacyMailto(ref.watch(privacyContactEmailProvider));
    final name = profile?.fullName?.trim().isNotEmpty == true
        ? profile!.fullName!.trim()
        : 'Rider';
    return Scaffold(
      appBar: AppBar(title: const Text('Profilo')),
      body: SafeArea(
        // Non una lista pigra: tutte le voci esistono sempre (lettori di schermo, «Esci» raggiungibile).
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                key: const Key('profile-card'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    children: [
                      ListTile(
                        key: const Key('profile-name'),
                        leading: const Icon(Icons.person_outline),
                        title: Text(name),
                        subtitle: const Text('Nome'),
                      ),
                      if (profile?.email != null &&
                          profile!.email!.trim().isNotEmpty)
                        ListTile(
                          key: const Key('profile-email'),
                          leading: const Icon(Icons.mail_outline),
                          title: Text(profile.email!.trim()),
                          subtitle: const Text(
                            'Email (non si può cambiare qui)',
                          ),
                        ),
                      const ListTile(
                        key: Key('profile-version'),
                        leading: Icon(Icons.info_outline),
                        title: Text('Versione $appVersionName'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const _NotificationsCard(),
              const SizedBox(height: 16),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      key: const Key('profile-privacy'),
                      minTileHeight: 56,
                      leading: const Icon(Icons.privacy_tip_outlined),
                      title: const Text('Informativa privacy per i rider'),
                      subtitle: const Text('Cosa condividi e quando'),
                      trailing: const ExcludeSemantics(
                        child: Icon(Icons.chevron_right),
                      ),
                      onTap: () => context.go('/profile/privacy'),
                    ),
                    ListTile(
                      key: const Key('profile-battery'),
                      minTileHeight: 56,
                      leading: const Icon(Icons.battery_charging_full_outlined),
                      title: const Text('Batteria e impostazioni'),
                      subtitle: const Text('Come far funzionare bene l\'app'),
                      trailing: const ExcludeSemantics(
                        child: Icon(Icons.chevron_right),
                      ),
                      onTap: () => context.go('/profile/battery'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Card(
                key: const Key('profile-data'),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          'I tuoi dati',
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Per avere una copia dei tuoi dati o per farli cancellare, scrivi o parla con il locale. '
                        'Da questa app non si può fare da soli.',
                      ),
                      if (mailto != null) ...[
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 56,
                          child: OutlinedButton.icon(
                            key: const Key('profile-write'),
                            onPressed: _writeToLocale,
                            icon: const Icon(Icons.mail_outline),
                            label: const Text('Scrivi al locale'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (_error != null) ...[
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    key: const Key('profile-error'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              SizedBox(
                height: 56,
                child: OutlinedButton(
                  key: const Key('profile-signout'),
                  onPressed: _busy ? null : _signOut,
                  child: Text(_busy ? 'Un momento…' : 'Esci'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _ExitChoice { cancel, leave, closeAndLeave }

/// Stato delle notifiche, in parole. Con il permesso negato c'è «Apri impostazioni».
class _NotificationsCard extends ConsumerWidget {
  const _NotificationsCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pushAvailable = ref.watch(messagingFacadeProvider) != null;
    final permission = ref.watch(notificationPermissionProvider).value;
    final theme = Theme.of(context);
    final String text;
    Widget? action;
    if (!pushAvailable) {
      text =
          'Non attive su questa installazione: non sentirai le nuove consegne.';
    } else {
      switch (permission) {
        case PushPermission.granted:
          text = 'Attive: sentirai le nuove consegne.';
        case PushPermission.denied:
          text = 'Disattivate: non sentirai le nuove consegne. Riattivale dalle impostazioni del telefono.';
          action = SizedBox(
            height: 56,
            child: OutlinedButton.icon(
              key: const Key('profile-notifications-settings'),
              onPressed: () =>
                  unawaited(ref.read(positionSourceProvider).openAppSettings()),
              icon: const Icon(Icons.settings_outlined),
              label: const Text('Apri impostazioni'),
            ),
          );
        case PushPermission.unknown:
          text = 'Non ancora attivate: non sentirai le nuove consegne.';
          action = SizedBox(
            height: 56,
            child: FilledButton(
              key: const Key('profile-notifications-enable'),
              onPressed: () async {
                await ref.read(pushTokenSourceProvider).requestPermission();
                ref.invalidate(notificationPermissionProvider);
              },
              child: const Text('Attiva le notifiche'),
            ),
          );
        case PushPermission.notApplicable:
          text = 'Non attive su questa installazione: non sentirai le nuove consegne.';
        case null:
          text = 'Controllo…';
      }
    }
    return Card(
      key: const Key('profile-notifications'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text('Notifiche', style: theme.textTheme.titleMedium),
            ),
            const SizedBox(height: 8),
            Text(text, key: const Key('profile-notifications-status')),
            if (action != null) ...[const SizedBox(height: 12), action],
          ],
        ),
      ),
    );
  }
}
