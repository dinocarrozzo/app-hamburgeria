import 'package:material_ui/material_ui.dart';

import '../cart/cart_count.dart';
import '../shell/coming_soon_page.dart';

/// Menu per sede (`/menu?location=<id>`). Segnaposto con struttura pronta: Blocco C.
class MenuPage extends StatelessWidget {
  const MenuPage({super.key, this.locationId});

  final String? locationId;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Menu'), actions: const [CartButton()]),
        body: const ComingSoonBody(
          message: 'Il menu delle sedi di Lequile e Lecce arriverà qui a breve.',
          icon: Icons.restaurant_menu,
        ),
      );
}
