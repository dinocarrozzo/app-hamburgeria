import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/account_gate.dart';
import '../auth/session.dart';
import '../brand.dart';
import '../cart/cart_count.dart';

/// Home. Struttura pronta: selettore di sede, stato, novità, promozioni e fedeltà
/// arrivano nel Blocco C; qui il banner di registrazione per gli ospiti e l'accesso al menu.
class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final guest = ref.watch(sessionStatusProvider) != SessionStatus.signedIn;
    return Scaffold(
      appBar: AppBar(
        title: const BrandWordmark(size: 20, onDark: true),
        actions: const [CartButton()],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (guest) const RegisterBanner(),
          if (guest) const SizedBox(height: 16),
          Card(
            child: ListTile(
              key: const Key('home-menu'),
              leading: const Icon(Icons.restaurant_menu),
              title: const Text('Guarda il menu'),
              subtitle: const Text('Panini, contorni e bibite delle nostre sedi'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.go('/menu'),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.campaign_outlined),
              title: const Text('Novità e promozioni'),
              subtitle: const Text('Presto qui le ultime notizie del locale'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Banner per gli ospiti (piano C2).
class RegisterBanner extends StatelessWidget {
  const RegisterBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: const Key('register-banner'),
      color: scheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Registrati per ordinare a Lequile, accumulare punti e ricevere le novità',
              style: TextStyle(color: scheme.onPrimaryContainer, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(onPressed: () => context.go('/signup'), child: const Text('Registrati')),
                OutlinedButton(onPressed: () => context.go('/login'), child: const Text('Accedi')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
