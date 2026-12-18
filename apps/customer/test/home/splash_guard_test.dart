import 'dart:async';

import 'package:customer/auth/account_gate.dart';
import 'package:customer/auth/session.dart';
import 'package:customer/core/deep_link_binding.dart';
import 'package:customer/home/splash_page.dart';
import 'package:customer/menu/menu_cache.dart';
import 'package:customer/menu/menu_models.dart';
import 'package:customer/menu/menu_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _Status extends Notifier<SessionStatus> {
  @override
  SessionStatus build() => SessionStatus.guest;
  void set(SessionStatus s) => state = s;
}

final _status = NotifierProvider<_Status, SessionStatus>(_Status.new);

void main() {
  testWidgets("splash: esce una volta sola, anche se cambia lo stato durante l'uscita",
      (t) async {
    final locations = Completer<Cached<List<Location>>>();
    final router = GoRouter(initialLocation: '/splash', routes: [
      GoRoute(path: '/splash', builder: (_, _) => const SplashPage()),
      GoRoute(path: '/', builder: (_, _) => const Text('home')),
      GoRoute(path: '/promo', builder: (_, _) => const Text('promo')),
    ]);
    addTearDown(router.dispose);
    final container = ProviderContainer(overrides: [
      sessionStatusProvider.overrideWith((ref) => ref.watch(_status)),
      locationsProvider.overrideWith((ref) => locations.future),
    ]);
    addTearDown(container.dispose);
    container.read(startupLinkProvider.notifier).set('/promo');
    await t.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: router),
    ));
    // Le sedi arrivano: lo splash esce verso il collegamento d'avvio...
    locations.complete(const Cached(<Location>[]));
    await t.pump();
    await t.pump();
    // ...e nel frattempo cambia lo stato della sessione (lo splash si ricostruisce).
    container.read(_status.notifier).set(SessionStatus.signedIn);
    await t.pump();
    await t.pumpAndSettle();
    expect(find.text('promo'), findsOneWidget);
    expect(router.routeInformationProvider.value.uri.path, '/promo');
  });
}
