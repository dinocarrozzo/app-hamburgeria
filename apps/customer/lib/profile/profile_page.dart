import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/account_gate.dart';
import '../auth/session.dart';
import '../auth/sign_out.dart';
import '../core/errors.dart';
import '../consent/consent_sheet.dart';
import '../push/notification_permission.dart';

/// Profilo. Ospite: invito ad accedere. Registrato: nome, email, informativa, uscita.
/// Modifica dei dati, notifiche, consenso, esportazione ed eliminazione: Blocco E.
class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key});

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  bool _signingOut = false;

  Future<void> _signOut() async {
    if (_signingOut) return;
    setState(() => _signingOut = true);
    final ok = await ref.read(signOutProvider)();
    if (!mounted) return;
    setState(() => _signingOut = false);
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Uscita non riuscita: controlla la connessione e riprova')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(sessionStatusProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Profilo')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (status == SessionStatus.signedIn) ..._signedIn(context) else ..._guest(context),
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.privacy_tip_outlined),
            title: const Text('Informativa privacy'),
            onTap: () => context.push('/privacy'),
          ),
        ],
      ),
    );
  }

  List<Widget> _guest(BuildContext context) => [
        const Text('Non hai fatto l\'accesso.', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        const Text('Accedi o crea un account per ordinare, seguire i tuoi ordini e raccogliere punti.'),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('profile-login'),
          onPressed: () => context.go(loginLocation('/profile')),
          child: const Text('Accedi'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => context.go('/signup?next=%2Fprofile'),
          child: const Text('Crea un account'),
        ),
      ];

  List<Widget> _signedIn(BuildContext context) {
    final profile = ref.watch(currentCustomerProvider);
    return [
      profile.when(
        loading: () => const ListTile(
          leading: CircularProgressIndicator(),
          title: Text('Carico il profilo…'),
        ),
        error: (_, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(genericErrorMessage),
            TextButton(
              onPressed: () => ref.invalidate(currentCustomerProvider),
              child: const Text('Riprova'),
            ),
          ],
        ),
        data: (p) => ListTile(
          key: const Key('profile-card'),
          leading: const Icon(Icons.person_outline),
          title: Text((p?.fullName?.trim().isNotEmpty ?? false) ? p!.fullName! : 'Il tuo account'),
          subtitle: Text([p?.email, p?.phone].whereType<String>().join('\n')),
        ),
      ),
      const SizedBox(height: 8),
      const NotificationsTile(),
      const PromotionsTile(),
      ListTile(
        leading: const Icon(Icons.receipt_long),
        title: const Text('I miei ordini'),
        onTap: () => context.go('/orders'),
      ),
      ListTile(
        key: const Key('profile-signout'),
        leading: _signingOut
            ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.logout),
        title: const Text('Esci'),
        enabled: !_signingOut,
        onTap: _signOut,
      ),
    ];
  }
}
