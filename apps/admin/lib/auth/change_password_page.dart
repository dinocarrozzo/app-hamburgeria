import 'package:material_ui/material_ui.dart';

import 'auth_widgets.dart';
import 'new_password_form.dart';

/// «Cambia password» dopo l'accesso: la password attuale non serve (la sessione è valida).
class ChangePasswordPage extends StatelessWidget {
  const ChangePasswordPage({super.key});

  @override
  Widget build(BuildContext context) {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    return AuthScaffold(
      title: 'Cambia password',
      children: [
        const Text(
          'Scegli la nuova password. Non serve quella attuale: sei già dentro.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        NewPasswordForm(
          onSaved: () {
            messenger.showSnackBar(const SnackBar(content: Text('Password cambiata')));
            navigator.pop();
          },
        ),
      ],
    );
  }
}
