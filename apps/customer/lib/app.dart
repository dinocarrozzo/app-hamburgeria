import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'brand.dart';
import 'config_error_page.dart';
import 'core/deep_link_binding.dart';
import 'push/push_lifecycle.dart';
import 'router.dart';
import 'theme.dart';

/// App senza configurazione di Supabase: solo la pagina d'errore.
class ConfigErrorApp extends StatelessWidget {
  const ConfigErrorApp({super.key, this.missing = const []});

  final List<String> missing;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: appName,
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(),
        darkTheme: buildAppTheme(brightness: Brightness.dark),
        home: ConfigErrorPage(missing: missing),
      );
}

class CustomerApp extends ConsumerWidget {
  const CustomerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    return MaterialApp.router(
      title: appName,
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      darkTheme: buildAppTheme(brightness: Brightness.dark),
      routerConfig: router,
      builder: (context, child) => PushLifecycle(
        child: DeepLinkBinding(router: router, child: child ?? const SizedBox.shrink()),
      ),
    );
  }
}
