import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/deep_links.dart';
import '../core/load_errors.dart';
import '../core/rome_time.dart';
import '../menu/product_lookup.dart';
import '../widgets/home_fallback.dart';
import '../widgets/remote_image.dart';
import '../widgets/states.dart';
import 'campaigns_repository.dart';
import 'news_repository.dart';
import 'news_widgets.dart';

/// Elenco delle novità (`/news?location=<id>`).
class NewsListPage extends ConsumerWidget {
  const NewsListPage({super.key, this.locationId});

  final String? locationId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final news = ref.watch(newsListProvider(locationId));
    return HomeOnBack(
      child: Scaffold(
        appBar: AppBar(leading: homeLeading(context), title: const Text('Novità')),
        body: news.when(
          loading: () => const LoadingView(label: 'Caricamento delle novità'),
          error: (e, _) =>
              ErrorView(message: describeLoadError(e), onRetry: () => ref.invalidate(newsListProvider(locationId))),
          data: (items) => items.isEmpty
              ? const EmptyView(message: 'Nessuna novità per ora', icon: Icons.campaign_outlined)
              : RefreshIndicator(
                  onRefresh: () async {
                    ref.invalidate(newsListProvider(locationId));
                    try {
                      await ref.read(newsListProvider(locationId).future);
                    } catch (_) {}
                  },
                  child: ListView(
                    padding: const EdgeInsets.all(12),
                    children: [for (final n in items) NewsTile(item: n)],
                  ),
                ),
        ),
      ),
    );
  }
}

/// Dettaglio di una novità (`/news/:id`, anche da `hamburgeria://news/<id>`).
class NewsDetailPage extends ConsumerWidget {
  const NewsDetailPage({super.key, required this.newsId});

  final String newsId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = ref.watch(newsItemProvider(newsId));
    return HomeOnBack(
      child: Scaffold(
        appBar: AppBar(leading: homeLeading(context), title: const Text('Novità')),
        body: item.when(
          loading: () => const LoadingView(),
          error: (e, _) =>
              ErrorView(message: describeLoadError(e), onRetry: () => ref.invalidate(newsItemProvider(newsId))),
          data: (n) => n == null
              ? const EmptyView(message: 'Questa novità non è più disponibile', icon: Icons.campaign_outlined)
              : _Article(title: n.title, body: n.body, imageUrl: n.imageUrl, date: formatRomeDate(n.publishedAt)),
        ),
      ),
    );
  }
}

/// Promozione o avviso (`/promo/:id`, da `hamburgeria://promo/<id>`): titolo, testo,
/// immagine e, se c'è, il pulsante che segue il suo collegamento (ricontrollato con
/// [routeForLink]: un collegamento non ammesso non mostra il pulsante).
class CampaignPage extends ConsumerWidget {
  const CampaignPage({super.key, required this.campaignId});

  final String campaignId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final campaign = ref.watch(campaignProvider(campaignId));
    return HomeOnBack(
      child: Scaffold(
        appBar: AppBar(leading: homeLeading(context), title: const Text('Promozione')),
        body: campaign.when(
          loading: () => const LoadingView(),
          error: (e, _) =>
              ErrorView(message: describeLoadError(e), onRetry: () => ref.invalidate(campaignProvider(campaignId))),
          data: (c) {
            if (c == null) {
              return const EmptyView(
                message: 'Questa promozione non è più disponibile',
                icon: Icons.local_offer_outlined,
              );
            }
            final route = routeForLink(c.deepLink);
            return _Article(
              title: c.title,
              body: c.body,
              imageUrl: c.imageUrl,
              date: c.sentAt == null ? null : formatRomeDate(c.sentAt!),
              label: c.isPromotion ? 'Promozione' : 'Avviso',
              action: route == null || route.startsWith('/promo/$campaignId') ? null : _PromoAction(route: route),
            );
          },
        ),
      ),
    );
  }
}

/// Pulsante della promozione. Per un prodotto cerca la sede che lo vende (stessa ricerca della
/// scheda, `productLookupProvider`): «Ordina ora» se lì si ordina dall'app, «Vedi il prodotto»
/// se la sede è solo da consultare (o la ricerca è in corso o fallita: la scheda gestisce
/// poi l'errore); prodotto non più in vendita -> solo il messaggio.
class _PromoAction extends ConsumerWidget {
  const _PromoAction({required this.route});

  final String route;

  static final _productRoute = RegExp(r'^/product/([0-9a-f-]{36})');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    var label = _label(route);
    final productId = _productRoute.firstMatch(route)?.group(1);
    if (productId != null) {
      final found = ref.watch(productLookupProvider((productId, null)));
      if (found.hasValue) {
        final p = found.requireValue;
        if (p == null) {
          return Text('Questo prodotto non è più disponibile',
              key: const Key('promo-product-gone'), style: Theme.of(context).textTheme.titleMedium);
        }
        if (p.location.ordersSupported) label = 'Ordina ora';
      }
    }
    return FilledButton(key: const Key('promo-action'), onPressed: () => context.push(route), child: Text(label));
  }

  static String _label(String route) {
    if (route.startsWith('/product/')) return 'Vedi il prodotto';
    if (route.startsWith('/news/')) return 'Leggi la novità';
    if (route.startsWith('/menu')) return 'Guarda il menu';
    return 'Apri';
  }
}

class _Article extends StatelessWidget {
  const _Article({required this.title, required this.body, this.imageUrl, this.date, this.label, this.action});

  final String title;
  final String body;
  final String? imageUrl;
  final String? date;
  final String? label;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (RemoteImage.isUsable(imageUrl)) ...[
          RemoteImage(url: imageUrl, semanticLabel: 'Immagine: $title', height: 200, width: double.infinity),
          const SizedBox(height: 16),
        ],
        if (label != null) Text(label!, style: theme.textTheme.labelLarge),
        Text(title, style: theme.textTheme.headlineSmall),
        if (date != null) ...[const SizedBox(height: 4), Text(date!, style: theme.textTheme.bodySmall)],
        const SizedBox(height: 12),
        Text(body),
        if (action != null) ...[const SizedBox(height: 24), action!],
      ],
    );
  }
}
