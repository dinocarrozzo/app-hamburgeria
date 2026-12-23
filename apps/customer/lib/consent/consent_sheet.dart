import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/account_gate.dart';
import '../auth/session.dart';
import '../core/errors.dart';
import '../core/key_value_store.dart';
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

const _notificationsNeeded = 'Attiva prima le notifiche';
const _phoneUnknown = 'Telefono non riconosciuto: riprova più tardi';

/// Apre la finestra del consenso (informativa + conferma esplicita). true se è stato salvato.
Future<bool> showConsentSheet(BuildContext context) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const ConsentSheet(),
  );
  return saved ?? false;
}

/// Solo concedere: il ritiro sta nella riga in fondo al profilo. L'interruttore parte spento e
/// «Attiva» serve a confermare: nessun consenso con il solo tocco sul pulsante del menu.
class ConsentSheet extends ConsumerStatefulWidget {
  const ConsentSheet({super.key});

  @override
  ConsumerState<ConsentSheet> createState() => _ConsentSheetState();
}

class _ConsentSheetState extends ConsumerState<ConsentSheet> {
  bool _value = false;
  bool _saving = false;
  String? _error;

  Future<void> _save(DeviceConsentState s, MarketingPolicy p) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(consentRepositoryProvider).setMarketing(token: s.token!, granted: true, policyVersion: p.version);
      await ref.read(keyValueStoreProvider).remove(marketingWantedKey);
      ref.invalidate(deviceConsentProvider);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      debugPrint('Consenso: salvataggio non riuscito (${e.runtimeType})');
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = describeConsentError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = ref.watch(deviceConsentProvider);
    final policy = ref.watch(marketingPolicyProvider);
    final s = state.value;
    final p = policy.value;
    final failed = state.hasError || policy.hasError;
    final canGrant = s?.canGrant ?? false;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Promozioni', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          const Text("Vuoi ricevere promozioni e offerte dell'Hamburgeria?"),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('consent-policy-link'),
              onPressed: () {
                Navigator.of(context).pop(false);
                unawaited(GoRouter.of(context).push('/privacy/marketing'));
              },
              child: const Text("Leggi l'informativa"),
            ),
          ),
          if (failed)
            const Text(genericErrorMessage)
          else if (s == null || p == null)
            const LinearProgressIndicator(semanticsLabel: 'Caricamento')
          else
            SwitchListTile(
              key: const Key('consent-sheet-switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Sì, voglio ricevere le promozioni'),
              subtitle: s.token == null ? const Text(_phoneUnknown) : (canGrant ? null : const Text(_notificationsNeeded)),
              value: canGrant && _value,
              onChanged: canGrant && !_saving ? (v) => setState(() => _value = v) : null,
            ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: theme.colorScheme.error))),
          ],
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('consent-save'),
            onPressed: !failed && s != null && p != null && canGrant && _value && !_saving ? () => _save(s, p) : null,
            child: const Text('Attiva'),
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

/// L'ospite ha toccato «Attiva le promo»: dopo l'accesso si apre la finestra del consenso.
class PromoAfterLogin extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool v) => state = v;
}

final promoAfterLoginProvider = NotifierProvider<PromoAfterLogin, bool>(PromoAfterLogin.new);

/// Pulsante giallo del menu «Altro»: SOLO attivazione. Sparisce se le promozioni sono attive
/// (o già scelte da ospite) e mentre lo stato è in caricamento o in errore.
class ActivatePromoButton extends ConsumerWidget {
  const ActivatePromoButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(sessionStatusProvider) == SessionStatus.signedIn;
    if (signedIn) {
      final s = ref.watch(deviceConsentProvider).value;
      if (s == null || s.granted || s.token == null) return const SizedBox.shrink();
    } else if (ref.watch(keyValueStoreProvider).getString(marketingWantedKey) != null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: FilledButton.icon(
        key: const Key('altro-activate-promo'),
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(56),
          backgroundColor: Theme.of(context).colorScheme.primary,
          foregroundColor: Theme.of(context).colorScheme.onPrimary,
        ),
        icon: const Icon(Icons.local_offer),
        label: const Text('Attiva le promo', style: TextStyle(fontWeight: FontWeight.w800)),
        onPressed: () {
          if (signedIn) {
            unawaited(showConsentSheet(context));
          } else {
            ref.read(promoAfterLoginProvider.notifier).set(true);
            context.go(loginLocation('/altro'));
          }
        },
      ),
    );
  }
}

/// Riga «Promozioni» in fondo al profilo: discreta (testo piccolo e grigio, nessun colore
/// acceso). Cambia la scelta sul telefono con `set_marketing_consent` e la versione
/// dell'informativa del file. Concedere richiede le notifiche attive; ritirare è sempre
/// possibile (GDPR art. 7(3)).
class PromotionsRow extends ConsumerStatefulWidget {
  const PromotionsRow({super.key});

  @override
  ConsumerState<PromotionsRow> createState() => _PromotionsRowState();
}

class _PromotionsRowState extends ConsumerState<PromotionsRow> {
  bool _saving = false;

  Future<void> _set(DeviceConsentState s, bool value) async {
    if (_saving) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final policy = await ref.read(marketingPolicyProvider.future);
      await ref.read(consentRepositoryProvider).setMarketing(
            token: s.token!,
            granted: value,
            policyVersion: policy.version,
          );
      // la scelta fatta qui sostituisce una eventuale scelta ancora in attesa
      await ref.read(keyValueStoreProvider).remove(marketingWantedKey);
      ref.invalidate(deviceConsentProvider);
    } catch (e) {
      debugPrint('Consenso: salvataggio non riuscito (${e.runtimeType})');
      messenger.showSnackBar(SnackBar(content: Text(describeConsentError(e))));
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final s = ref.watch(deviceConsentProvider).value;
    final hint = s == null
        ? null
        : s.token == null
            ? _phoneUnknown
            : !s.canGrant && !s.granted
                ? _notificationsNeeded
                : null;
    return Column(
      key: const Key('consent-open'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          key: const Key('consent-switch'),
          title: Text('Promozioni', style: muted),
          subtitle: hint == null ? null : Text(hint, style: muted?.copyWith(fontSize: 12)),
          value: s?.granted ?? false,
          onChanged: s == null || _saving || !s.canChoose
              ? null
              : (v) => unawaited(_set(s, v && !s.canGrant ? false : v)),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 8),
          child: TextButton(
            key: const Key('consent-policy-link'),
            onPressed: () => unawaited(GoRouter.of(context).push('/privacy/marketing')),
            child: Text("Leggi l'informativa", style: muted?.copyWith(fontSize: 12)),
          ),
        ),
      ],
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
