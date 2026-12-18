import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/auth_repository.dart';
import '../auth/session.dart';
import '../cart/cart_controller.dart';
import '../consent/consent_sheet.dart';
import '../core/errors.dart';
import '../core/key_value_store.dart';
import '../core/load_errors.dart';
import '../loyalty/loyalty_repository.dart';
import '../menu/menu_providers.dart';
import '../orders/orders_list.dart';
import '../push/push_registrar.dart';
import 'profile_repository.dart';

/// Parola da scrivere, esatta, per confermare l'eliminazione.
const deleteConfirmWord = 'ELIMINA';

/// Testo per un'eliminazione non riuscita (`delete_my_account`, 0020 e decisions §20.1).
String describeDeleteError(Object e) => switch (rpcErrorCode(e)) {
      'open_orders' => "Hai un ordine in corso: potrai eliminare l'account quando sarà concluso",
      'forbidden' => 'Questo account si gestisce dal locale',
      'account_deletion_unavailable' => 'Eliminazione non disponibile ora: riprova più tardi o contatta il locale',
      'not_authenticated' => 'Accedi di nuovo per eliminare l\'account',
      _ => isNetworkError(e) ? networkErrorMessage : genericErrorMessage,
    };

/// Eliminazione dell'account (piano E4): la registrazione del token si ferma SOLO in locale
/// (nessuna chiamata al server: la cascata di `auth.users` toglie i token, e annullarlo prima
/// della RPC perderebbe il consenso se questa viene rifiutata, MD-2), poi `delete_my_account`,
/// poi `signOut` e pulizia dei dati locali (anche se `signOut` fallisce per la rete). Se la RPC
/// fallisce non cambia nulla sul server: la registrazione riparte (stesso token, il consenso
/// resta) e l'utente resta dentro.
/// Restituisce null se riuscita, altrimenti l'errore.
Future<Object?> deleteMyAccount(Ref ref, {void Function()? beforeSignOut}) async {
  final registrar = ref.read(pushRegistrarProvider);
  final auth = ref.read(authRepositoryProvider);
  final userId = auth.currentUserId;
  registrar.stopLocal();
  try {
    await ref.read(profileRepositoryProvider).deleteAccount();
  } catch (e) {
    // Risposta persa dopo un'eliminazione riuscita: il tentativo seguente trova l'account già
    // sparito e il server risponde `not_authenticated`. L'utente non esiste più (o la sessione
    // non vale più): uscita e pulizia come dopo un successo, mai un account "fantasma".
    if (rpcErrorCode(e) != 'not_authenticated') {
      debugPrint('Eliminazione account non riuscita (${e.runtimeType})');
      if (userId != null) unawaited(registrar.start(userId));
      return e;
    }
    debugPrint('Eliminazione: account già sparito (not_authenticated), si esce');
  }
  beforeSignOut?.call();
  try {
    await auth.signOut();
  } catch (e) {
    debugPrint('Uscita dopo l\'eliminazione non riuscita (${e.runtimeType})');
  }
  await clearLocalData(ref);
  return null;
}

/// Cancella tutto ciò che l'app ha salvato sul telefono (carrello, ordine in sospeso, copia
/// del menu, indirizzo, sede, scelte delle notifiche) e azzera gli stati in memoria.
Future<void> clearLocalData(Ref ref) async {
  try {
    await ref.read(keyValueStoreProvider).clear();
  } catch (e) {
    debugPrint('Pulizia dei dati locali non riuscita (${e.runtimeType})');
  }
  ref.read(pendingEmailProvider.notifier).set(null);
  ref.invalidate(cartProvider);
  ref.invalidate(ordersListProvider);
  ref.invalidate(loyaltyBalanceProvider);
  ref.invalidate(loyaltyMovementsProvider);
  ref.invalidate(selectedLocationIdProvider);
  ref.invalidate(deviceConsentProvider);
}

final deleteAccountProvider =
    Provider<Future<Object?> Function({void Function()? beforeSignOut})>((ref) => ({beforeSignOut}) => deleteMyAccount(ref, beforeSignOut: beforeSignOut));

class DeleteAccountPage extends ConsumerStatefulWidget {
  const DeleteAccountPage({super.key});

  @override
  ConsumerState<DeleteAccountPage> createState() => _DeleteAccountPageState();
}

class _DeleteAccountPageState extends ConsumerState<DeleteAccountPage> {
  final _word = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _word.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    if (_busy || _word.text != deleteConfirmWord) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final router = GoRouter.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final error = await ref.read(deleteAccountProvider)(
      // prima dell'uscita: dopo, questa pagina riservata rimanderebbe all'accesso
      beforeSignOut: () => router.go('/'),
    );
    if (error == null) {
      messenger.showSnackBar(const SnackBar(content: Text('Account eliminato')));
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = describeDeleteError(error);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final profile = ref.watch(currentCustomerProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Elimina account')),
      body: profile.when(
        loading: () => const Center(child: CircularProgressIndicator(semanticsLabel: 'Caricamento')),
        error: (_, _) => Center(
          child: TextButton(
            onPressed: () => ref.invalidate(currentCustomerProvider),
            child: const Text('$genericErrorMessage Riprova'),
          ),
        ),
        data: (p) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (p == null || !p.isCustomer)
              const Text('Questo account si gestisce dal locale')
            else ...[
              Text('Vuoi eliminare il tuo account?', style: theme.textTheme.titleLarge),
              const SizedBox(height: 12),
              const Text(
                'Cancelleremo profilo, punti, preferenze e dispositivi. Gli ordini passati restano senza i '
                'tuoi dati, per la contabilità del locale. L\'operazione non si può annullare.',
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('delete-word'),
                controller: _word,
                enabled: !_busy,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Scrivi ELIMINA per confermare',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: theme.colorScheme.error))),
              ],
              const SizedBox(height: 16),
              FilledButton(
                key: const Key('delete-confirm'),
                style: FilledButton.styleFrom(
                  backgroundColor: theme.colorScheme.error,
                  foregroundColor: theme.colorScheme.onError,
                ),
                onPressed: !_busy && _word.text == deleteConfirmWord ? _delete : null,
                child: Text(_busy ? 'Eliminazione in corso…' : 'Elimina il mio account'),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _busy ? null : () => context.canPop() ? context.pop() : context.go('/profile'),
                child: const Text('Annulla'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
