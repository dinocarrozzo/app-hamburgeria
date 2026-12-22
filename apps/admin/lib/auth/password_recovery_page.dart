import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'auth_errors.dart';
import 'auth_widgets.dart';
import 'new_password_form.dart';
import 'role_provider.dart';
import 'validators.dart';

enum _Step { email, code, password }

/// «Password dimenticata?»: 1) email -> codice di 6 cifre; 2) codice (verifyOTP recovery);
/// 3) nuova password (updateUser). La risposta alla richiesta del codice è sempre neutra.
///
/// La verifica del codice crea la sessione e consuma il codice: se il salvataggio della
/// password fallisce si ritenta senza chiedere un nuovo codice. A fine flusso si torna alla
/// radice: l'AuthGate, già con la sessione aperta, mostra il pannello.
class PasswordRecoveryPage extends ConsumerStatefulWidget {
  const PasswordRecoveryPage({super.key});

  @override
  ConsumerState<PasswordRecoveryPage> createState() => _PasswordRecoveryPageState();
}

class _PasswordRecoveryPageState extends ConsumerState<PasswordRecoveryPage> {
  final _emailForm = GlobalKey<FormState>();
  final _codeForm = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _code = TextEditingController();
  _Step _step = _Step.email;
  bool _busy = false;
  String? _error;
  String? _info;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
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
        _step = _Step.code;
        _info = passwordResetSentMessage;
        _code.clear();
      } else {
        _error = describePasswordResetRequest(failure);
      }
    });
  }

  Future<void> _verifyCode() async {
    if (_busy) return;
    if (!(_codeForm.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(authRepositoryProvider)
          .verifyRecoveryCode(email: cleanText(_email.text), code: _code.text.trim());
      if (!mounted) return;
      setState(() {
        _busy = false;
        _step = _Step.password;
        _info = 'Codice verificato: ora scegli la nuova password';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeAuthError(e);
        });
      }
    }
  }

  void _done() {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Password salvata: sei dentro')));
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      title: 'Password dimenticata',
      children: switch (_step) {
        _Step.email => [
            const Text(
              "Scrivi l'email del tuo account: ti mandiamo un codice di 6 cifre "
              'per scegliere una nuova password.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            Form(
              key: _emailForm,
              child: TextFormField(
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
            BusyButton(label: 'Invia il codice', busy: _busy, onPressed: _requestCode),
          ],
        _Step.code => [
            if (_info != null) FormMessage(_info!, isError: false),
            const SizedBox(height: 16),
            Form(
              key: _codeForm,
              child: TextFormField(
                controller: _code,
                decoration: const InputDecoration(labelText: 'Codice di 6 cifre'),
                keyboardType: TextInputType.number,
                autofillHints: const [AutofillHints.oneTimeCode],
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(6),
                ],
                onFieldSubmitted: (_) => _verifyCode(),
                validator: validateCode,
              ),
            ),
            if (_error != null) ...[const SizedBox(height: 12), FormMessage(_error!)],
            const SizedBox(height: 20),
            BusyButton(label: 'Conferma il codice', busy: _busy, onPressed: _verifyCode),
            const SizedBox(height: 8),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        _step = _Step.email;
                        _error = null;
                        _info = null;
                      }),
              child: const Text('Non è arrivato? Richiedi un altro codice'),
            ),
          ],
        _Step.password => [NewPasswordForm(info: _info, onSaved: _done)],
      },
    );
  }
}
