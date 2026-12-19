// Adattato da apps/customer/lib/home/splash_page.dart (piano Fase 3, D1).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'auth/account_gate.dart';
import 'auth/rider_access.dart';
import 'auth/session.dart';
import 'brand.dart';
import 'push/push_open.dart';
import 'theme.dart';

/// Splash con il logo provvisorio mentre si leggono sessione e ruolo. Poi va a, in ordine: la
/// destinazione di una notifica toccata, [next] (schermata richiesta durante la lettura), la
/// pagina iniziale. Il redirect del router decide poi se mostrarla davvero (accesso, account non rider).
class SplashPage extends ConsumerStatefulWidget {
  const SplashPage({super.key, this.next});

  final String? next;

  @override
  ConsumerState<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends ConsumerState<SplashPage> {
  bool _left = false;

  void _leaveIfReady(SessionStatus session, RiderAccessStatus access) {
    if (_left || session == SessionStatus.loading) return;
    if (session == SessionStatus.signedIn && access == RiderAccessStatus.loading) return;
    _left = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final startup = ref.read(startupRouteProvider.notifier).take();
      context.go(startup ?? safeNext(widget.next) ?? '/');
    });
  }

  @override
  Widget build(BuildContext context) {
    _leaveIfReady(ref.watch(sessionStatusProvider), ref.watch(riderAccessProvider).status);
    return const Scaffold(
      backgroundColor: BrandColors.charcoal,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BrandWordmark(size: 32, onDark: true),
            SizedBox(height: 24),
            SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 3,
                color: BrandColors.mustard,
                semanticsLabel: 'Caricamento',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
