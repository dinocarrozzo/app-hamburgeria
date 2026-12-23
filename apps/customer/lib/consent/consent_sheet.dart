import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/session.dart';
import '../core/errors.dart';
import '../core/load_errors.dart';
import '../push/notification_permission.dart';
import '../push/push_registrar.dart';
import '../push/push_token_source.dart';
import 'consent_repository.dart';
import 'marketing_policy.dart';

/// Stato del consenso su QUESTO telefono.
class DeviceConsentState {
  const DeviceConsentState({required this.token, required this.permission, required this.granted});

  /// null = nessun token (web, Firebase assente, lettura fallita).
  final String? token;
  final PushPermission permission;

  /// Consenso registrato sul token (false anche se il token non è ancora registrato).
  final bool granted;

  /// Concedere richiede notifiche attive e un token (D9).
  bool get canGrant => token != null && permission == PushPermission.granted;

  /// Il ritiro è SEMPRE possibile se il telefono è riconoscibile (token) e il consenso è
  /// attivo, anche con le notifiche spente (GDPR art. 7(3)): `set_marketing_consent(token,
  /// false, ...)` (0020) richiede solo il token. Senza token il server non è raggiungibile
  /// (0020 non offre un altro modo: `push_tokens` si scrive solo con il token).
  bool get canWithdraw => token != null && granted;

  /// Si può salvare una scelta (concedere o ritirare).
  bool get canChoose => canGrant || canWithdraw;
}

final deviceConsentProvider = FutureProvider<DeviceConsentState>(
  (ref) async {
    final userId = await ref.watch(authUserIdProvider.future);
    final source = ref.watch(pushTokenSourceProvider);
    final permission = await ref.watch(notificationPermissionProvider.future);
    String? token;
    try {
      final t = await source.currentToken().timeout(ref.watch(pushTokenTimeoutProvider));
      token = (t == null || t.isEmpty) ? null : t;
    } catch (e) {
      debugPrint('Consenso: token non leggibile (${e.runtimeType})');
    }
    var granted = false;
    if (userId != null && token != null) {
      granted = await ref.watch(consentRepositoryProvider).deviceConsent(userId: userId, token: token) ?? false;
    }
    return DeviceConsentState(token: token, permission: permission, granted: granted);
  },
  retry: (_, _) => null,
);

/// Testo per un salvataggio non riuscito (`set_marketing_consent`, 0020).
String describeConsentError(Object e) => switch (rpcErrorCode(e)) {
      'invalid_policy_version' =>
        "L'informativa sulle promozioni è cambiata: aggiorna l'app per vedere il nuovo testo e scegliere di nuovo",
      'token_not_found' => 'Questo telefono non è ancora registrato per le notifiche: riprova tra poco',
      'not_authenticated' => 'Accedi di nuovo per salvare la tua scelta',
      _ => isNetworkError(e) ? networkErrorMessage : genericErrorMessage,
    };

const _notificationsNeeded = 'Attiva le notifiche per ricevere le promozioni';
const _activeButNotificationsOff = 'Promozioni attive su questo telefono, ma le notifiche sono spente';
const _withdrawOnlyHint =
    'Le notifiche sono spente: puoi ritirare il consenso, ma per concederlo di nuovo devi riattivarle';
const _phoneUnknown =
    'Non riusciamo a riconoscere questo telefono per le notifiche: riprova più tardi o scrivi al locale per ritirare il consenso';

/// Apre la scelta del consenso (piano E3). Restituisce true se la scelta è stata salvata.
Future<bool> showConsentSheet(BuildContext context) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const ConsentSheet(),
  );
  return saved ?? false;
}

class ConsentSheet extends ConsumerStatefulWidget {
  const ConsentSheet({super.key});

  @override
  ConsumerState<ConsentSheet> createState() => _ConsentSheetState();
}

class _ConsentSheetState extends ConsumerState<ConsentSheet> {
  /// Scelta sul telefono; null finché non si legge lo stato (poi = consenso registrato, che
  /// per un telefono nuovo è SPENTO: mai acceso per impostazione predefinita).
  bool? _value;
  bool _saving = false;
  String? _error;

