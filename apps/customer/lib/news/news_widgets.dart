import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/rome_time.dart';
import '../widgets/remote_image.dart';
import 'campaigns_repository.dart';
import 'news_repository.dart';

/// Voce di una novità in un elenco.
class NewsTile extends StatelessWidget {
  const NewsTile({super.key, required this.item});

  final NewsItem item;

  @override
  Widget build(BuildContext context) => Card(
        child: ListTile(
          key: Key('news-${item.id}'),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          leading: RemoteImage(url: item.imageUrl, semanticLabel: 'Immagine: ${item.title}', width: 56, height: 56),
          title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(formatRomeDate(item.publishedAt)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/news/${item.id}'),
        ),
      );
}

/// Voce di una promozione o di un avviso.
class CampaignTile extends StatelessWidget {
  const CampaignTile({super.key, required this.campaign});

  final Campaign campaign;

  @override
  Widget build(BuildContext context) => Card(
        child: ListTile(
          key: Key('promo-${campaign.id}'),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          leading: ExcludeSemantics(
            child: Icon(campaign.isPromotion ? Icons.local_offer_outlined : Icons.campaign_outlined),
          ),
          title: Text(campaign.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(campaign.isPromotion ? 'Promozione' : 'Avviso'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/promo/${campaign.id}'),
        ),
      );
}
