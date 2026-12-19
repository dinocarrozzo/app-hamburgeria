import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/rider_access.dart';
import '../auth/sign_out.dart';

/// Profilo minimo: chi è collegato e «Esci». Il Blocco E aggiunge sede, permessi, informativa
/// e il blocco dell'uscita con una consegna in corso.
class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key});

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  bool _busy = false;
  String? _error;

  Future<void> _signOut() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await ref.read(signOutProvider)();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!ok) _error = 'Uscita non riuscita: controlla la connessione e riprova';
    });
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(riderAccessProvider).profile;
    return Scaffold(
      appBar: AppBar(title: const Text('Profilo')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              key: const Key('profile-card'),
              child: ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(profile?.fullName?.trim().isNotEmpty == true ? profile!.fullName! : 'Rider'),
                subtitle: profile?.email == null ? null : Text(profile!.email!),
              ),
            ),
            const SizedBox(height: 16),
            if (_error != null) ...[
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              const SizedBox(height: 8),
            ],
            OutlinedButton(
              key: const Key('profile-signout'),
              onPressed: _busy ? null : _signOut,
              child: const Text('Esci'),
            ),
          ],
        ),
      ),
    );
  }
}
