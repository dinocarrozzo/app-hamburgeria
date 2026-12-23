import 'package:customer/app.dart';
import 'package:customer/auth/auth_repository.dart';
import 'package:customer/cart/add_to_cart.dart';
import 'package:customer/cart/cart_controller.dart';
import 'package:customer/checkout/delivery_zones.dart';
import 'package:customer/checkout/location_fix.dart';
import 'package:customer/checkout/order_submitter.dart';
import 'package:customer/core/deep_link_binding.dart';
import 'package:customer/core/key_value_store.dart';
import 'package:customer/core/rome_time.dart';
import 'package:customer/loyalty/loyalty_repository.dart';
import 'package:customer/menu/menu_providers.dart';
import 'package:customer/menu/menu_repository.dart';
import 'package:customer/news/campaigns_repository.dart';
import 'package:customer/news/news_repository.dart';
import 'package:customer/orders/order_refresh.dart';
import 'package:customer/orders/orders_repository.dart';
import 'package:customer/profile/profile_repository.dart';
import 'package:customer/push/push_registrar.dart';
import 'package:customer/push/push_setup.dart';
import 'package:customer/push/push_token_source.dart';
import 'package:customer/router.dart';
import 'package:customer/core/link_opener.dart';
import 'package:customer/tracking/tracking_repository.dart';
import 'package:customer/push/messaging_facade.dart';
import 'package:customer/push/notification_device.dart';
import 'package:customer/push/notification_permission.dart';
import 'package:customer/consent/consent_repository.dart';
import 'package:customer/profile/export_data.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'fakes.dart';
import 'menu_fixtures.dart';
import 'orders_fakes.dart';
import 'consent_fakes.dart';
import 'push_fakes.dart';
import 'tracking_fakes.dart';

/// Ora fissa dei test: mercoledì 16/12/2026 alle 21:00 di Roma (Lequile aperta).
final defaultNow = romeWallClock(2026, 12, 16, 21, 0);

const profile1 = CustomerProfile(
  id: 'u-1',
  role: 'customer',
  fullName: 'Mario Rossi',
  phone: '+39 333 1234567',
  email: 'mario@posta.it',
);

/// Tutto quello che un test può controllare dell'app avviata.
class TestApp {
  TestApp(this.tester, this.auth, this.profiles, this.push, this.tokens, this.links, this.menu, this.news,
      this.campaigns, this.loyalty, this.store, this.added, this.orders, this.zones, this.fix);

  final WidgetTester tester;
  final FakeAuthRepository auth;
  final FakeProfileRepository profiles;
  final FakePushBackend push;
  final FakePushTokenSource tokens;
  final FakeLinkSource links;
  final FakeMenuRepository menu;
  final FakeNewsRepository news;
  final FakeCampaignsRepository campaigns;
  final FakeLoyaltyRepository loyalty;
  final MemoryKeyValueStore store;

  /// Righe passate al carrello dalla scheda prodotto.
  final List<ProductSelection> added;
  final FakeOrdersRepository orders;
  final FakeDeliveryZonesRepository zones;
  final FakeLocationFix fix;

  // Blocco E
  late final FakeTrackingRepository tracking;
  late final FakeLinkOpener opener;
  late final FakeMessaging? messaging;
  late final FakeAppSettingsOpener settings;
  late final FakeConsentRepository consent;
  late final FakeDataSharer sharer;

  ProviderContainer get container =>
      ProviderScope.containerOf(tester.element(find.byType(CustomerApp)));

  GoRouter get router => container.read(routerProvider);

  String get location => router.state.uri.toString();

  Future<void> go(String location) async {
    router.go(location);
    await tester.pumpAndSettle();
  }
}

