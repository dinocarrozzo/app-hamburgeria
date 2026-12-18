import 'package:customer/app.dart';
import 'package:customer/auth/auth_repository.dart';
import 'package:customer/cart/add_to_cart.dart';
import 'package:customer/core/deep_link_binding.dart';
import 'package:customer/core/key_value_store.dart';
import 'package:customer/core/rome_time.dart';
import 'package:customer/loyalty/loyalty_repository.dart';
import 'package:customer/menu/menu_repository.dart';
import 'package:customer/news/campaigns_repository.dart';
import 'package:customer/news/news_repository.dart';
import 'package:customer/profile/profile_repository.dart';
import 'package:customer/push/push_registrar.dart';
import 'package:customer/push/push_token_source.dart';
import 'package:customer/router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'fakes.dart';
import 'menu_fixtures.dart';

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
      this.campaigns, this.loyalty, this.store, this.added);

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
  AddToCartResult addResult = AddToCartResult.unavailable,
  bool settle = true,
}) async {
  final callLog = log ?? auth?.log ?? CallLog();
  final a = auth ?? FakeAuthRepository(userId: userId, log: callLog);
  final p = profiles ?? FakeProfileRepository({'u-1': profile1});
  final backend = FakePushBackend(log: callLog, sessionUser: () => a.userId);
  final tokens = FakePushTokenSource();
  final l = links ?? FakeLinkSource();
  final m = menu ?? FakeMenuRepository();
  final n = news ?? FakeNewsRepository();
  final c = campaigns ?? FakeCampaignsRepository();
  final y = loyalty ?? FakeLoyaltyRepository();
  final kv = store ?? MemoryKeyValueStore();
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
      pushTokenSourceProvider.overrideWithValue(tokens),
      pushTimeoutProvider.overrideWithValue(const Duration(seconds: 1)),
      linkSourceProvider.overrideWithValue(l),
      menuRepositoryProvider.overrideWithValue(m),
      newsRepositoryProvider.overrideWithValue(n),
      campaignsRepositoryProvider.overrideWithValue(c),
      loyaltyRepositoryProvider.overrideWithValue(y),
      keyValueStoreProvider.overrideWithValue(kv),
      clockProvider.overrideWithValue(() => clock),
      addToCartProvider.overrideWithValue((s) async {
        added.add(s);
        return addResult;
      }),
    ],
    child: const CustomerApp(),
  ));
  if (settle) await tester.pumpAndSettle();
  return TestApp(tester, a, p, backend, tokens, l, m, n, c, y, kv, added);
}
