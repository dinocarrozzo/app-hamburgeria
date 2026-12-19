import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'auth/auth_repository.dart';
import 'auth/rider_access.dart';
import 'core/app_config.dart';
import 'core/key_value_store.dart';
import 'core/supabase_client.dart';
import 'deliveries/deliveries_repository.dart';
import 'push/firebase_messaging_facade.dart';
import 'push/messaging_facade.dart';
import 'push/push_registrar.dart';
import 'push/push_setup.dart';
import 'push/push_token_source.dart';
import 'report/report_repository.dart';
import 'shift/shift_repository.dart';
import 'tracking/geolocator_position_source.dart';
import 'tracking/location_backend.dart';
import 'tracking/position_source.dart';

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
  final push = await initPushSetup(
    platform: platform,
    initializeFirebase: () => Firebase.initializeApp(),
    createMessaging: FirebaseMessagingFacade.new,
  );
  final store = await SharedPreferencesStore.open();
  runApp(ProviderScope(
    overrides: [
      // Ogni repository va sovrascritto qui (decisions §3).
      authRepositoryProvider.overrideWithValue(SupabaseAuthRepository(client)),
      riderProfileRepositoryProvider.overrideWithValue(SupabaseRiderProfileRepository(client)),
      keyValueStoreProvider.overrideWithValue(store),
      shiftRepositoryProvider.overrideWithValue(SupabaseShiftRepository(client)),
      reportRepositoryProvider.overrideWithValue(SupabaseReportRepository(client)),
      deliveriesRepositoryProvider.overrideWithValue(SupabaseDeliveriesRepository(client)),
      deliveriesSignalProvider.overrideWithValue(SupabaseDeliveriesSignal(client)),
      positionSourceProvider.overrideWithValue(const GeolocatorPositionSource()),
      locationBackendProvider.overrideWithValue(SupabaseLocationBackend(client)),
      pushBackendProvider.overrideWithValue(SupabasePushBackend(client)),
      pushTokenSourceProvider.overrideWithValue(push.source),
      messagingFacadeProvider.overrideWithValue(push.messaging),
    ],
    child: const RiderApp(),
  ));
}
