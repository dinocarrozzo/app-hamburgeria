import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../cart/cart_count.dart';
import '../menu/menu_providers.dart';

/// Barra in basso: Home, Sedi, Altro (decisions §43). Dietro le tre schede ci sono sei
/// sezioni che conservano ciascuna il proprio stato (StatefulShellRoute.indexedStack):
/// le altre tre (menu, ordini, profilo) si aprono da Home e da «Altro» e restano sotto la
/// scheda che le ha aperte (menu -> Home; ordini e profilo -> Altro).
///
/// Il pulsante del carrello fluttuante compare solo sulla Home e solo nella sede dove si ordina (Lequile).
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  /// Indici delle sezioni nel router.
  static const homeBranch = 0;
  static const sediBranch = 1;
  static const altroBranch = 2;
  static const menuBranch = 3;
  static const ordersBranch = 4;
  static const profileBranch = 5;

  static const destinations = [
    NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
    NavigationDestination(icon: Icon(Icons.storefront_outlined), selectedIcon: Icon(Icons.storefront), label: 'Sedi'),
    NavigationDestination(icon: Icon(Icons.menu), selectedIcon: Icon(Icons.menu), label: 'Altro'),
  ];

  /// Scheda evidenziata per la sezione aperta.
  static int tabFor(int branch) => switch (branch) {
        homeBranch || menuBranch => 0,
        sediBranch => 1,
        _ => 2,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = tabFor(navigationShell.currentIndex);
    final canOrder = ref.watch(currentLocationProvider).value?.ordersSupported ?? false;
    // Solo sulla Home (come nel disegno del titolare): altrove il carrello è nella barra del
    // menu e nell'elenco di «Altro», e il pulsante coprirebbe il contenuto.
    final showCart = canOrder && navigationShell.currentIndex == homeBranch;
    return PopScope(
      // Dalle sezioni diverse dalla Home il tasto Indietro di Android torna alla Home
      // (invece di chiudere l'app); le pagine interne (es. dettaglio ordine) si chiudono prima.
      canPop: navigationShell.currentIndex == homeBranch || GoRouter.of(context).canPop(),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) navigationShell.goBranch(homeBranch);
      },
      child: Scaffold(
        body: navigationShell,
        floatingActionButton: showCart ? const CartFab() : null,
        bottomNavigationBar: NavigationBar(
          selectedIndex: tab,
          destinations: destinations,
          onDestinationSelected: (index) => navigationShell.goBranch(
            index,
            // Toccare di nuovo la scheda attiva torna alla sua prima schermata.
            initialLocation: index == tab,
          ),
        ),
      ),
    );
  }
}

/// Carrello fluttuante con il numero di articoli.
class CartFab extends ConsumerWidget {
  const CartFab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(cartItemCountProvider);
    final label = switch (count) {
      0 => 'Carrello vuoto',
      1 => 'Carrello, 1 articolo',
      _ => 'Carrello, $count articoli',
    };
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: label,
      onTap: () => context.push('/cart'),
      child: FloatingActionButton(
        key: const Key('cart-fab'),
        heroTag: null,
        tooltip: label,
        backgroundColor: BrandColors.orange,
        foregroundColor: BrandColors.black,
        shape: const CircleBorder(),
        onPressed: () => context.push('/cart'),
        child: Badge(
          isLabelVisible: count > 0,
          label: Text('$count'),
          backgroundColor: BrandColors.white,
          textColor: BrandColors.black,
          child: const Icon(Icons.shopping_cart, size: 30),
        ),
      ),
    );
  }
}
