import 'package:customer/app.dart';
import 'package:customer/auth/auth_repository.dart';
import 'package:customer/core/deep_link_binding.dart';
import 'package:customer/profile/profile_repository.dart';
import 'package:customer/push/push_registrar.dart';
import 'package:customer/push/push_token_source.dart';
import 'package:customer/router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'fakes.dart';

const profile1 = CustomerProfile(
  id: 'u-1',
  role: 'customer',
  fullName: 'Mario Rossi',
  phone: '+39 333 1234567',
  email: 'mario@posta.it',
);

/// Tutto quello che un test può controllare dell'app avviata.
class TestApp {
  TestApp(this.tester, this.auth, this.profiles, this.push, this.tokens, this.links);

  final WidgetTester tester;
  final FakeAuthRepository auth;
  final FakeProfileRepository profiles;
  final FakePushBackend push;
  final FakePushTokenSource tokens;
  final FakeLinkSource links;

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
}) async {
  final callLog = log ?? auth?.log ?? CallLog();
  final a = auth ?? FakeAuthRepository(userId: userId, log: callLog);
  final p = profiles ?? FakeProfileRepository({'u-1': profile1});
  final backend = FakePushBackend(log: callLog, sessionUser: () => a.userId);
  final tokens = FakePushTokenSource();
  final l = links ?? FakeLinkSource();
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
    ],
    child: const CustomerApp(),
  ));
  await tester.pumpAndSettle();
  return TestApp(tester, a, p, backend, tokens, l);
}
