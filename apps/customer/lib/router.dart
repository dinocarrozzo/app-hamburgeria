import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'auth/account_gate.dart';
import 'auth/login_page.dart';
import 'auth/reset_password_page.dart';
import 'auth/session.dart';
import 'auth/signup_page.dart';
import 'auth/verify_code_page.dart';
import 'cart/cart_page.dart';
import 'checkout/checkout_page.dart';
import 'home/home_page.dart';
import 'home/splash_page.dart';
import 'legal/privacy_page.dart';
import 'loyalty/loyalty_page.dart';
import 'menu/menu_page.dart';
import 'menu/product_page.dart';
import 'news/news_pages.dart';
import 'orders/order_detail_page.dart';
import 'orders/orders_page.dart';
import 'profile/delete_account_page.dart';
import 'profile/profile_edit_page.dart';
import 'profile/profile_page.dart';
import 'push/notification_permission.dart';
import 'consent/consent_sheet.dart';
import 'shell/app_shell.dart';
import 'shell/coming_soon_page.dart';

/// Notifica il router quando cambia lo stato della sessione (rilancia il redirect).
class _SessionListenable extends ChangeNotifier {
  void changed() => notifyListeners();
}

/// Router dell'app (piano B4). Creato una volta per `ProviderScope`.
final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _SessionListenable();
  ref.listen<SessionStatus>(sessionStatusProvider, (_, _) => refresh.changed());
  final router = GoRouter(
    initialLocation: '/splash',
    refreshListenable: refresh,
    // Ogni navigazione legge lo stato attuale: niente valori vecchi catturati qui.
    redirect: (context, state) =>
        accountRedirect(uri: state.uri, status: ref.read(sessionStatusProvider)),
    errorBuilder: (context, state) => NotFoundPage(onHome: () => GoRouter.of(context).go('/')),
    routes: appRoutes,
  );
  ref.onDispose(() {
    router.dispose();
    refresh.dispose();
  });
  return router;
});

String? _next(GoRouterState s) => s.uri.queryParameters['next'];

final appRoutes = <RouteBase>[
  GoRoute(path: '/splash', builder: (_, s) => SplashPage(next: _next(s))),
  GoRoute(path: '/login', builder: (_, s) => LoginPage(next: _next(s))),
  GoRoute(path: '/signup', builder: (_, s) => SignupPage(next: _next(s))),
  GoRoute(
    path: '/verify',
    builder: (_, s) => VerifyCodePage(next: _next(s), justSent: s.uri.queryParameters['sent'] == '1'),
  ),
  GoRoute(path: '/reset', builder: (_, s) => ResetPasswordPage(next: _next(s))),
  GoRoute(path: '/privacy', builder: (_, _) => const PrivacyPage()),
  // Blocco E: spiegazione prima del permesso di notifica (dopo accesso o registrazione).
  GoRoute(path: '/privacy/marketing', builder: (_, _) => const MarketingPolicyPage()),
  GoRoute(path: '/notifications', builder: (_, _) => const NotificationPermissionPage()),
  // Blocco C: prodotto, novità, promozioni, fedeltà. Struttura pronta per D ed E.
  GoRoute(
    path: '/product/:id',
    builder: (_, s) =>
        ProductPage(productId: s.pathParameters['id']!, locationId: s.uri.queryParameters['location']),
  ),
  GoRoute(
    path: '/news',
    builder: (_, s) => NewsListPage(locationId: s.uri.queryParameters['location']),
    routes: [
      GoRoute(path: ':id', builder: (_, s) => NewsDetailPage(newsId: s.pathParameters['id']!)),
    ],
  ),
  GoRoute(path: '/promo/:id', builder: (_, s) => CampaignPage(campaignId: s.pathParameters['id']!)),
  // Blocco D: carrello (anche ospiti) e cassa (solo registrati, redirect di accountRedirect).
  GoRoute(path: '/cart', builder: (_, _) => const CartPage()),
  GoRoute(path: '/checkout', builder: (_, _) => const CheckoutPage()),
  GoRoute(path: '/loyalty', builder: (_, _) => const LoyaltyPage()),
  StatefulShellRoute.indexedStack(
    builder: (_, _, shell) => AppShell(navigationShell: shell),
    branches: [
      StatefulShellBranch(routes: [GoRoute(path: '/', builder: (_, _) => const HomePage())]),
      StatefulShellBranch(routes: [
        GoRoute(
          path: '/menu',
          builder: (_, s) => MenuPage(locationId: s.uri.queryParameters['location']),
        ),
      ]),
      StatefulShellBranch(routes: [
        GoRoute(
          path: '/orders',
          builder: (_, _) => const OrdersPage(),
          routes: [
            GoRoute(
              path: ':id',
              builder: (_, s) => OrderDetailPage(
                key: ValueKey(s.pathParameters['id']),
                orderId: s.pathParameters['id']!,
                justPlaced: s.uri.queryParameters['placed'] == '1',
              ),
            ),
          ],
        ),
      ]),
      StatefulShellBranch(routes: [
        GoRoute(
          path: '/profile',
          builder: (_, _) => const ProfilePage(),
          routes: [
            GoRoute(path: 'edit', builder: (_, _) => const ProfileEditPage()),
            GoRoute(path: 'delete', builder: (_, _) => const DeleteAccountPage()),
          ],
        ),
      ]),
    ],
  ),
];
