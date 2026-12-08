import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../push/push_lifecycle.dart';
import '../shell/admin_shell.dart';
import 'login_page.dart';
import 'role_provider.dart';

class AuthGate extends ConsumerWidget {
  const AuthGate({super.key, this.pages = const {}});

  final Map<AdminSection, WidgetBuilder> pages;

  static const _loading = Scaffold(body: Center(child: CircularProgressIndicator()));

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      PushLifecycle(child: _page(context, ref));

  Widget _page(BuildContext context, WidgetRef ref) {
    final userAsync = ref.watch(authUserIdProvider);
    if (userAsync.hasError) return const _GateErrorPage();
    if (!userAsync.hasValue) return _loading;
    final userId = userAsync.requireValue;
    if (userId == null) return const LoginPage();

    final profileAsync = ref.watch(currentProfileProvider);
    // Anche durante un ricaricamento: mai mostrare il profilo precedente.
    if (profileAsync.isLoading) return _loading;
    if (profileAsync.hasError) return const _GateErrorPage();
    final profile = profileAsync.value;
    if (profile == null || profile.id != userId) return _loading;

    switch (profile.role) {
      case AppRole.customer:
        return const _UnauthorizedPage();
      case AppRole.staff:
        if (profile.locationId == null) return const _GateErrorPage();
        return AdminShell(key: ValueKey(profile.id), profile: profile, pages: pages);
      case AppRole.admin:
        return AdminShell(key: ValueKey(profile.id), profile: profile, pages: pages);
    }
  }
}

class _MessagePage extends ConsumerWidget {
  const _MessagePage({required this.message, required this.showRetry});

  final String message;
  final bool showRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message,
                  style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                children: [
                  if (showRetry)
                    FilledButton(
                      onPressed: () {
                        ref.invalidate(authUserIdProvider);
                        ref.invalidate(currentProfileProvider);
                      },
                      child: const Text('Riprova'),
                    ),
                  OutlinedButton(
                    onPressed: () async {
                      try {
                        await ref.read(authRepositoryProvider).signOut();
                      } catch (e) {
                        debugPrint('Uscita non riuscita (${e.runtimeType})');
                      }
                    },
                    child: const Text('Esci'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UnauthorizedPage extends StatelessWidget {
  const _UnauthorizedPage();

  @override
  Widget build(BuildContext context) =>
      const _MessagePage(message: 'Accesso non autorizzato', showRetry: false);
}

class _GateErrorPage extends StatelessWidget {
  const _GateErrorPage();

  @override
  Widget build(BuildContext context) => const _MessagePage(
        message: 'Impossibile caricare il profilo. Riprova oppure esci.',
        showRetry: true,
      );
}
