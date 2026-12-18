import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Barra in basso: Home, Menu, Ordini, Profilo (piano B4). Ogni sezione conserva il proprio
/// stato (StatefulShellRoute.indexedStack). «Ordini» per un ospite porta all'accesso (redirect).
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  static const destinations = [
    NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
    NavigationDestination(
        icon: Icon(Icons.restaurant_menu_outlined), selectedIcon: Icon(Icons.restaurant_menu), label: 'Menu'),
    NavigationDestination(
        icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'Ordini'),
    NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profilo'),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
        body: navigationShell,
        bottomNavigationBar: NavigationBar(
          selectedIndex: navigationShell.currentIndex,
          destinations: destinations,
          onDestinationSelected: (index) => navigationShell.goBranch(
            index,
            // Toccare di nuovo la sezione attiva torna alla sua prima schermata.
            initialLocation: index == navigationShell.currentIndex,
          ),
        ),
      );
}
