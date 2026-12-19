// Adattato da apps/customer/lib/auth/login_page.dart (piano Fase 3, D3): nessuna registrazione
// e nessun «Continua senza account». Gli account dei rider li crea il titolare.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../brand.dart';
import 'account_gate.dart';
import 'auth_errors.dart';
import 'auth_repository.dart';
import 'auth_widgets.dart';
import 'validators.dart';

/// Percorso [path] che porta con sé la destinazione di ritorno [next] (se sicura).
String withNext(String path, String? next) {
  final safe = safeNext(next);
  return safe == null ? path : Uri(path: path, queryParameters: {'next': safe}).toString();
}

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key, this.next});

  /// Dove tornare dopo l'accesso.
  final String? next;

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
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
    try {
      await ref.read(authRepositoryProvider).signIn(
            email: cleanText(_email.text),
            password: _password.text,
          );
      // Il redirect del router porta comunque a destinazione (o alla pagina del ruolo).
      if (mounted) context.go(safeNext(widget.next) ?? '/');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = describeAuthError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      title: 'Accedi',
      children: [
        const BrandWordmark(size: 26),
        const SizedBox(height: 8),
        const Text(
          'Accedi con le credenziali che ti ha dato il locale.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        AutofillGroup(
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  key: const Key('login-email'),
                  controller: _email,
                  decoration: const InputDecoration(labelText: 'Email'),
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  textInputAction: TextInputAction.next,
                  validator: validateEmail,
                ),
                const SizedBox(height: 12),
                PasswordField(
                  fieldKey: const Key('login-password'),
                  controller: _password,
                  label: 'Password',
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) => _submit(),
                  validator: validatePasswordPresent,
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
        BusyButton(key: const Key('login-submit'), label: 'Accedi', busy: _busy, onPressed: _submit),
        const SizedBox(height: 8),
        TextButton(
          key: const Key('login-first-access'),
          onPressed: () => context.go(withNext('/reset', widget.next)),
          child: const Text('Primo accesso o password dimenticata?'),
        ),
      ],
    );
  }
}
