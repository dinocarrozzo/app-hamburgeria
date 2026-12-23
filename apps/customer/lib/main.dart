import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'auth/auth_repository.dart';
import 'checkout/delivery_zones.dart';
import 'core/app_config.dart';
import 'core/deep_link_binding.dart';
import 'core/key_value_store.dart';
import 'core/supabase_client.dart';
import 'loyalty/loyalty_repository.dart';
import 'menu/menu_repository.dart';
import 'news/campaigns_repository.dart';
import 'news/news_repository.dart';
import 'orders/orders_repository.dart';
import 'profile/profile_repository.dart';
import 'push/firebase_messaging_facade.dart';
import 'push/messaging_facade.dart';
import 'push/notification_device.dart';
import 'push/push_registrar.dart';
import 'push/push_setup.dart';
import 'push/push_token_source.dart';
import 'tracking/tracking_repository.dart';
import 'consent/consent_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const config = AppConfig.fromEnvironment;
  if (!config.isComplete) {
    runApp(ConfigErrorApp(missing: config.missing));
    return;
  }
  await initializeSupabase(config);
  final client = Supabase.instance.client;
  final platform = pushPlatformFor(isWeb: kIsWeb, platform: defaultTargetPlatform);
  const device = PlatformNotificationDevice();
  Future<PushSetup> setupPush() => initPushSetup(
        platform: platform,
        initializeFirebase: () => Firebase.initializeApp(),
        createMessaging: () => FirebaseMessagingFacade(
          // Android 13 (API 33) introduce il dialogo del permesso; stato non leggibile: si prova a chiedere.
          deniedIsFinal: () async => platform == 'ios' || ((await device.status())?.sdk ?? 33) < 33,
        ),
      );
  final push = await setupPush();
  final store = await SharedPreferencesStore.open();
  runApp(ProviderScope(
    overrides: [
      // Ogni repository va sovrascritto qui (decisions §3).
      authRepositoryProvider.overrideWithValue(SupabaseAuthRepository(client)),
      profileRepositoryProvider.overrideWithValue(SupabaseProfileRepository(client)),
      menuRepositoryProvider.overrideWithValue(SupabaseMenuRepository(client)),
      newsRepositoryProvider.overrideWithValue(SupabaseNewsRepository(client)),
      campaignsRepositoryProvider.overrideWithValue(SupabaseCampaignsRepository(client)),
      loyaltyRepositoryProvider.overrideWithValue(SupabaseLoyaltyRepository(client)),
      ordersRepositoryProvider.overrideWithValue(SupabaseOrdersRepository(client)),
      deliveryZonesRepositoryProvider.overrideWithValue(SupabaseDeliveryZonesRepository(client)),
      trackingRepositoryProvider.overrideWithValue(SupabaseTrackingRepository(client)),
      consentRepositoryProvider.overrideWithValue(SupabaseConsentRepository(client)),
      keyValueStoreProvider.overrideWithValue(store),
      pushBackendProvider.overrideWithValue(SupabasePushBackend(client)),
      pushSetupProvider.overrideWith(() => PushSetupController(initial: push, init: setupPush)),
      pushTokenSourceProvider.overrideWith((ref) => ref.watch(pushSetupProvider).source),
      messagingFacadeProvider.overrideWith((ref) => ref.watch(pushSetupProvider).messaging),
      if (platform != null) linkSourceProvider.overrideWithValue(AppLinksSource()),
    ],
    child: const CustomerApp(),
  ));
}
