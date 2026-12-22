import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'auth_errors.dart';
import 'auth_widgets.dart';
import 'role_provider.dart';
import 'validators.dart';

/// Modulo «nuova password» (min 8 caratteri, doppio inserimento) condiviso dal recupero e da
/// «Cambia password». Salva con `updatePassword` sulla sessione corrente; gli errori sono
/// messaggi fissi in italiano. Dopo il salvataggio chiama [onSaved].
class NewPasswordForm extends ConsumerStatefulWidget {
  const NewPasswordForm({super.key, required this.onSaved, this.info});

  final VoidCallback onSaved;

  /// Messaggio di esito sopra il modulo (es. «Codice verificato»).
  final String? info;

  @override
  ConsumerState<NewPasswordForm> createState() => _NewPasswordFormState();
}

class _NewPasswordFormState extends ConsumerState<NewPasswordForm> {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authRepositoryProvider).updatePassword(_password.text);
      if (!mounted) return;
      setState(() => _busy = false);
      widget.onSaved();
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
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.info != null) ...[
            FormMessage(widget.info!, isError: false),
            const SizedBox(height: 16),
          ],
          Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PasswordField(
                  controller: _password,
                  label: 'Nuova password',
                  helperText: 'Almeno 8 caratteri',
                  textInputAction: TextInputAction.next,
                  validator: validateNewPassword,
                ),
                const SizedBox(height: 12),
                PasswordField(
                  controller: _confirm,
                  label: 'Ripeti la nuova password',
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) => _save(),
                  validator: (v) => v == _password.text ? null : 'Le due password non coincidono',
                ),
              ],
            ),
          ),
          if (_error != null) ...[const SizedBox(height: 12), FormMessage(_error!)],
          const SizedBox(height: 20),
          BusyButton(label: 'Salva la nuova password', busy: _busy, onPressed: _save),
        ],
      );
}
