import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../brand.dart';
import 'account_gate.dart';
import 'auth_errors.dart';
import 'auth_failure.dart';
import 'auth_repository.dart';
import 'auth_widgets.dart';
import 'session.dart';
import 'validators.dart';

/// Percorso [path] che porta con sé la destinazione di ritorno [next] (se sicura).
String withNext(String path, String? next) {
  final safe = safeNext(next);
  return safe == null ? path : Uri(path: path, queryParameters: {'next': safe}).toString();
}

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key, this.next});

  /// Dove tornare dopo l'accesso (es. `/checkout`).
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
  bool _needsCode = false;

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
      _needsCode = false;
    });
    try {
      await ref.read(authRepositoryProvider).signIn(
            email: cleanText(_email.text),
            password: _password.text,
          );
      // Il redirect del router porta comunque a `next`; qui per sicurezza.
      if (mounted) context.go(safeNext(widget.next) ?? '/');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = describeAuthError(e);
        _needsCode = mapAuthError(e).kind == AuthFailureKind.emailNotConfirmed;
      });
    }
  }

  void _openCode() {
    ref.read(pendingEmailProvider.notifier).set(cleanText(_email.text));
    context.go(withNext('/verify', widget.next));
  }

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      title: 'Accedi',
      children: [
        const BrandWordmark(size: 26),
        const SizedBox(height: 8),
        Text(
          widget.next == null
              ? 'Accedi per ordinare, seguire i tuoi ordini e raccogliere punti.'
              : 'Per continuare accedi o crea un account.',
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
                TextFormField(
                  key: const Key('login-password'),
                  controller: _password,
                  decoration: const InputDecoration(labelText: 'Password'),
                  obscureText: true,
                  autofillHints: const [AutofillHints.password],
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
        if (_needsCode) ...[
          const SizedBox(height: 8),
          OutlinedButton(onPressed: _openCode, child: const Text('Inserisci il codice')),
        ],
        const SizedBox(height: 20),
        BusyButton(key: const Key('login-submit'), label: 'Accedi', busy: _busy, onPressed: _submit),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => context.go(withNext('/reset', widget.next)),
          child: const Text('Password dimenticata?'),
        ),
        TextButton(
          onPressed: () => context.go(withNext('/signup', widget.next)),
          child: const Text('Crea un account'),
        ),
        const Divider(height: 32),
        OutlinedButton(
          key: const Key('login-guest'),
          onPressed: () => context.go('/'),
          child: const Text('Continua senza account'),
        ),
      ],
    );
  }
}
