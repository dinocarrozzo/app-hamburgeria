import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'account_gate.dart';
import 'auth_errors.dart';
import 'auth_repository.dart';
import 'auth_widgets.dart';
import 'login_page.dart';
import 'session.dart';
import 'validators.dart';

class SignupPage extends ConsumerStatefulWidget {
  const SignupPage({super.key, this.next});

  final String? next;

  @override
  ConsumerState<SignupPage> createState() => _SignupPageState();
}

class _SignupPageState extends ConsumerState<SignupPage> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _privacyRead = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final email = cleanText(_email.text);
    try {
      final result = await ref.read(authRepositoryProvider).signUp(
            email: email,
            password: _password.text,
            fullName: cleanText(_name.text),
            phone: cleanText(_phone.text),
          );
      if (!mounted) return;
      if (result == SignUpResult.confirmationRequired) {
        ref.read(pendingEmailProvider.notifier).set(email);
        final next = safeNext(widget.next);
        context.go(Uri(path: '/verify', queryParameters: {
          'sent': '1',
          'next': ?next,
        }).toString());
      } else {
        context.go(safeNext(widget.next) ?? '/');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeAuthError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      title: 'Crea un account',
      children: [
        const Text(
          'Con un account ordini a Lequile, segui i tuoi ordini e raccogli punti.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        AutofillGroup(
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  key: const Key('signup-name'),
                  controller: _name,
                  decoration: const InputDecoration(labelText: 'Nome e cognome'),
                  textCapitalization: TextCapitalization.words,
                  autofillHints: const [AutofillHints.name],
                  textInputAction: TextInputAction.next,
                  validator: validateFullName,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('signup-phone'),
                  controller: _phone,
                  decoration: const InputDecoration(
                    labelText: 'Telefono',
                    helperText: 'Serve al locale per contattarti sull\'ordine',
                  ),
                  keyboardType: TextInputType.phone,
                  autofillHints: const [AutofillHints.telephoneNumber],
                  textInputAction: TextInputAction.next,
                  validator: validatePhone,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('signup-email'),
                  controller: _email,
                  decoration: const InputDecoration(labelText: 'Email'),
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  textInputAction: TextInputAction.next,
                  validator: validateEmail,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('signup-password'),
                  controller: _password,
                  decoration: const InputDecoration(
                    labelText: 'Password',
                    helperText: 'Almeno 8 caratteri',
                  ),
                  obscureText: true,
                  autofillHints: const [AutofillHints.newPassword],
                  validator: validatePassword,
                ),
                const SizedBox(height: 12),
                FormField<bool>(
                  key: const Key('signup-privacy'),
                  initialValue: _privacyRead,
                  validator: (_) => _privacyRead ? null : "Conferma di aver letto l'informativa",
                  builder: (field) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CheckboxListTile(
                        key: const Key('signup-privacy-check'),
                        value: _privacyRead,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: const Text("Ho letto l'informativa privacy"),
                        onChanged: (v) {
                          setState(() => _privacyRead = v ?? false);
                          field.didChange(v);
                        },
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: () => context.push('/privacy'),
                          child: const Text("Leggi l'informativa privacy"),
                        ),
                      ),
                      if (field.hasError)
                        Text(field.errorText!,
                            style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          FormMessage(_error!),
        ],
        const SizedBox(height: 20),
        BusyButton(
            key: const Key('signup-submit'), label: 'Crea account', busy: _busy, onPressed: _submit),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => context.go(withNext('/login', widget.next)),
          child: const Text('Hai già un account? Accedi'),
        ),
      ],
    );
  }
}
