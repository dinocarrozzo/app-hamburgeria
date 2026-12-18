import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Banner per gli ospiti (piano C2).
class RegisterBanner extends StatelessWidget {
  const RegisterBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: const Key('register-banner'),
      color: scheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Registrati per ordinare a Lequile, accumulare punti e ricevere le novità',
              style: TextStyle(color: scheme.onPrimaryContainer, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(onPressed: () => context.go('/signup'), child: const Text('Registrati')),
                OutlinedButton(onPressed: () => context.go('/login'), child: const Text('Accedi')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
