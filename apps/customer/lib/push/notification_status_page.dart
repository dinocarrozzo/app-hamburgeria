import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/session.dart';
import '../consent/consent_sheet.dart';
import 'notification_device.dart';
import 'notification_permission.dart';
import 'push_error.dart';
import 'push_registrar.dart';
import 'push_setup.dart';
import 'push_token_source.dart';

/// Lettura del token per la schermata: solo i primi 6 caratteri, mai il token intero.
typedef TokenCheck = ({String? prefix, String? errorCode});

final tokenCheckProvider = FutureProvider.autoDispose<TokenCheck>((ref) async {
  final source = ref.watch(pushTokenSourceProvider);
  try {
    final token = await source.currentToken().timeout(ref.watch(pushTokenTimeoutProvider));
    if (token == null || token.isEmpty) return (prefix: null, errorCode: null);
    return (prefix: token.length <= 6 ? token : token.substring(0, 6), errorCode: null);
  } catch (e) {
    return (prefix: null, errorCode: pushErrorCode(e));
  }
}, retry: (_, _) => null);

final _deviceStatusProvider = FutureProvider.autoDispose<DeviceNotificationStatus?>(
  (ref) => ref.watch(notificationDeviceProvider).status(),
  retry: (_, _) => null,
);

/// Testo per una notifica di prova non accodata (`send_test_push`, 0031).
String describeTestPushError(Object e) => switch (pushErrorCode(e)) {
      'too_many_requests' => 'Aspetta un minuto prima di inviare un\'altra prova.',
      'no_token' => 'Questo telefono non è registrato: tocca prima «Riprova registrazione ora».',
      'not_authenticated' => 'Accedi di nuovo per inviare la prova.',
      // RPC non ancora installata sul server
      'PGRST202' => 'La notifica di prova non è ancora disponibile.',
      final code => 'Invio non riuscito (codice: $code).',
    };

/// «Stato notifiche» (decisions §51): dice in italiano semplice quale passaggio non funziona,
/// così dal telefono del cliente si capisce la causa senza leggere i log.
class NotificationStatusPage extends ConsumerStatefulWidget {
  const NotificationStatusPage({super.key});

  @override
  ConsumerState<NotificationStatusPage> createState() => _NotificationStatusPageState();
}

class _NotificationStatusPageState extends ConsumerState<NotificationStatusPage> {
  bool _busy = false;
  String? _message;

