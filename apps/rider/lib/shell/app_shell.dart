import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/key_value_store.dart';
import '../push/messaging_facade.dart';
import '../push/notification_permission.dart';
import '../push/push_token_source.dart';
import '../shift/shift_controller.dart';
import '../tracking/tracking_controller.dart';

/// Barra in basso: Consegne, Turno, Profilo (piano B4). Ogni sezione conserva il proprio stato
/// (StatefulShellRoute.indexedStack). In cima, il riquadro fisso «Notifiche non attive» se le
/// notifiche non funzionano. Alla prima apertura, se il permesso di notifica non è ancora stato
/// dato, propone la pagina di spiegazione (una volta per telefono).
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  static const destinations = [
    NavigationDestination(
        icon: Icon(Icons.delivery_dining_outlined), selectedIcon: Icon(Icons.delivery_dining), label: 'Consegne'),
    NavigationDestination(icon: Icon(Icons.schedule_outlined), selectedIcon: Icon(Icons.schedule), label: 'Turno'),
    NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profilo'),
  ];

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_maybePrompt()));
  }

  Future<void> _maybePrompt() async {
    if (!mounted) return;
    if (ref.read(messagingFacadeProvider) == null) return; // senza Firebase non c'è nulla da chiedere
    if (ref.read(keyValueStoreProvider).getString(notificationPromptDoneKey) != null) return;
    final status = await ref.read(pushTokenSourceProvider).permissionStatus();
    if (!mounted || status != PushPermission.unknown) return;
    unawaited(GoRouter.of(context).push('/notifications'));
  }

  @override
  Widget build(BuildContext context) {
    final shell = widget.navigationShell;
    // Tiene vivi turno e consegne anche con un'altra scheda aperta (avvisi, segnali, turno chiuso).
    ref.watch(shiftControllerProvider);
    // Condivisione della posizione: viva finché c'è la barra (rider collegato e abilitato).
    ref.watch(trackingControllerProvider);
    return Scaffold(
      body: Column(
        children: [
          const SafeArea(bottom: false, child: NotificationsOffBanner()),
          Expanded(child: shell),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: shell.currentIndex,
        destinations: AppShell.destinations,
        onDestinationSelected: (index) => shell.goBranch(
          index,
          // Toccare di nuovo la sezione attiva torna alla sua prima schermata.
          initialLocation: index == shell.currentIndex,
        ),
      ),
    );
  }
}
