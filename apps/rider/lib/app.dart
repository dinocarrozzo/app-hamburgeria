// Adattato da apps/customer/lib/app.dart (piano Fase 3, B4).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'brand.dart';
import 'config_error_page.dart';
import 'core/visibility.dart';
import 'push/foreground_alarm.dart';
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
        darkTheme: buildAppTheme(brightness: Brightness.dark),
        home: ConfigErrorPage(missing: missing),
      );
}

class RiderApp extends ConsumerWidget {
  const RiderApp({super.key});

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
      darkTheme: buildAppTheme(brightness: Brightness.dark),
      routerConfig: router,
      builder: (context, child) => ForegroundObserver(
        child: PushLifecycle(
          child: PushOpenBinding(
            router: router,
            child: AlarmBanner(router: router, child: child ?? const SizedBox.shrink()),
          ),
        ),
      ),
    );
  }
}
