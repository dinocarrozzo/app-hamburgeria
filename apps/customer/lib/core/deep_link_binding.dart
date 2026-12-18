import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'deep_links.dart';

/// Collegamenti `hamburgeria://` ricevuti dal sistema operativo (D3). Il deep linking
/// automatico di Flutter è disattivato (manifest Android e Info.plist): ogni collegamento
/// passa da [routeForLink], che accetta solo l'elenco chiuso.
abstract class LinkSource {
  /// Il collegamento che ha avviato l'app (una volta sola), altrimenti null.
  Future<String?> initialLink();

  /// Collegamenti ricevuti con l'app già aperta.
  Stream<String> links();
}

/// Nessun collegamento (web, test).
class NoLinkSource implements LinkSource {
  const NoLinkSource();

  @override
  Future<String?> initialLink() async => null;

  @override
  Stream<String> links() => const Stream<String>.empty();
}

/// Collegamenti reali da `app_links` (Android e iOS).
class AppLinksSource implements LinkSource {
  AppLinksSource([AppLinks? appLinks]) : _appLinks = appLinks ?? AppLinks();

  final AppLinks _appLinks;

  @override
  Future<String?> initialLink() => _appLinks.getInitialLinkString();

  @override
  Stream<String> links() => _appLinks.stringLinkStream;
}

/// Sovrascritto in `main.dart` su Android e iOS.
final linkSourceProvider = Provider<LinkSource>((ref) => const NoLinkSource());

/// Percorso del collegamento d'avvio, tenuto finché lo splash non lo prende.
class StartupLink extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String route) => state = route;

  /// Restituisce il percorso in attesa e lo cancella.
  String? take() {
    final value = state;
    state = null;
    return value;
  }
}

final startupLinkProvider = NotifierProvider<StartupLink, String?>(StartupLink.new);

/// Collega i collegamenti del sistema al router. Durante lo splash il percorso resta in
/// [startupLinkProvider]; dopo, si naviga subito. Un collegamento non valido apre la home.
/// Il redirect del router vale anche qui (una schermata riservata chiede l'accesso).
class DeepLinkBinding extends ConsumerStatefulWidget {
  const DeepLinkBinding({super.key, required this.router, required this.child});

  final GoRouter router;
  final Widget child;

  @override
  ConsumerState<DeepLinkBinding> createState() => _DeepLinkBindingState();
}

class _DeepLinkBindingState extends ConsumerState<DeepLinkBinding> {
  StreamSubscription<String>? _sub;

  bool get _onSplash => widget.router.state.uri.path == '/splash';

  @override
  void initState() {
    super.initState();
    final source = ref.read(linkSourceProvider);
    Future.sync(source.initialLink).then((link) {
      if (!mounted || link == null) return;
      final route = routeForLink(link);
      if (route == null) return;
      if (_onSplash) {
        ref.read(startupLinkProvider.notifier).set(route);
      } else {
        widget.router.go(route);
      }
    }, onError: (Object e) => debugPrint('Collegamento iniziale non leggibile (${e.runtimeType})'));
    _sub = source.links().listen(
      (link) {
        if (!mounted) return;
        final route = routeForLink(link) ?? '/';
        if (_onSplash) {
          ref.read(startupLinkProvider.notifier).set(route);
        } else {
          widget.router.go(route);
        }
      },
      onError: (Object e) => debugPrint('Collegamento non leggibile (${e.runtimeType})'),
    );
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
