import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'account_gate.dart';
import 'auth_errors.dart';
import 'auth_repository.dart';
import 'auth_widgets.dart';
import 'session.dart';
import 'validators.dart';

/// Attesa minima fra due invii del codice (piano B3).
const resendCooldown = Duration(seconds: 60);

/// Conferma della registrazione con il codice di 6 cifre ricevuto per email (D11).
class VerifyCodePage extends ConsumerStatefulWidget {
  const VerifyCodePage({super.key, this.next, this.justSent = false});

  final String? next;

  /// true se il codice è appena stato inviato (dopo la registrazione): parte l'attesa.
  final bool justSent;

  @override
  ConsumerState<VerifyCodePage> createState() => _VerifyCodePageState();
}

class _VerifyCodePageState extends ConsumerState<VerifyCodePage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _email;
  final _code = TextEditingController();
  bool _busy = false;
  bool _resending = false;
  String? _error;
  String? _info;
  int _cooldownLeft = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _email = TextEditingController(text: ref.read(pendingEmailProvider) ?? '');
    if (widget.justSent) _startCooldown();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  void _startCooldown() {
    _timer?.cancel();
    setState(() => _cooldownLeft = resendCooldown.inSeconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _cooldownLeft--);
      if (_cooldownLeft <= 0) t.cancel();
    });
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await ref.read(authRepositoryProvider).verifySignupCode(
            email: cleanText(_email.text),
            code: _code.text.trim(),
          );
      ref.read(pendingEmailProvider.notifier).set(null);
      if (mounted) context.go(safeNext(widget.next) ?? '/');
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeAuthError(e);
        });
      }
    }
  }

  Future<void> _resend() async {
    if (_resending || _cooldownLeft > 0) return;
    final emailError = validateEmail(_email.text);
    if (emailError != null) {
      setState(() => _error = emailError);
      return;
    }
    setState(() {
      _resending = true;
      _error = null;
      _info = null;
    });
    try {
      await ref.read(authRepositoryProvider).resendSignupCode(cleanText(_email.text));
      if (!mounted) return;
      setState(() {
        _resending = false;
        _info = 'Ti abbiamo inviato un nuovo codice';
      });
      _startCooldown();
    } catch (e) {
      if (mounted) {
        setState(() {
          _resending = false;
          _error = describeAuthError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final waiting = _cooldownLeft > 0;
    return AuthScaffold(
      title: 'Conferma la tua email',
      children: [
        const Text(
          "Ti abbiamo inviato un codice di 6 cifre per email. Scrivilo qui sotto. "
          "Se non lo trovi, guarda anche nella posta indesiderata.",
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                key: const Key('verify-email'),
                controller: _email,
                decoration: const InputDecoration(labelText: 'Email'),
                keyboardType: TextInputType.emailAddress,
                validator: validateEmail,
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const Key('verify-code'),
                controller: _code,
                decoration: const InputDecoration(labelText: 'Codice di 6 cifre'),
                keyboardType: TextInputType.number,
                autofillHints: const [AutofillHints.oneTimeCode],
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(6),
                ],
                onFieldSubmitted: (_) => _submit(),
                validator: validateCode,
              ),
            ],
          ),
        ),
        if (_error != null) ...[const SizedBox(height: 12), FormMessage(_error!)],
        if (_info != null) ...[const SizedBox(height: 12), FormMessage(_info!, isError: false)],
        const SizedBox(height: 20),
        BusyButton(key: const Key('verify-submit'), label: 'Conferma', busy: _busy, onPressed: _submit),
        const SizedBox(height: 8),
        TextButton(
          key: const Key('verify-resend'),
          onPressed: (waiting || _resending) ? null : _resend,
          child: Text(waiting ? 'Invia di nuovo tra $_cooldownLeft s' : 'Invia di nuovo'),
        ),
      ],
    );
  }
}
