import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/account_gate.dart';
import '../auth/session.dart';
import '../auth/sign_out.dart';
import '../core/errors.dart';
import '../core/load_errors.dart';
import 'export_data.dart';
import 'profile_repository.dart';
import '../consent/consent_sheet.dart';
import '../push/notification_permission.dart';

/// Profilo. Ospite: invito ad accedere. Registrato: dati (modificabili), notifiche,
/// promozioni, «Scarica i miei dati», informativa, «Esci» ed «Elimina account» (solo clienti).
class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key});

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  bool _signingOut = false;
  bool _exporting = false;

  Future<void> _export() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final data = await ref.read(profileRepositoryProvider).exportData();
      await ref.read(dataSharerProvider).share(
            fileName: exportFileName,
            bytes: exportBytes(data),
            mimeType: 'application/json',
          );
    } catch (e) {
      debugPrint('Esportazione non riuscita (${e.runtimeType})');
      messenger.showSnackBar(
        SnackBar(content: Text(isNetworkError(e) ? networkErrorMessage : genericErrorMessage)),
      );
    }
    if (mounted) setState(() => _exporting = false);
  }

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
          if (status == SessionStatus.signedIn) const PromotionsRow(),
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
          leading: CircularProgressIndicator(semanticsLabel: 'Caricamento del profilo'),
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
          trailing: TextButton(
            key: const Key('profile-edit'),
            onPressed: () => context.go('/profile/edit'),
            child: const Text('Modifica'),
          ),
        ),
      ),
      const SizedBox(height: 8),
      const NotificationsTile(),
      ListTile(
        leading: const Icon(Icons.receipt_long),
        title: const Text('I miei ordini'),
        onTap: () => context.go('/orders'),
      ),
      ListTile(
        key: const Key('profile-export'),
        leading: _exporting
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2, semanticsLabel: 'Preparo i tuoi dati'),
              )
            : const Icon(Icons.download_outlined),
        title: const Text('Scarica i miei dati'),
        subtitle: const Text('Un file con profilo, ordini, punti e scelte sulle promozioni'),
        enabled: !_exporting,
        onTap: _export,
      ),
      ListTile(
        key: const Key('profile-signout'),
        leading: _signingOut
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2, semanticsLabel: 'Uscita in corso'),
              )
            : const Icon(Icons.logout),
        title: const Text('Esci'),
        enabled: !_signingOut,
        onTap: _signOut,
      ),
      if (profile.value?.isCustomer ?? false)
        ListTile(
          key: const Key('profile-delete'),
          leading: Icon(Icons.delete_forever_outlined, color: Theme.of(context).colorScheme.error),
          title: const Text('Elimina account'),
          onTap: () => context.go('/profile/delete'),
        ),
    ];
  }
}
