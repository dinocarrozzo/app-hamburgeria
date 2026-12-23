import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth/auth_gate.dart';
import 'auth/role_provider.dart';
import 'config_error_page.dart';
import 'core/image_uploader.dart';
import 'core/supabase_client.dart';
import 'customers/customers_page.dart';
import 'customers/customers_repository.dart';
import 'device/device_controls.dart';
import 'loyalty/loyalty_page.dart';
import 'map/deliveries_map_page.dart';
import 'loyalty/loyalty_repository.dart';
import 'menu/menu_page.dart';
import 'menu/menu_repository.dart';
import 'news/news_page.dart';
import 'news/news_repository.dart';
import 'zones/zone_page.dart';
import 'zones/zone_repository.dart';
import 'orders/orders_page.dart';
import 'orders/orders_repository.dart';
import 'promotions/campaigns_repository.dart';
import 'promotions/promotions_page.dart';
import 'push/firebase_messaging_facade.dart';
import 'push/messaging_facade.dart';
import 'push/push_open.dart';
import 'push/push_registrar.dart';
import 'push/push_setup.dart';
import 'push/push_token_source.dart';
import 'riders/riders_page.dart';
import 'riders/riders_repository.dart';
import 'shell/admin_shell.dart';

const appTitle = 'Hamburgeria — Pannello';

/// Unico punto in cui i task successivi registrano le pagine delle sezioni.
final Map<AdminSection, WidgetBuilder> adminPages = {
  AdminSection.orders: (_) => const OrdersPage(),
  AdminSection.menu: (_) => const MenuPage(),
  AdminSection.loyalty: (_) => const LoyaltyPage(),
  AdminSection.news: (_) => const NewsPage(),
  AdminSection.zones: (_) => const ZonePage(),
  AdminSection.promotions: (_) => const PromotionsPage(),
  AdminSection.customers: (_) => const CustomersPage(),
  AdminSection.riders: (_) => const RidersPage(),
  AdminSection.map: (_) => const DeliveriesMapPage(),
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

/// Push e funzioni del tablet: FCM solo su Android con Firebase configurato, altrimenti
/// "nessun push" (web, test, build senza google-services.json).
List<Override> platformOverrides(PushSetup push, {required bool isAndroid}) => [
      pushTokenSourceProvider.overrideWithValue(push.source),
      messagingFacadeProvider.overrideWithValue(push.messaging),
      if (isAndroid) deviceControlsProvider.overrideWithValue(MethodChannelDeviceControls()),
    ];

class AdminApp extends StatelessWidget {
  const AdminApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: appTitle,
        theme: buildAppTheme(),
        // PushOpenBinding sopra l'AuthGate: un tap su una notifica ad app chiusa è raccolto
        // subito e consegnato alla pagina Ordini dopo l'accesso.
        home: PushOpenBinding(child: AuthGate(pages: adminPages)),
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
  final isAndroid = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  final push = await initPushSetup(
    isAndroid: isAndroid,
    initializeFirebase: () => Firebase.initializeApp(),
    createMessaging: FirebaseMessagingFacade.new,
  );
  runApp(ProviderScope(
    overrides: [
      authRepositoryProvider.overrideWithValue(SupabaseAuthRepository(client)),
      pushBackendProvider.overrideWithValue(SupabasePushBackend(client)),
      ordersRepositoryProvider.overrideWithValue(SupabaseOrdersRepository(client)),
      menuRepositoryProvider.overrideWithValue(SupabaseMenuRepository(client)),
      loyaltyRepositoryProvider.overrideWithValue(SupabaseLoyaltyRepository(client)),
      newsRepositoryProvider.overrideWithValue(SupabaseNewsRepository(client)),
      zoneRepositoryProvider.overrideWithValue(SupabaseZoneRepository(client)),
      campaignsRepositoryProvider.overrideWithValue(SupabaseCampaignsRepository(client)),
      imageUploaderProvider.overrideWithValue(SupabaseImageUploader(client)),
      customersRepositoryProvider.overrideWithValue(SupabaseCustomersRepository(client)),
      ridersRepositoryProvider.overrideWithValue(SupabaseRidersRepository(client)),
      ...platformOverrides(push, isAndroid: isAndroid),
      // alertPlayerProvider: predefinito AudioplayersAlertPlayer (assets/alert.wav).
      // fileSaverProvider, linkOpenerProvider, imagePickerSourceProvider (core/external_actions.dart)
      // e mapTileConfigProvider (MAP_TILE_URL) hanno già l'implementazione reale come predefinita.
    ],
    child: const AdminApp(),
  ));
}
