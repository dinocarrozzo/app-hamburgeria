import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/session.dart';
import '../core/key_value_store.dart';
import '../push/notification_permission.dart';
import '../push/push_registrar.dart';
import '../push/push_token_source.dart';
import 'consent_repository.dart';
import 'consent_sheet.dart';
import 'marketing_policy.dart';

/// Chiede di riprovare subito a registrare il consenso scelto (dopo il permesso di notifica).
class ConsentApplyKick extends Notifier<int> {
  @override
  int build() => 0;

  void kick() => state++;
}

final consentApplyKickProvider = NotifierProvider<ConsentApplyKick, int>(ConsentApplyKick.new);

/// Attese prima dei tentativi successivi (sovrascrivibile nei test).
final consentRetryDelaysProvider = Provider<List<Duration>>((ref) => const [
      Duration(seconds: 2),
      Duration(seconds: 10),
      Duration(seconds: 30),
      Duration(minutes: 2),
      Duration(minutes: 10),
    ]);

/// Registra il consenso alle promozioni scelto nella schermata iniziale (`marketingWantedKey`)
/// appena ci sono tutte le condizioni: utente collegato, permesso di notifica concesso e token
/// GIÀ registrato sul server (`set_marketing_consent` ne ha bisogno: 0020). Se il token non c'è
/// ancora sollecita la registrazione e ritenta; i fallimenti non bloccano mai l'app. Un
/// consenso scelto da ospite si applica al primo accesso, senza chiedere di nuovo.
class PendingConsentApplier extends ConsumerStatefulWidget {
  const PendingConsentApplier({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<PendingConsentApplier> createState() => _PendingConsentApplierState();
}

class _PendingConsentApplierState extends ConsumerState<PendingConsentApplier> {
  Timer? _timer;
  bool _running = false;
  bool _again = false;
  int _attempt = 0;
  ValueNotifier<PushAttempt?>? _attempts;

  @override
  void initState() {
    super.initState();
    ref.listenManual<AsyncValue<String?>>(authUserIdProvider, (_, next) {
      if (next.hasValue) _kick();
    }, fireImmediately: true);
    ref.listenManual<AsyncValue<PushPermission>>(notificationPermissionProvider, (previous, next) {
      if (next.value == PushPermission.granted && previous?.value != PushPermission.granted) _kick();
    });
    ref.listenManual<int>(consentApplyKickProvider, (_, _) => _kick());
    ref.listenManual<PushRegistrar>(pushRegistrarProvider, (_, next) => _watch(next), fireImmediately: true);
  }

  void _watch(PushRegistrar registrar) {
    _attempts?.removeListener(_onAttempt);
    _attempts = registrar.lastAttempt..addListener(_onAttempt);
  }

  void _onAttempt() {
    if (_attempts?.value?.result == PushAttemptResult.registered) _kick();
  }

  void _kick() {
    _timer?.cancel();
    _attempt = 0;
    unawaited(_run());
  }

  Future<void> _run() async {
    if (!mounted) return;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    var done = false;
    try {
      done = await _apply();
    } catch (e) {
      debugPrint('Consenso iniziale: non registrato (${e.runtimeType})');
    }
    _running = false;
    if (!mounted) return;
    if (_again) {
      _again = false;
      return _run();
    }
    if (done) return;
    final delays = ref.read(consentRetryDelaysProvider);
    if (_attempt >= delays.length) return; // si riprova al prossimo evento (accesso, permesso, avvio)
    final delay = delays[_attempt++];
    _timer = Timer(delay, () => unawaited(_run()));
  }

  /// true = niente più da fare (registrato o non applicabile ora); false = da ritentare.
  Future<bool> _apply() async {
    final store = ref.read(keyValueStoreProvider);
    final wanted = store.getString(marketingWantedKey);
    if (wanted == null) return true;
    final userId = ref.read(authUserIdProvider).value;
    if (userId == null || (wanted != '1' && wanted != userId)) return true;
    final source = ref.read(pushTokenSourceProvider);
    if (await source.permissionStatus() != PushPermission.granted) return true;
    final token = await source.currentToken().timeout(ref.read(pushTokenTimeoutProvider));
    if (token == null || token.isEmpty) return false;
    final repository = ref.read(consentRepositoryProvider);
    final registered = await repository.deviceConsent(userId: userId, token: token);
    if (registered == null) {
      // il token deve esistere sul server prima del consenso: si sollecita la registrazione
      unawaited(ref.read(pushRegistrarProvider).retryIfNeeded());
      return false;
    }
    if (!registered) {
      final policy = await ref.read(marketingPolicyProvider.future);
      await repository.setMarketing(token: token, granted: true, policyVersion: policy.version);
    }
    await store.remove(marketingWantedKey);
    ref.invalidate(deviceConsentProvider);
    return true;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _attempts?.removeListener(_onAttempt);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