/// Avvia l'app completa (router, splash, shell) con i repository finti.
Future<TestApp> pumpCustomerApp(
  WidgetTester tester, {
  String? userId,
  FakeAuthRepository? auth,
  FakeProfileRepository? profiles,
  FakeLinkSource? links,
  CallLog? log,
  double textScale = 1,
  FakeMenuRepository? menu,
  FakeNewsRepository? news,
  FakeCampaignsRepository? campaigns,
  FakeLoyaltyRepository? loyalty,
  MemoryKeyValueStore? store,
  DateTime? now,
  /// null = il carrello vero (Blocco D).
  AddToCartResult? addResult,
  FakeOrdersRepository? orders,
  FakeDeliveryZonesRepository? zones,
  FakeLocationFix? fix,
  bool settle = true,
  FakeTrackingRepository? tracking,
  /// null = nessun push (web, Firebase non configurato).
  FakeMessaging? messaging,
  FakePushTokenSource? tokens,
  FakeConsentRepository? consent,
  FakeNotificationDevice? device,
  /// Avvio di Firebase per la schermata «Stato notifiche»; predefinito: avviato.
  PushSetupController Function()? pushSetup,
}) async {
  final cr = consent ?? FakeConsentRepository();
  final sharer = FakeDataSharer();
  final settings = FakeAppSettingsOpener();
  final tr = tracking ?? FakeTrackingRepository();
  final op = FakeLinkOpener();
  final o = orders ?? FakeOrdersRepository();
  final z = zones ?? FakeDeliveryZonesRepository();
  final f = fix ?? FakeLocationFix();
  var keys = 0;
  final callLog = log ?? auth?.log ?? CallLog();
  final a = auth ?? FakeAuthRepository(userId: userId, log: callLog);
  final p = profiles ?? FakeProfileRepository({'u-1': profile1});
  p.log ??= callLog;
  final backend = FakePushBackend(log: callLog, sessionUser: () => a.userId);
  final tok = tokens ?? FakePushTokenSource();
  final l = links ?? FakeLinkSource();
  final m = menu ?? FakeMenuRepository();
  final n = news ?? FakeNewsRepository();
  final c = campaigns ?? FakeCampaignsRepository();
  final y = loyalty ?? FakeLoyaltyRepository();
  // Di norma la sede è già scelta (Lequile): la schermata di scelta ha i suoi test.
  final kv = store ?? MemoryKeyValueStore({lastLocationKey: lequileId});
  final added = <ProductSelection>[];
  final clock = now ?? defaultNow;
  if (textScale != 1) {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }
  await tester.pumpWidget(ProviderScope(
    overrides: [
      authRepositoryProvider.overrideWithValue(a),
      profileRepositoryProvider.overrideWithValue(p),
      pushBackendProvider.overrideWithValue(backend),
      pushTokenSourceProvider
          .overrideWith((ref) => pushSetup == null ? tok : ref.watch(pushSetupProvider).source),
      messagingFacadeProvider.overrideWithValue(messaging),
      appSettingsOpenerProvider.overrideWithValue(settings),
      consentRepositoryProvider.overrideWithValue(cr),
      notificationDeviceProvider.overrideWithValue(device ?? FakeNotificationDevice()),
      pushSetupProvider.overrideWith(
          pushSetup ?? () => PushSetupController(initial: PushSetup(tok, messaging ?? FakeMessaging()))),
      dataSharerProvider.overrideWithValue(sharer),
      pushTimeoutProvider.overrideWithValue(const Duration(seconds: 1)),
      linkSourceProvider.overrideWithValue(l),
      menuRepositoryProvider.overrideWithValue(m),
      newsRepositoryProvider.overrideWithValue(n),
      campaignsRepositoryProvider.overrideWithValue(c),
      loyaltyRepositoryProvider.overrideWithValue(y),
      keyValueStoreProvider.overrideWithValue(kv),
      clockProvider.overrideWithValue(() => clock),
      addToCartProvider.overrideWith((ref) => (s, {replaceCart = false}) async {
            added.add(s);
            return addResult ?? ref.read(cartProvider.notifier).add(s, replaceCart: replaceCart);
          }),
      ordersRepositoryProvider.overrideWithValue(o),
      deliveryZonesRepositoryProvider.overrideWithValue(z),
      locationFixProvider.overrideWithValue(f),
      orderSubmitterProvider.overrideWith((ref) => OrderSubmitter(
            repository: o,
            store: kv,
            newKey: () => 'key-${++keys}',
            clock: () => clock,
            timeout: const Duration(seconds: 5),
          )),
      orderPollIntervalProvider.overrideWithValue(const Duration(seconds: 12)),
      trackingRepositoryProvider.overrideWithValue(tr),
      trackingPollIntervalProvider.overrideWithValue(const Duration(seconds: 5)),
      linkOpenerProvider.overrideWithValue(op),
    ],
    child: const CustomerApp(),
  ));
  if (settle) await tester.pumpAndSettle();
  return TestApp(tester, a, p, backend, tok, l, m, n, c, y, kv, added, o, z, f)
    ..tracking = tr
    ..opener = op
    ..messaging = messaging
    ..settings = settings
    ..consent = cr
    ..sharer = sharer;
}
