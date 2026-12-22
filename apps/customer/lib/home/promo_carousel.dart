import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../menu/menu_models.dart';
import '../news/campaigns_repository.dart';
import '../news/news_repository.dart';
import '../widgets/remote_image.dart';
import 'location_brand.dart';

/// Una diapositiva del carosello: promozione, novità o avviso già pubblicati.
class PromoSlide {
  const PromoSlide({required this.id, required this.kind, required this.title, this.imageUrl, required this.route});

  final String id;
  final PromoKind kind;
  final String title;
  final String? imageUrl;

  /// Pagina di dettaglio (`/promo/:id` o `/news/:id`).
  final String route;
}

enum PromoKind {
  promo('PROMO', 'Promozione'),
  news('NOVITÀ', 'Novità'),
  info('AVVISO', 'Avviso');

  const PromoKind(this.badge, this.spoken);

  final String badge;
  final String spoken;
}

/// Al massimo [maxSlides] diapositive: prima le promozioni, poi le novità, poi gli avvisi
/// (ognuno dal più recente, come arrivano dai repository).
List<PromoSlide> buildSlides({
  List<Campaign> campaigns = const [],
  List<NewsItem> news = const [],
  int maxSlides = 6,
}) {
  final slides = [
    for (final c in campaigns)
      if (c.isPromotion)
        PromoSlide(id: c.id, kind: PromoKind.promo, title: c.title, imageUrl: c.imageUrl, route: '/promo/${c.id}'),
    for (final n in news)
      PromoSlide(id: n.id, kind: PromoKind.news, title: n.title, imageUrl: n.imageUrl, route: '/news/${n.id}'),
    for (final c in campaigns)
      if (!c.isPromotion)
        PromoSlide(id: c.id, kind: PromoKind.info, title: c.title, imageUrl: c.imageUrl, route: '/promo/${c.id}'),
  ];
  return slides.take(maxSlides).toList();
}

const _carouselHeight = 176.0;

/// Carosello scorrevole in cima alla home. I dati sono quelli già letti dall'app (promozioni
/// e avvisi, novità della sede); senza nulla da mostrare compare un banner col logo della sede.
class PromoCarousel extends ConsumerWidget {
  const PromoCarousel({super.key, required this.location});

  final Location location;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final campaigns = ref.watch(campaignsProvider);
    final news = ref.watch(newsListProvider(location.id));
    // Mentre si legge, e se entrambe le letture falliscono, resta il banner col logo: il
    // carosello è un di più, non deve mai bloccare la home.
    final slides = buildSlides(campaigns: campaigns.value ?? const [], news: news.value ?? const []);
    if (slides.isEmpty) {
      final loading = campaigns.isLoading || news.isLoading;
      return LogoBanner(location: location, loading: loading);
    }
    return _Slides(slides: slides);
  }
}

/// Banner di riserva col logo della sede.
class LogoBanner extends StatelessWidget {
  const LogoBanner({super.key, required this.location, this.loading = false});

  final Location location;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final brand = LocationBrand.of(location);
    final theme = Theme.of(context);
    return Container(
      key: Key(loading ? 'home-carousel-loading' : 'home-carousel-empty'),
      height: _carouselHeight,
      decoration: BoxDecoration(
        color: BrandColors.grayDark,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: brand.accent, width: 2),
      ),
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Expanded(flex: 5, child: Center(child: LocationLogo(brand: brand))),
          const SizedBox(width: 12),
          Expanded(
            flex: 5,
            child: Text(
              loading ? 'Un attimo…' : 'Novità e promozioni in arrivo',
              style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900, color: brand.accent),
            ),
          ),
        ],
      ),
    );
  }
}

class _Slides extends StatefulWidget {
  const _Slides({required this.slides});

  final List<PromoSlide> slides;

  @override
  State<_Slides> createState() => _SlidesState();
}

class _SlidesState extends State<_Slides> {
  final _controller = PageController(viewportFraction: 0.92);
  int _page = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final slides = widget.slides;
    return Column(
      key: const Key('home-carousel'),
      children: [
        SizedBox(
          height: _carouselHeight,
          child: PageView.builder(
            controller: _controller,
            itemCount: slides.length,
            onPageChanged: (i) => setState(() => _page = i),
            itemBuilder: (context, i) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              // Le diapositive solo intraviste ai bordi non sono bersagli da toccare (troppo
              // strette) né per i lettori di schermo: si arriva scorrendo, e la pagina corrente si annuncia.
              child: ExcludeSemantics(
                excluding: i != _page,
                child: _SlideCard(slide: slides[i], index: i, total: slides.length),
              ),
            ),
          ),
        ),
        if (slides.length > 1) ...[
          const SizedBox(height: 8),
          ExcludeSemantics(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < slides.length; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == _page ? 22 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: i == _page ? BrandColors.yellow : BrandColors.whiteDim.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _SlideCard extends StatelessWidget {
  const _SlideCard({required this.slide, required this.index, required this.total});

  final PromoSlide slide;
  final int index;
  final int total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final promo = slide.kind == PromoKind.promo;
    final badgeBg = switch (slide.kind) {
      PromoKind.promo => BrandColors.yellow,
      PromoKind.news => BrandColors.orange,
      PromoKind.info => BrandColors.white,
    };
    final fallbackBg = promo ? BrandColors.orange : BrandColors.gray;
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: '${slide.kind.spoken}: ${slide.title}. ${index + 1} di $total',
      onTap: () => context.push(slide.route),
      child: Material(
        key: Key('slide-${slide.id}'),
        color: fallbackBg,
        borderRadius: BorderRadius.circular(28),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push(slide.route),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (RemoteImage.isUsable(slide.imageUrl))
                ExcludeSemantics(
                  child: RemoteImage(url: slide.imageUrl, semanticLabel: '', height: _carouselHeight, borderRadius: 0),
                )
              else
                Center(
                  child: ExcludeSemantics(
                    child: Icon(
                      promo ? Icons.local_offer : Icons.campaign,
                      size: 110,
                      color: (promo ? BrandColors.black : BrandColors.yellow).withValues(alpha: 0.35),
                    ),
                  ),
                ),
              // Velo scuro in basso: il titolo bianco resta leggibile su qualunque foto.
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x00000000), Color(0xE6000000)],
                    stops: [0.35, 1],
                  ),
                ),
              ),
              Positioned(
                left: 14,
                top: 14,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(8)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    child: Text(
                      slide.kind.badge,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: BrandColors.black,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 14,
                child: Text(
                  slide.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge?.copyWith(color: BrandColors.white, fontWeight: FontWeight.w900),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
