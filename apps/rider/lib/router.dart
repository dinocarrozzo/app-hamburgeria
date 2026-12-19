// Adattato da apps/customer/lib/router.dart (piano Fase 3, B4).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'auth/account_gate.dart';
import 'auth/login_page.dart';
import 'auth/not_a_rider_page.dart';
import 'auth/reset_password_page.dart';
import 'auth/rider_access.dart';
import 'auth/session.dart';
import 'profile/battery_guide_page.dart';
import 'profile/privacy_page.dart';
import 'profile/profile_page.dart';
import 'report/report_page.dart';
import 'push/notification_permission.dart';
import 'shell/app_shell.dart';
import 'deliveries/deliveries_page.dart';
import 'deliveries/delivery_detail.dart';
import 'shift/shift_page.dart';
import 'splash_page.dart';

/// Notifica il router quando cambia lo stato della sessione o del ruolo (rilancia il redirect).
class _AccessListenable extends ChangeNotifier {
  void changed() => notifyListeners();
}

/// Router dell'app. Creato una volta per `ProviderScope`.
final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _AccessListenable();
  ref.listen<SessionStatus>(sessionStatusProvider, (_, _) => refresh.changed());
  ref.listen<RiderAccess>(riderAccessProvider, (_, _) => refresh.changed());
  final router = GoRouter(
    initialLocation: '/splash',
    refreshListenable: refresh,
    // Ogni navigazione legge lo stato attuale: niente valori vecchi catturati qui.
    redirect: (context, state) => riderRedirect(
      uri: state.uri,
      session: ref.read(sessionStatusProvider),
      access: ref.read(riderAccessProvider).status,
    ),
    errorBuilder: (context, state) => _NotFoundPage(onHome: () => GoRouter.of(context).go('/')),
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
  // Primo accesso e password dimenticata: stesso percorso con codice di 6 cifre.
  GoRoute(path: '/reset', builder: (_, s) => ResetPasswordPage(next: _next(s))),
  GoRoute(path: notRiderPath, builder: (_, _) => const NotARiderPage()),
  GoRoute(path: accessErrorPath, builder: (_, _) => const AccessErrorPage()),
  GoRoute(path: '/notifications', builder: (_, _) => const NotificationPermissionPage()),
  // La radice porta alla pagina iniziale (il redirect globale ha già controllato accesso e ruolo).
  GoRoute(path: '/', redirect: (_, _) => homePath),
  StatefulShellRoute.indexedStack(
    builder: (_, _, shell) => AppShell(navigationShell: shell),
    branches: [
      StatefulShellBranch(routes: [
        GoRoute(
          path: '/deliveries',
          // `notice` = avviso da un tocco su una notifica di annullo o riassegnazione.
          builder: (_, s) => DeliveriesPage(notice: s.uri.queryParameters['notice']),
          routes: [
            GoRoute(
              path: ':id',
              builder: (context, s) => DeliveryDetailScreen(
                orderId: s.pathParameters['id'] ?? '',
                onBack: () => GoRouter.of(context).go('/deliveries'),
              ),
            ),
          ],
        ),
      ]),
      StatefulShellBranch(routes: [
        GoRoute(
          path: '/shift',
          builder: (_, _) => const ShiftPage(),
          routes: [
            GoRoute(
              path: 'report/:id',
              builder: (context, s) => ShiftReportPage(
                shiftId: s.pathParameters['id'] ?? '',
                onBack: () => GoRouter.of(context).go('/shift'),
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
            GoRoute(
              path: 'privacy',
              builder: (context, _) => RiderPrivacyPage(onBack: () => GoRouter.of(context).go('/profile')),
            ),
            GoRoute(
              path: 'battery',
              builder: (context, _) => BatteryGuidePage(onBack: () => GoRouter.of(context).go('/profile')),
            ),
          ],
        ),
      ]),
    ],
  ),
];

class _NotFoundPage extends StatelessWidget {
  const _NotFoundPage({required this.onHome});

  final VoidCallback onHome;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Pagina non trovata')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Questa pagina non esiste.', textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton(onPressed: onHome, child: const Text('Torna all\'inizio')),
              ],
            ),
          ),
        ),
      );
}
