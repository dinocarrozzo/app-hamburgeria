import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/account_gate.dart';
import '../auth/session.dart';
import '../cart/cart_count.dart';
import '../consent/consent_sheet.dart';

/// Scheda «Altro»: tutto ciò che non sta nella home, a un tocco. Ordini, profilo e impostazioni,
/// carrello, novità, punti, informative; per gli ospiti anche accesso e registrazione.
class AltroPage extends ConsumerWidget {
  const AltroPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(sessionStatusProvider) == SessionStatus.signedIn;
    final cart = ref.watch(cartItemCountProvider);
    final theme = Theme.of(context);
    if (signedIn && ref.watch(promoAfterLoginProvider)) {
      // l'ospite aveva toccato «Attiva le promo»: dopo l'accesso si apre la finestra del consenso
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted || !ref.read(promoAfterLoginProvider)) return;
        ref.read(promoAfterLoginProvider.notifier).set(false);
        unawaited(showConsentSheet(context));
      });
    }
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          children: [
            Semantics(
              header: true,
              child: Text(
                'ALTRO',
                style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w900, letterSpacing: 2),
              ),
            ),
            const SizedBox(height: 12),
            const ActivatePromoButton(),
            if (!signedIn) ...[
              _Entry(
                tileKey: const Key('altro-login'),
                icon: Icons.login,
                title: 'Accedi',
                subtitle: 'Per ordinare e vedere i tuoi punti',
                onTap: () => context.go('/login'),
              ),
              _Entry(
                tileKey: const Key('altro-signup'),
                icon: Icons.person_add_alt,
                title: 'Registrati',
                onTap: () => context.go('/signup'),
              ),
            ],
            _Entry(
              tileKey: const Key('altro-orders'),
              icon: Icons.receipt_long,
              title: 'Ordini',
              subtitle: 'I tuoi ordini e dove sono',
              onTap: () => context.go('/orders'),
            ),
            _Entry(
              tileKey: const Key('altro-profile'),
              icon: Icons.person,
              title: 'Profilo e impostazioni',
              subtitle: 'Dati, notifiche, i tuoi diritti',
              onTap: () => context.go('/profile'),
            ),
            _Entry(
              tileKey: const Key('altro-cart'),
              icon: Icons.shopping_cart,
              title: 'Carrello',
              subtitle: switch (cart) {
                0 => 'Vuoto',
                1 => '1 articolo',
                _ => '$cart articoli',
              },
              onTap: () => context.push('/cart'),
            ),
            _Entry(
              tileKey: const Key('altro-news'),
              icon: Icons.campaign,
              title: 'Novità e promozioni',
              onTap: () => context.push('/news'),
            ),
            _Entry(
              tileKey: const Key('altro-loyalty'),
              icon: Icons.stars,
              title: 'Fidelity card',
              subtitle: 'Punti e premi',
              onTap: () => context.push('/loyalty'),
            ),
            const SizedBox(height: 8),
            _Entry(
              tileKey: const Key('altro-privacy'),
              icon: Icons.privacy_tip_outlined,
              title: 'Informativa sulla privacy',
              onTap: () => context.push('/privacy'),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('altro-notification-status'),
                onPressed: () => context.push('/notification-status'),
                child: const Text('Problemi con le notifiche?'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry({required this.tileKey, required this.icon, required this.title, this.subtitle, required this.onTap});

  final Key tileKey;
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        key: tileKey,
        minTileHeight: 72,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        leading: ExcludeSemantics(child: Icon(icon, size: 32, color: theme.colorScheme.primary)),
        title: Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        subtitle: subtitle == null ? null : Text(subtitle!),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}
