import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/account_gate.dart';
import '../auth/session.dart';
import '../consent/consent_sheet.dart';
import '../core/current_time.dart';
import '../core/load_errors.dart';
import '../loyalty/loyalty_models.dart';
import '../loyalty/loyalty_repository.dart';
import '../menu/location_status.dart';
import '../menu/menu_models.dart';
import '../menu/menu_providers.dart';
import '../menu/menu_sections.dart';
import '../news/campaigns_repository.dart';
import '../news/news_repository.dart';
import '../widgets/states.dart';
import 'home_tiles.dart';
import 'location_brand.dart';
import 'location_card.dart';
import 'promo_carousel.dart';
import 'register_banner.dart';
import 'table_booking.dart';

export 'register_banner.dart';

/// Home (decisions §43), per la sede scelta: carosello di promozioni e novità, due tessere
/// grandi «SPECIAL» e «MENÙ», la fascia «PRENOTA UN TAVOLO» (solo se la sede ha un telefono),
/// «DOLCI» e «FIDELITY CARD». In alto il nome della sede con lo stato (aperto/chiuso, ordini).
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
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () => _refresh(ref),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
            children: [
              if (!guest) ...[const ConsentRepromptCard()],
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
                  else
                    ..._content(context, ref, current, guest),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _content(BuildContext context, WidgetRef ref, Location l, bool guest) {
    const gap = SizedBox(height: 12);
    return [
      _HomeHeader(location: l),
      gap,
      PromoCarousel(location: l),
      const SizedBox(height: 16),
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: HomeTile(
                key: const Key('home-tile-special'),
                label: 'SPECIAL',
                icon: Icons.local_fire_department,
                style: HomeTileStyle.special,
                semanticLabel: 'Special: i panini speciali',
                onTap: () => context.go('/menu?section=${MenuSection.special.param}'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: HomeTile(
                key: const Key('home-tile-menu'),
                label: 'MENÙ',
                icon: Icons.restaurant_menu,
                style: HomeTileStyle.menu,
                semanticLabel: 'Menù completo, con i panini fai da te',
                onTap: () => context.go('/menu'),
              ),
            ),
          ],
        ),
      ),
      if (telUri(l.phone) != null) ...[gap, BookTableButton(location: l)],
      gap,
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: HomeTile(
                key: const Key('home-tile-dolci'),
                label: 'DOLCI',
                icon: Icons.cake,
                style: HomeTileStyle.dolci,
                semanticLabel: 'Dolci',
                onTap: () => context.go('/menu?section=${MenuSection.dolci.param}'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: _FidelityTile(guest: guest)),
          ],
        ),
      ),
      if (guest) ...[const SizedBox(height: 16), const RegisterBanner()],
    ];
  }
}

/// Nome della sede (con logo), stato (aperto/chiuso, ordini) e pulsante per cambiarla.
class _HomeHeader extends ConsumerWidget {
  const _HomeHeader({required this.location});

  final Location location;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = locationStatus(location, ref.watch(currentTimeProvider));
    final brand = LocationBrand.of(location);
    final theme = Theme.of(context);
    final badge = status.orderingBadge;
    return Column(
      key: const Key('home-header'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            SizedBox(width: 72, height: 52, child: LocationLogo(brand: brand)),
            const SizedBox(width: 12),
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  location.name.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: brand.accent,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 3,
                  ),
                ),
              ),
            ),
            TextButton.icon(
              key: const Key('home-change-location'),
              onPressed: () => context.go('/sedi'),
              icon: const Icon(Icons.swap_horiz),
              label: const Text('Cambia'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusChip(
              key: const Key('open-status'),
              icon: status.open ? Icons.storefront : Icons.schedule,
              text: status.openLine,
            ),
            if (badge != null) StatusChip(key: const Key('ordering-badge'), icon: Icons.info_outline, text: badge),
          ],
        ),
      ],
    );
  }
}

/// «FIDELITY CARD»: apre la schermata punti; per chi ha l'account mostra il saldo.
class _FidelityTile extends ConsumerWidget {
  const _FidelityTile({required this.guest});

  final bool guest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    String? subtitle;
    if (guest) {
      subtitle = 'Accumula punti';
    } else {
      final b = ref.watch(loyaltyBalanceProvider).value;
      if (b != null) subtitle = 'Hai ${pointsText(b)}';
    }
    return HomeTile(
      key: const Key('home-tile-fidelity'),
      label: 'FIDELITY\nCARD',
      icon: Icons.stars,
      style: HomeTileStyle.fidelity,
      subtitle: subtitle,
      semanticLabel: subtitle == null ? 'Fidelity card, punti e premi' : 'Fidelity card. $subtitle',
      onTap: () => context.push('/loyalty'),
    );
  }
}
