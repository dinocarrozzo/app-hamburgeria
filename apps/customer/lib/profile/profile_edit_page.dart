import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/session.dart';
import '../auth/validators.dart';
import '../core/errors.dart';
import '../core/load_errors.dart';
import 'profile_repository.dart';

/// Modifica di nome e telefono (`/profile/edit`). L'email si mostra ma non si cambia (fuori
/// perimetro nella v1, D19).
class ProfileEditPage extends ConsumerStatefulWidget {
  const ProfileEditPage({super.key});

  @override
  ConsumerState<ProfileEditPage> createState() => _ProfileEditPageState();
}

class _ProfileEditPageState extends ConsumerState<ProfileEditPage> {
  final _form = GlobalKey<FormState>();
  TextEditingController? _name;
  TextEditingController? _phone;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name?.dispose();
    _phone?.dispose();
    super.dispose();
  }

  Future<void> _save(CustomerProfile p) async {
    if (_busy || !(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(profileRepositoryProvider).update(
            p.id,
            fullName: cleanText(_name!.text),
            phone: cleanText(_phone!.text),
          );
      ref.invalidate(currentCustomerProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Dati salvati')));
      context.canPop() ? context.pop() : context.go('/profile');
    } catch (e) {
      debugPrint('Profilo: salvataggio non riuscito (${e.runtimeType})');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = isNetworkError(e) ? networkErrorMessage : genericErrorMessage;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(currentCustomerProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('I miei dati')),
      body: profile.when(
        loading: () => const Center(child: CircularProgressIndicator(semanticsLabel: 'Caricamento')),
        error: (_, _) => const Center(child: Text(genericErrorMessage)),
        data: (p) {
          if (p == null) return const SizedBox.shrink();
          _name ??= TextEditingController(text: p.fullName ?? '');
          _phone ??= TextEditingController(text: p.phone ?? '');
          return Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                TextFormField(
                  key: const Key('edit-name'),
                  controller: _name,
                  enabled: !_busy,
                  textCapitalization: TextCapitalization.words,
                  autofillHints: const [AutofillHints.name],
                  decoration: const InputDecoration(labelText: 'Nome e cognome', border: OutlineInputBorder()),
                  validator: validateFullName,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  key: const Key('edit-phone'),
                  controller: _phone,
                  enabled: !_busy,
                  keyboardType: TextInputType.phone,
                  autofillHints: const [AutofillHints.telephoneNumber],
                  decoration: const InputDecoration(labelText: 'Telefono', border: OutlineInputBorder()),
                  validator: validatePhone,
                ),
                const SizedBox(height: 16),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Email'),
                  subtitle: Text(p.email ?? ''),
                ),
                const Text("L'email non si può cambiare dall'app."),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Semantics(
                    liveRegion: true,
                    child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton(
                  key: const Key('edit-save'),
                  onPressed: _busy ? null : () => _save(p),
                  child: const Text('Salva'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
