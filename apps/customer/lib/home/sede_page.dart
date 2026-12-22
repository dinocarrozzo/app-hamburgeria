import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../core/load_errors.dart';
import '../menu/menu_providers.dart';
import '../widgets/states.dart';
import 'location_choice_card.dart';

/// Prima schermata (decisions §43): due schede grandi, Lequile e Lecce, per scegliere la
/// sede senza sbagliare. La scelta si ricorda sul telefono (`last_location_id`): chi ha già
/// scelto non la rivede e cambia sede da «Sedi».
class SedePage extends ConsumerWidget {
  const SedePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locations = ref.watch(locationsProvider);
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: locations.when(
          skipLoadingOnRefresh: true,
          loading: () => const LoadingView(label: 'Caricamento delle sedi'),
          error: (e, _) =>
              ErrorView(message: describeLoadError(e), onRetry: () => ref.invalidate(locationsProvider)),
          data: (cached) {
            final list = orderedForChoice(cached.data);
            if (list.isEmpty) {
              return const EmptyView(message: 'Nessuna sede disponibile al momento', icon: Icons.storefront);
            }
            return LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight - 40),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          'SCEGLI LA TUA SEDE',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w900,
                            letterSpacing: 2,
                            color: BrandColors.white,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Potrai cambiarla in ogni momento da «Sedi»',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(color: BrandColors.whiteDim),
                      ),
                      const SizedBox(height: 20),
                      for (final l in list) ...[
                        LocationChoiceCard(
                          key: Key('sede-${l.id}'),
                          location: l,
                          onTap: () async {
                            await ref.read(selectedLocationIdProvider.notifier).select(l.id);
                            if (context.mounted) context.go('/');
                          },
                        ),
                        const SizedBox(height: 16),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
