import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/load_errors.dart';
import '../menu/menu_providers.dart';
import '../widgets/states.dart';
import 'location_card.dart';
import 'location_choice_card.dart';

/// Scheda «Sedi» della barra in basso: stesse schede grandi della prima schermata per
/// cambiare sede (si torna alla home della nuova sede) e, sotto, indirizzo, orari e stato
/// della sede scelta.
class SediPage extends ConsumerWidget {
  const SediPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locations = ref.watch(locationsProvider);
    final current = ref.watch(currentLocationProvider).value;
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: locations.when(
          skipLoadingOnRefresh: true,
          loading: () => const LoadingView(label: 'Caricamento delle sedi'),
          error: (e, _) =>
              ErrorView(message: describeLoadError(e), onRetry: () => ref.invalidate(locationsProvider)),
          data: (cached) => RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(locationsProvider);
              try {
                await ref.read(locationsProvider.future);
              } catch (_) {}
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    'SEDI',
                    style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w900, letterSpacing: 2),
                  ),
                ),
                const SizedBox(height: 12),
                if (cached.staleNotice != null) ...[
                  NoticeCard(text: cached.staleNotice!, icon: Icons.cloud_off),
                  const SizedBox(height: 12),
                ],
                for (final l in orderedForChoice(cached.data)) ...[
                  LocationChoiceCard(
                    key: Key('sede-${l.id}'),
                    location: l,
                    height: 190,
                    selected: l.id == current?.id,
                    onTap: () async {
                      await ref.read(selectedLocationIdProvider.notifier).select(l.id);
                      if (context.mounted) context.go('/');
                    },
                  ),
                  const SizedBox(height: 12),
                ],
                if (current != null) ...[
                  const SizedBox(height: 4),
                  Text('La tua sede', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  LocationCard(location: current),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
