import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../cart/cart_count.dart';
import '../core/load_errors.dart';
import '../core/current_time.dart';
import '../home/location_switcher.dart';
import '../widgets/price_text.dart';
import '../widgets/remote_image.dart';
import '../widgets/states.dart';
import 'location_status.dart';
import 'menu_models.dart';
import 'menu_providers.dart';
import 'menu_sections.dart';

/// Menu per sede (`/menu?location=<id>`, piano C2): categorie a schede, prodotti con foto,
/// prezzo e descrizione; avviso fisso per la sede di sola consultazione (nessun pulsante
/// di aggiunta) e per la copia offline.
///
/// La sede mostrata è SEMPRE quella scelta (`selectedLocationIdProvider`, la stessa della
/// home). `?location=<id>` arriva solo da un collegamento o dal pulsante della home: se la
/// sede esiste diventa la scelta e l'indirizzo torna `/menu` (così la scheda Menu, che
/// ricorda il proprio indirizzo, non riporta una sede vecchia). Sede sconosciuta
/// nell'indirizzo -> si resta sulla sede scelta.
class MenuPage extends ConsumerWidget {
  const MenuPage({super.key, this.locationId, this.section});

  final String? locationId;

  /// Solo le categorie di questa parte del menu (tessere «Special» e «Dolci» della home);
  /// null = tutto il menu.
  final MenuSection? section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locations = ref.watch(locationsProvider);
    final selected = ref.watch(selectedLocationIdProvider);
    final requested = locationId;
    final known = requested != null && (locations.value?.data.any((l) => l.id == requested) ?? false);
    if (known) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await ref.read(selectedLocationIdProvider.notifier).select(requested);
        if (context.mounted && GoRouterState.of(context).uri.queryParameters['location'] == requested) {
          context.go(section == null ? '/menu' : '/menu?section=${section!.param}');
        }
      });
    }
    final location = locations.whenData((c) => pickLocation(c.data, known ? requested : selected)).value;
    return Scaffold(
      appBar: AppBar(
        title: Text(location == null ? (section?.title ?? 'Menu') : '${section?.title ?? 'Menu'} · ${location.name}'),
        actions: const [CartButton()],
      ),
      body: locations.when(
        skipLoadingOnRefresh: true,
        loading: () => const LoadingView(label: 'Caricamento del menu'),
        error: (e, _) => ErrorView(message: describeLoadError(e), onRetry: () => ref.invalidate(locationsProvider)),
        data: (cached) => location == null
            ? const EmptyView(message: 'Nessuna sede disponibile al momento', icon: Icons.restaurant_menu)
            : _LocationMenu(
                key: ValueKey(location.id),
                location: location,
                section: section,
                switcher: LocationSwitcher(locations: cached.data, currentId: location.id),
              ),
      ),
    );
  }
}

class _LocationMenu extends ConsumerWidget {
  const _LocationMenu({super.key, required this.location, required this.switcher, this.section});

  final Location location;
  final MenuSection? section;
  final Widget switcher;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final menu = ref.watch(menuProvider(location.id));
    final status = locationStatus(location, ref.watch(currentTimeProvider));
    final header = <Widget>[
      switcher,
      if (status.orderingNotice != null)
        NoticeCard(
          key: Key('menu-notice-${status.ordering.name}'),
          text: status.orderingNotice!,
          icon: status.ordering == OrderingState.readOnly ? Icons.menu_book_outlined : Icons.pause_circle_outline,
        ),
      if (menu.value?.staleNotice != null)
        NoticeCard(key: const Key('menu-stale'), text: menu.value!.staleNotice!, icon: Icons.cloud_off),
    ];
    final headerBox = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final w in header) Padding(padding: const EdgeInsets.only(bottom: 8), child: w)],
      ),
    );
    return menu.when(
      skipLoadingOnRefresh: true,
      loading: () => Column(
        children: [
          headerBox,
          const Expanded(child: LoadingView(label: 'Caricamento del menu')),
        ],
      ),
      error: (e, _) => Column(
        children: [
          headerBox,
          Expanded(
            child: ErrorView(message: describeLoadError(e), onRetry: () => ref.invalidate(menuProvider(location.id))),
          ),
        ],
      ),
      data: (cached) {
        final nonEmpty = [
          for (final c in cached.data.categories)
            if (c.products.isNotEmpty) c,
        ];
        final categories = section == null ? nonEmpty : [for (final c in nonEmpty) if (section!.matches(c)) c];
        if (categories.isEmpty && nonEmpty.isNotEmpty && section != null) {
          // La sede non ha questa parte del menu (es. «Dolci» a Lecce): lo si dice e si offre il menu intero.
          return Column(
            children: [
              headerBox,
              Expanded(
                child: Center(
                  key: const Key('menu-section-empty'),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Nel menu di ${location.name} non ci sono ${section!.title}', textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        FilledButton(
                          key: const Key('menu-section-all'),
                          onPressed: () => context.go('/menu'),
                          child: const Text('Vedi tutto il menu'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        }
        if (categories.isEmpty) {
          return Column(
            children: [
              headerBox,
              const Expanded(
                child: EmptyView(message: 'Il menu di questa sede è vuoto per ora', icon: Icons.restaurant_menu),
              ),
            ],
          );
        }
        return DefaultTabController(
          key: ValueKey(categories.map((c) => c.id).join()),
          length: categories.length,
          child: NestedScrollView(
            headerSliverBuilder: (context, _) => [
              SliverToBoxAdapter(child: headerBox),
              SliverToBoxAdapter(
                child: TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  tabs: [for (final c in categories) Tab(text: c.name)],
                ),
              ),
            ],
            body: TabBarView(
              children: [
                for (final c in categories)
                  RefreshIndicator(
                    onRefresh: () async {
                      ref.invalidate(menuProvider(location.id));
                      try {
                        await ref.read(menuProvider(location.id).future);
                      } catch (_) {}
                    },
                    child: ListView.builder(
                      key: PageStorageKey('menu-${location.id}-${c.id}'),
                      padding: const EdgeInsets.all(12),
                      itemCount: c.products.length,
                      itemBuilder: (context, i) => ProductTile(product: c.products[i], locationId: location.id),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Prodotto nell'elenco: foto, nome, descrizione breve, prezzo. Il tocco apre la scheda;
/// nessun pulsante di aggiunta nell'elenco (si aggiunge dalla scheda, se la sede lo consente).
class ProductTile extends StatelessWidget {
  const ProductTile({super.key, required this.product, required this.locationId});

  final MenuProduct product;
  final String locationId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: InkWell(
        key: Key('product-${product.id}'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => context.push('/product/${product.id}?location=$locationId'),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              RemoteImage(url: product.imageUrl, semanticLabel: 'Foto di ${product.name}', width: 72, height: 72),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(product.name, style: theme.textTheme.titleMedium),
                    if (product.description != null && product.description!.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          product.description!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    const SizedBox(height: 6),
                    PriceText(product.priceCents, style: theme.textTheme.titleSmall),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