  Future<void> _save(DeviceConsentState state, MarketingPolicy policy) async {
    if (_saving || !state.canChoose) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(consentRepositoryProvider).setMarketing(
            token: state.token!,
            granted: _value ?? false,
            policyVersion: policy.version,
          );
      ref.invalidate(deviceConsentProvider);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      debugPrint('Consenso: salvataggio non riuscito (${e.runtimeType})');
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = describeConsentError(e);
      });
    }
  }

  Widget? _switchHint(DeviceConsentState s) {
    if (s.token == null) return const Text(_phoneUnknown);
    if (!s.canGrant) return Text(s.granted ? _withdrawOnlyHint : _notificationsNeeded);
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = ref.watch(deviceConsentProvider);
    final policy = ref.watch(marketingPolicyProvider);
    final s = state.value;
    final p = policy.value;
    if (s != null) _value ??= s.granted;
    final loading = s == null || p == null;
    final failed = state.hasError || policy.hasError;
    final canChoose = s?.canChoose ?? false;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Promozioni', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          const Text(
            "Vuoi ricevere promozioni e offerte dell'Hamburgeria? Al massimo circa una al giorno. "
            'Puoi cambiare idea quando vuoi dal profilo.',
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Semantics(
              link: true,
              child: TextButton(
                key: const Key('consent-policy-link'),
                onPressed: () {
                  Navigator.of(context).pop(false);
                  unawaited(GoRouter.of(context).push('/privacy/marketing'));
                },
                child: const Text('Leggi il testo completo'),
              ),
            ),
          ),
          if (failed)
            const Text(genericErrorMessage)
          else if (loading)
            const LinearProgressIndicator(semanticsLabel: 'Caricamento')
          else ...[
            SwitchListTile(
              key: const Key('consent-switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Sì, voglio ricevere le promozioni'),
              subtitle: _switchHint(s),
              value: canChoose && (_value ?? false),
              // senza notifiche si può solo ritirare: concedere resta bloccato (D9)
              onChanged: canChoose && !_saving ? (v) => setState(() => _value = v && !s.canGrant ? false : v) : null,
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: theme.colorScheme.error))),
          ],
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('consent-save'),
            onPressed: !loading && !failed && canChoose && !_saving ? () => _save(s, p) : null,
            child: const Text('Salva'),
          ),
          TextButton(
            key: const Key('consent-cancel'),
            onPressed: _saving ? null : () => Navigator.of(context).pop(false),
            child: const Text('Non ora'),
          ),
        ],
      ),
    );
  }
}

/// Riga «Promozioni» del profilo: stato sul telefono e «Scegli».
class PromotionsTile extends ConsumerWidget {
  const PromotionsTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(deviceConsentProvider).value;
    final subtitle = s == null
        ? null
        : s.token != null && s.granted && !s.canGrant
            ? _activeButNotificationsOff
            : !s.canChoose
                ? _notificationsNeeded
                : s.granted
                    ? 'Promozioni attive su questo telefono'
                    : 'Promozioni non attive';
    return ListTile(
      key: const Key('consent-open'),
      leading: const Icon(Icons.local_offer_outlined),
      title: const Text('Promozioni'),
      subtitle: subtitle == null ? null : Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => unawaited(showConsentSheet(context)),
    );
  }
}

/// Accesso nuovo per cui la proposta è stata chiusa («No, grazie» o scelta fatta).
class _RepromptDismissed extends Notifier<int> {
  @override
  int build() => 0;

  void dismiss(int login) => state = login;
}

final _repromptDismissedProvider = NotifierProvider<_RepromptDismissed, int>(_RepromptDismissed.new);

/// Proposta dopo un NUOVO accesso: l'ultima scelta registrata era «sì» ma questo telefono non
/// ha il consenso. Non si ripristina nulla da sola: serve «Sì» e poi «Salva» (piano E3).
final consentRepromptProvider = FutureProvider<bool>((ref) async {
  final login = ref.watch(newLoginProvider);
  if (login == 0 || ref.watch(_repromptDismissedProvider) == login) return false;
  final userId = await ref.watch(authUserIdProvider.future);
  if (userId == null) return false;
  if (await ref.watch(consentRepositoryProvider).lastGranted(userId) != true) return false;
  final device = await ref.watch(deviceConsentProvider.future);
  return device.token != null && !device.granted;
}, retry: (_, _) => null);

class ConsentRepromptCard extends ConsumerWidget {
  const ConsentRepromptCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(consentRepromptProvider).value != true) return const SizedBox.shrink();
    void dismiss() => ref.read(_repromptDismissedProvider.notifier).dismiss(ref.read(newLoginProvider));
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Card(
        key: const Key('consent-reprompt'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Vuoi continuare a ricevere le promozioni?', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 4),
              const Text('Su questo telefono non sono ancora attive.'),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton(
                  key: const Key('consent-reprompt-yes'),
                  onPressed: () {
                    dismiss();
                    unawaited(showConsentSheet(context));
                  },
                  child: const Text('Sì, scegli'),
                ),
                TextButton(key: const Key('consent-reprompt-no'), onPressed: dismiss, child: const Text('No, grazie')),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

/// Testo completo dell'informativa sulle promozioni (`/privacy/marketing`).
class MarketingPolicyPage extends ConsumerWidget {
  const MarketingPolicyPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final policy = ref.watch(marketingPolicyProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Informativa sulle promozioni')),
      body: policy.when(
        loading: () => const Center(child: CircularProgressIndicator(semanticsLabel: 'Caricamento')),
        error: (_, _) => const Center(child: Text('Informativa non disponibile: riprova più tardi.')),
        data: (p) => SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SelectableText('${p.text}\n\nVersione: ${p.version}'),
        ),
      ),
    );
  }
}
