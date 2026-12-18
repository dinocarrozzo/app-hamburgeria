import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/account_gate.dart';
import '../auth/session.dart';
import '../brand.dart';
import '../core/deep_link_binding.dart';
import '../menu/menu_providers.dart';
import '../theme.dart';

/// Splash con il logo provvisorio mentre si legge la sessione. Poi va a, in ordine:
/// il collegamento che ha aperto l'app, [next] (schermata riservata richiesta durante
/// la lettura), la home. Attende anche le sedi (al massimo [splashLocationsWait]): dopo,
/// la home parte con quello che c'è (le sezioni hanno i propri stati di caricamento).
class SplashPage extends ConsumerStatefulWidget {
  const SplashPage({super.key, this.next});

  final String? next;

  @override
  ConsumerState<SplashPage> createState() => _SplashPageState();
}

const splashLocationsWait = Duration(seconds: 3);

class _SplashPageState extends ConsumerState<SplashPage> {
  bool _left = false;
  bool _waitedEnough = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(splashLocationsWait, () {
      if (mounted) setState(() => _waitedEnough = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _leaveIfReady(SessionStatus status, bool locationsSettled) {
    if (_left || status == SessionStatus.loading) return;
    if (!locationsSettled && !_waitedEnough) return;
    _left = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final startup = ref.read(startupLinkProvider.notifier).take();
      context.go(startup ?? safeNext(widget.next) ?? '/');
    });
  }

  @override
  Widget build(BuildContext context) {
    final locations = ref.watch(locationsProvider);
    _leaveIfReady(ref.watch(sessionStatusProvider), !locations.isLoading);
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
