import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth/auth_gate.dart';
import 'auth/role_provider.dart';
import 'config_error_page.dart';
import 'core/supabase_client.dart';
import 'loyalty/loyalty_page.dart';
import 'loyalty/loyalty_repository.dart';
import 'menu/menu_page.dart';
import 'menu/menu_repository.dart';
import 'news/news_page.dart';
import 'news/news_repository.dart';
import 'orders/orders_page.dart';
import 'orders/orders_repository.dart';
import 'push/push_registrar.dart';
import 'shell/admin_shell.dart';

const appTitle = 'Hamburgeria — Pannello';

/// Unico punto in cui i task successivi registrano le pagine delle sezioni.
final Map<AdminSection, WidgetBuilder> adminPages = {
  AdminSection.orders: (_) => const OrdersPage(),
  AdminSection.menu: (_) => const MenuPage(),
  AdminSection.loyalty: (_) => const LoyaltyPage(),
  AdminSection.news: (_) => const NewsPage(),
};

ThemeData buildAppTheme() => ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepOrange),
    );

class ConfigErrorApp extends StatelessWidget {
  const ConfigErrorApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: appTitle,
        theme: buildAppTheme(),
        home: const ConfigErrorPage(),
      );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!isSupabaseConfigured) {
    runApp(const ConfigErrorApp());
    return;
  }
  await initializeSupabase();
  final client = Supabase.instance.client;
  runApp(ProviderScope(
    overrides: [
      authRepositoryProvider.overrideWithValue(SupabaseAuthRepository(client)),
      pushBackendProvider.overrideWithValue(SupabasePushBackend(client)),
      ordersRepositoryProvider.overrideWithValue(SupabaseOrdersRepository(client)),
      menuRepositoryProvider.overrideWithValue(SupabaseMenuRepository(client)),
      loyaltyRepositoryProvider.overrideWithValue(SupabaseLoyaltyRepository(client)),
      newsRepositoryProvider.overrideWithValue(SupabaseNewsRepository(client)),
      // alertPlayerProvider: predefinito AudioplayersAlertPlayer (assets/alert.wav).
    ],
    child: MaterialApp(
      title: appTitle,
      theme: buildAppTheme(),
      home: AuthGate(pages: adminPages),
    ),
  ));
}
