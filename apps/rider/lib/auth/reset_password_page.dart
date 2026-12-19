// Adattato da apps/customer/lib/auth/reset_password_page.dart (piano Fase 3, D3): è anche il
// PRIMO ACCESSO del rider (nessuna password provvisoria viene mai comunicata).
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'account_gate.dart';
import 'auth_errors.dart';
import 'auth_repository.dart';
import 'auth_widgets.dart';
import 'validators.dart';

/// Primo accesso e recupero password con codice di 6 cifre: email -> codice + nuova password.
/// La risposta alla richiesta del codice è sempre neutra (non si rivela se l'account esiste).
///
/// Il salvataggio è in due passi: prima si verifica il codice (GoTrue crea la sessione e il
/// codice è consumato), poi si salva la password. Se il salvataggio fallisce (password
/// debole, uguale alla precedente, rete) si ritenta senza codice: il campo del codice
/// sparisce e resta solo la password.
class ResetPasswordPage extends ConsumerStatefulWidget {
  const ResetPasswordPage({super.key, this.next});

  final String? next;

  @override
  ConsumerState<ResetPasswordPage> createState() => _ResetPasswordPageState();
}

class _ResetPasswordPageState extends ConsumerState<ResetPasswordPage> {
  final _emailForm = GlobalKey<FormState>();
  final _codeForm = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _codeStep = false;
  bool _codeVerified = false;
  bool _busy = false;
  String? _error;
  String? _info;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _requestCode() async {
    if (_busy) return;
    if (!(_emailForm.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    Object? failure;
    try {
      await ref.read(authRepositoryProvider).sendPasswordResetCode(cleanText(_email.text));
    } catch (e) {
      failure = e;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (passwordResetRequestAccepted(failure)) {
        _codeStep = true;
        _info = passwordResetSentMessage;
      } else {
        _error = describePasswordResetRequest(failure);
      }
    });
  }

  Future<void> _reset() async {
    if (_busy) return;
    if (!(_codeForm.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(authRepositoryProvider);
    try {
      if (!_codeVerified) {
        await repo.verifyRecoveryCode(email: cleanText(_email.text), code: _code.text.trim());
        _codeVerified = true;
      }
      await repo.updatePassword(_password.text);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Password salvata: sei dentro')));
      context.go(safeNext(widget.next) ?? '/');
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _info = _codeVerified ? 'Codice verificato: ora scegli la nuova password' : _info;
          _error = describeAuthError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      title: 'Primo accesso o password dimenticata',
      children: [
        if (!_codeStep) ...[
          const Text(
            "Scrivi l'email del tuo account rider: ti mandiamo un codice di 6 cifre per scegliere "
            'la tua password. Se è il tuo primo accesso, parti da qui.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          Form(
            key: _emailForm,
            child: TextFormField(
              key: const Key('reset-email'),
              controller: _email,
              decoration: const InputDecoration(labelText: 'Email'),
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              onFieldSubmitted: (_) => _requestCode(),
              validator: validateEmail,
            ),
          ),
          if (_error != null) ...[const SizedBox(height: 12), FormMessage(_error!)],
          const SizedBox(height: 20),
          BusyButton(
            key: const Key('reset-send'),
            label: 'Invia il codice',
            busy: _busy,
            onPressed: _requestCode,
          ),
        ] else ...[
          if (_info != null) FormMessage(_info!, isError: false),
          const SizedBox(height: 16),
          Form(
            key: _codeForm,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!_codeVerified) ...[
                  TextFormField(
                    key: const Key('reset-code'),
                    controller: _code,
                    decoration: const InputDecoration(labelText: 'Codice di 6 cifre'),
                    keyboardType: TextInputType.number,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                    validator: validateCode,
                  ),
                  const SizedBox(height: 12),
                ],
                PasswordField(
                  fieldKey: const Key('reset-password'),
                  controller: _password,
                  label: 'Nuova password',
                  helperText: 'Almeno 8 caratteri',
                  autofillHints: const [AutofillHints.newPassword],
                  validator: validatePassword,
                ),
                const SizedBox(height: 12),
                PasswordField(
                  fieldKey: const Key('reset-confirm'),
                  controller: _confirm,
                  label: 'Ripeti la nuova password',
                  autofillHints: const [AutofillHints.newPassword],
                  validator: (v) => v == _password.text ? null : 'Le due password non coincidono',
                ),
              ],
            ),
          ),
          if (_error != null) ...[const SizedBox(height: 12), FormMessage(_error!)],
          const SizedBox(height: 20),
          BusyButton(
            key: const Key('reset-submit'),
            label: 'Salva la nuova password',
            busy: _busy,
            onPressed: _reset,
          ),
          if (!_codeVerified) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _codeStep = false;
                      _error = null;
                      _info = null;
                    }),
              child: const Text('Non è arrivato? Richiedi un altro codice'),
            ),
          ],
        ],
      ],
    );
  }
}