  Future<void> _run(Future<String?> Function() job) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    String? message;
    try {
      message = await job();
    } catch (e) {
      message = 'Operazione non riuscita (codice: ${pushErrorCode(e)}).';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = message;
    });
  }

  Future<String?> _retry() async {
    await ref.read(pushSetupProvider.notifier).retry();
    if (!mounted) return null;
    final userId = ref.read(authUserIdProvider).value;
    // riletto dopo il tentativo: se Firebase è ripartito il registrar è nuovo
    final registrar = ref.read(pushRegistrarProvider);
    if (userId != null) await registrar.registerNow(userId);
    if (!mounted) return null;
    ref.invalidate(notificationPermissionProvider);
    ref.invalidate(tokenCheckProvider);
    ref.invalidate(_deviceStatusProvider);
    ref.invalidate(deviceConsentProvider);
    if (userId == null) return 'Accedi per registrare questo telefono.';
    return registrar.lastAttempt.value?.result == PushAttemptResult.registered
        ? 'Telefono registrato.'
        : 'Registrazione non riuscita: guarda le righe in rosso.';
  }

  Future<String?> _sendTest() async {
    try {
      await ref.read(pushBackendProvider).sendTest();
      return 'Prova in partenza: esci subito dall\'app (tasto Home) e guarda le notifiche del telefono. '
          'Può servire un minuto.';
    } catch (e) {
      debugPrint('Notifica di prova non inviata (${e.runtimeType})');
      return describeTestPushError(e);
    }
  }

  Future<String?> _askPermission() async {
    final result = await ref.read(pushTokenSourceProvider).requestPermission();
    ref.invalidate(notificationPermissionProvider);
    return result == PushPermission.granted ? 'Notifiche attivate.' : null;
  }

  Widget _permissionRow(PushPermission? status) {
    final openSettings = _Action('Apri impostazioni', const Key('status-settings'),
        () => unawaited(ref.read(appSettingsOpenerProvider).open()));
    final ask = _Action('Attiva', const Key('status-enable'), _busy ? null : () => unawaited(_run(_askPermission)));
    return switch (status) {
      null => const _StatusRow(ok: null, title: 'Permesso notifiche', detail: 'Verifica in corso…'),
      PushPermission.granted => const _StatusRow(ok: true, title: 'Permesso notifiche', detail: 'Concesso'),
      PushPermission.unknown =>
        _StatusRow(ok: false, title: 'Permesso notifiche', detail: 'Da chiedere. $notificationsReason.', actions: [ask]),
      PushPermission.denied => _StatusRow(
          ok: false, title: 'Permesso notifiche', detail: 'Negato. $notificationsReason.', actions: [ask, openSettings]),
      PushPermission.permanentlyDenied => _StatusRow(
          ok: false,
          title: 'Permesso notifiche',
          detail: 'Bloccato nelle impostazioni del telefono. $notificationsReason.',
          actions: [openSettings]),
      PushPermission.notApplicable =>
        const _StatusRow(ok: false, title: 'Permesso notifiche', detail: 'Non disponibile finché Firebase non è avviato'),
    };
  }

  Widget _tokenRow(AsyncValue<TokenCheck> check) {
    const title = 'Codice del telefono (token)';
    final value = check.value;
    if (check.isLoading || value == null) return const _StatusRow(ok: null, title: title, detail: 'Verifica in corso…');
    if (value.prefix != null) return _StatusRow(ok: true, title: title, detail: 'Letto: ${value.prefix}…');
    final code = value.errorCode;
    return _StatusRow(ok: false, title: title, detail: code == null ? 'Non disponibile' : 'Non letto (codice: $code)');
  }

  Widget _registrationRow(PushAttempt? attempt) {
    const title = 'Registrazione sul server';
    if (attempt == null) return const _StatusRow(ok: false, title: title, detail: 'Nessun tentativo concluso');
    String two(int n) => '$n'.padLeft(2, '0');
    final at = 'alle ${two(attempt.at.hour)}:${two(attempt.at.minute)}:${two(attempt.at.second)}';
    final code = attempt.errorCode == null ? '' : ', codice: ${attempt.errorCode}';
    return switch (attempt.result) {
      PushAttemptResult.registered => _StatusRow(ok: true, title: title, detail: 'Riuscita $at'),
      PushAttemptResult.tokenMissing =>
        _StatusRow(ok: false, title: title, detail: 'Non riuscita $at: il telefono non ha dato il codice'),
      PushAttemptResult.tokenError =>
        _StatusRow(ok: false, title: title, detail: 'Non riuscita $at: codice del telefono non letto$code'),
      PushAttemptResult.serverError =>
        _StatusRow(ok: false, title: title, detail: 'Non riuscita $at: il server non ha accettato$code'),
    };
  }

  Widget _channelsRow(AsyncValue<DeviceNotificationStatus?> status) {
    const title = 'Canali delle notifiche';
    if (status.isLoading) return const _StatusRow(ok: null, title: title, detail: 'Verifica in corso…');
    final value = status.value;
    if (value == null) return const _StatusRow(ok: null, title: title, detail: 'Non verificabili su questo telefono');
    if (value.sdk < 26) return const _StatusRow(ok: true, title: title, detail: 'Non servono su questa versione di Android');
    final missing = [for (final c in customerChannels.entries) if (!value.channels.containsKey(c.key)) c.value];
    final off = [for (final c in customerChannels.entries) if (value.channels[c.key] == false) c.value];
    if (missing.isEmpty && off.isEmpty) return const _StatusRow(ok: true, title: title, detail: 'Presenti e attivi');
    return _StatusRow(
      ok: false,
      title: title,
      detail: [
        if (missing.isNotEmpty) 'Mancano: ${missing.join(', ')}',
        if (off.isNotEmpty) 'Spenti nelle impostazioni: ${off.join(', ')}',
      ].join('. '),
    );
  }

  @override
  Widget build(BuildContext context) {
    final setup = ref.watch(pushSetupProvider);
    final userId = ref.watch(authUserIdProvider).value;
    final registrar = ref.watch(pushRegistrarProvider);
    final consent = ref.watch(deviceConsentProvider).value;
    final message = _message;
    return Scaffold(
      appBar: AppBar(title: const Text('Stato notifiche')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            const Text('Se una riga è rossa, le notifiche non possono arrivare. Fai una foto di questa pagina per chiedere aiuto.'),
            const SizedBox(height: 8),
            _StatusRow(
              ok: setup.enabled,
              title: 'Servizio notifiche (Firebase)',
              detail: setup.enabled
                  ? 'Avviato'
                  : setup.error == null
                      ? 'Non disponibile su questo dispositivo'
                      : 'Non avviato (codice: ${setup.error})',
            ),
            _permissionRow(ref.watch(notificationPermissionProvider).value),
            _tokenRow(ref.watch(tokenCheckProvider)),
            _StatusRow(
              ok: userId != null,
              title: 'Accesso',
              detail: userId != null ? 'Eseguito' : 'Non eseguito: senza accesso il telefono non riceve notifiche',
              actions: [if (userId == null) _Action('Accedi', const Key('status-login'), () => context.go('/login'))],
            ),
            ValueListenableBuilder<PushAttempt?>(
              valueListenable: registrar.lastAttempt,
              builder: (_, attempt, _) => _registrationRow(attempt),
            ),
            _channelsRow(ref.watch(_deviceStatusProvider)),
            if (userId != null && consent != null)
              _StatusRow(
                ok: consent.granted ? true : null,
                title: 'Promozioni',
                detail: consent.granted
                    ? 'Accettate su questo telefono'
                    : 'Non accettate: arrivano solo gli avvisi sugli ordini e sul locale',
                actions: [
                  if (!consent.granted)
                    _Action('Scegli', const Key('status-consent'), () => unawaited(showConsentSheet(context))),
                ],
              ),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('status-retry'),
              onPressed: _busy ? null : () => unawaited(_run(_retry)),
              child: const Text('Riprova registrazione ora'),
            ),
            if (userId != null) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                key: const Key('status-test'),
                onPressed: _busy ? null : () => unawaited(_run(_sendTest)),
                child: const Text('Invia notifica di prova a me'),
              ),
            ],
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(top: 16),
                child: LinearProgressIndicator(semanticsLabel: 'Operazione in corso'),
              ),
            if (message != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Semantics(liveRegion: true, child: Text(message, key: const Key('status-message'))),
              ),
          ],
        ),
      ),
    );
  }
}

class _Action {
  const _Action(this.label, this.key, this.onPressed);

  final String label;
  final Key key;
  final VoidCallback? onPressed;
}

/// Una riga: [ok] true = verde, false = rosso, null = informazione o verifica in corso.
class _StatusRow extends StatelessWidget {
  const _StatusRow({required this.ok, required this.title, required this.detail, this.actions = const []});

  final bool? ok;
  final String title;
  final String detail;
  final List<_Action> actions;

  @override
  Widget build(BuildContext context) {
    final (icon, color, label) = switch (ok) {
      true => (Icons.check_circle, Colors.green, 'A posto'),
      false => (Icons.cancel, Theme.of(context).colorScheme.error, 'Problema'),
      null => (Icons.info_outline, Theme.of(context).colorScheme.onSurfaceVariant, 'Informazione'),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(icon, color: color, semanticLabel: label),
          title: Text(title),
          subtitle: Text(detail),
        ),
        if (actions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 40),
            child: Wrap(spacing: 8, children: [
              for (final a in actions) TextButton(key: a.key, onPressed: a.onPressed, child: Text(a.label)),
            ]),
          ),
      ],
    );
  }
}
