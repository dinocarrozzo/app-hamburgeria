import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'brand.dart';
import 'config_error_page.dart';
import 'core/deep_link_binding.dart';
import 'consent/pending_consent.dart';
import 'push/notification_permission.dart';
import 'push/push_lifecycle.dart';
import 'push/push_open.dart';
import 'router.dart';
import 'theme.dart';

/// L'app è solo in italiano: testi dei widget di sistema (date, «Annulla», «Incolla»,
/// lettori di schermo) in italiano qualunque sia la lingua del telefono.
const appLocale = Locale('it');
const appLocalizationsDelegates = GlobalMaterialLocalizations.delegates;

/// App senza configurazione di Supabase: solo la pagina d'errore.
class ConfigErrorApp extends StatelessWidget {
  const ConfigErrorApp({super.key, this.missing = const []});

  final List<String> missing;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: appName,
        debugShowCheckedModeBanner: false,
        locale: appLocale,
        supportedLocales: const [appLocale],
        localizationsDelegates: appLocalizationsDelegates,
        theme: buildAppTheme(),
        themeMode: ThemeMode.dark,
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
      locale: appLocale,
      supportedLocales: const [appLocale],
      localizationsDelegates: appLocalizationsDelegates,
      theme: buildAppTheme(),
      themeMode: ThemeMode.dark,
      routerConfig: router,
      builder: (context, child) => PushLifecycle(
        child: DeepLinkBinding(
          router: router,
          child: PushOpenBinding(
            router: router,
            child: PendingConsentApplier(
              child: NewLoginWatcher(router: router, child: child ?? const SizedBox.shrink()),
            ),
          ),
        ),
      ),
    );
  }
}
