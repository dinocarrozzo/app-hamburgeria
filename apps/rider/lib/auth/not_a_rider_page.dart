import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'auth_widgets.dart';
import 'rider_access.dart';
import 'sign_out.dart';

/// Account di un altro ruolo (cliente, staff, admin) nell'app dei rider: solo il messaggio e
/// «Esci». Nessun token push, nessuna chiamata alle RPC dei rider (piano B2).
class NotARiderPage extends ConsumerWidget {
  const NotARiderPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => AuthScaffold(
        title: 'Account non abilitato',
        children: [
          const ExcludeSemantics(child: Icon(Icons.block, size: 56)),
          const SizedBox(height: 16),
          Text('Questo account non è abilitato come rider.',
              style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          const Text('Chiedi al locale.', textAlign: TextAlign.center),
          const SizedBox(height: 24),
          FilledButton(
            key: const Key('not-rider-signout'),
            onPressed: () => ref.read(signOutProvider)(),
            child: const Text('Esci'),
          ),
        ],
      );
}

/// Il profilo non si legge (rete, server): «Riprova» o «Esci».
class AccessErrorPage extends ConsumerWidget {
  const AccessErrorPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => AuthScaffold(
        title: 'Profilo non caricato',
        children: [
          const ExcludeSemantics(child: Icon(Icons.cloud_off_outlined, size: 56)),
          const SizedBox(height: 16),
          Text('Non riesco a leggere il tuo profilo. Controlla la connessione e riprova.',
              style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
          const SizedBox(height: 24),
          FilledButton(key: const Key('access-retry'), onPressed: () => ref.invalidate(currentProfileProvider),
              child: const Text('Riprova')),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('access-signout'),
            onPressed: () => ref.read(signOutProvider)(),
            child: const Text('Esci'),
          ),
        ],
      );
}
