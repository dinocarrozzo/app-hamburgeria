import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/account_gate.dart';
import '../auth/session.dart';
import '../brand.dart';
import '../cart/cart_count.dart';
import '../consent/consent_sheet.dart';
import '../core/load_errors.dart';
import '../loyalty/loyalty_repository.dart';
import '../loyalty/loyalty_summary_card.dart';
import '../menu/menu_providers.dart';
import '../news/campaigns_repository.dart';
import '../news/news_repository.dart';
import '../news/news_widgets.dart';
import '../widgets/states.dart';
import 'location_card.dart';
import 'location_switcher.dart';
import 'register_banner.dart';

export 'register_banner.dart';

/// Home (piano C2): banner di registrazione per gli ospiti, sede scelta con stato e orari,
/// fedeltà, novità della sede, promozioni e avvisi. Ogni sezione ha i propri stati.
class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  Future<void> _refresh(WidgetRef ref) async {
    ref.invalidate(locationsProvider);
    ref.invalidate(campaignsProvider);
    ref.invalidate(loyaltyProgramProvider);
    ref.invalidate(loyaltyBalanceProvider);
    ref.invalidate(newsListProvider);
    try {
      await ref.read(locationsProvider.future);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final guest = ref.watch(sessionStatusProvider) != SessionStatus.signedIn;
    final locations = ref.watch(locationsProvider);
    final current = ref.watch(currentLocationProvider).value;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        title: const BrandWordmark(height: 56),
        actions: const [CartButton()],
      ),
      body: RefreshIndicator(
        onRefresh: () => _refresh(ref),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (guest) ...[const RegisterBanner(), const SizedBox(height: 16)],
            if (!guest) const ConsentRepromptCard(),
            ...locations.when(
              skipLoadingOnRefresh: true,
              loading: () => const [LoadingView(label: 'Caricamento delle sedi')],
              error: (e, _) => [
                Card(
                  child: ErrorView(
                    compact: true,
                    message: describeLoadError(e),
                    onRetry: () => ref.invalidate(locationsProvider),
                  ),
                ),
              ],
              data: (cached) => [
                if (cached.staleNotice != null) ...[
                  NoticeCard(text: cached.staleNotice!, icon: Icons.cloud_off),
                  const SizedBox(height: 12),
                ],
                if (current == null)
                  const EmptyView(compact: true, message: 'Nessuna sede disponibile al momento')
                else ...[
                  LocationSwitcher(locations: cached.data, currentId: current.id),
                  const SizedBox(height: 8),
                  LocationCard(location: current),
                ],
              ],
            ),
            const SizedBox(height: 8),
            const LoyaltySummaryCard(),
            const SizedBox(height: 16),
            _SectionTitle(
              title: 'Novità',
              actionLabel: 'Tutte',
              actionSemantics: 'Tutte le novità',
              onAction: () => context.push(current == null ? '/news' : '/news?location=${current.id}'),
            ),
            _NewsSection(locationId: current?.id),
            const SizedBox(height: 16),
            Text('Promozioni e avvisi', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            const _CampaignsSection(),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.actionLabel, required this.actionSemantics, required this.onAction});

  final String title;
  final String actionLabel;
  final String actionSemantics;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
          TextButton(
            onPressed: onAction,
            child: Text(actionLabel, semanticsLabel: actionSemantics),
          ),
        ],
      );
}

class _NewsSection extends ConsumerWidget {
  const _NewsSection({required this.locationId});

  final String? locationId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final news = ref.watch(newsListProvider(locationId));
    return news.when(
      skipLoadingOnRefresh: true,
      loading: () => const LoadingView(label: 'Caricamento delle novità'),
      error: (e, _) => ErrorView(
        compact: true,
        message: describeLoadError(e),
        onRetry: () => ref.invalidate(newsListProvider(locationId)),
      ),
      data: (items) => items.isEmpty
          ? const EmptyView(compact: true, message: 'Nessuna novità per ora')
          : Column(children: [for (final n in items.take(3)) NewsTile(item: n)]),
    );
  }
}

class _CampaignsSection extends ConsumerWidget {
  const _CampaignsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final campaigns = ref.watch(campaignsProvider);
    return campaigns.when(
      skipLoadingOnRefresh: true,
      loading: () => const LoadingView(label: 'Caricamento delle promozioni'),
      error: (e, _) => ErrorView(
        compact: true,
        message: describeLoadError(e),
        onRetry: () => ref.invalidate(campaignsProvider),
      ),
      data: (items) => items.isEmpty
          ? const EmptyView(compact: true, message: 'Nessuna promozione in corso')
          : Column(children: [for (final c in items.take(5)) CampaignTile(campaign: c)]),
    );
  }
}
