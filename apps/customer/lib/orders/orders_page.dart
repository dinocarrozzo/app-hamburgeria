import 'package:material_ui/material_ui.dart';

import '../shell/coming_soon_page.dart';

/// Ordini del cliente (solo registrati). Segnaposto con struttura pronta: Blocco D.
class OrdersPage extends StatelessWidget {
  const OrdersPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('I miei ordini')),
        body: const ComingSoonBody(
          message: 'Qui vedrai i tuoi ordini in corso e quelli passati.',
          icon: Icons.receipt_long,
        ),
      );
}
