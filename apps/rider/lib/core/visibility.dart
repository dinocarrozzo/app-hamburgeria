import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// L'app è in primo piano? (aggiornato dal ciclo di vita; i test lo cambiano a mano)
class AppForeground extends Notifier<bool> {
  @override
  bool build() => true;

  void set(bool value) => state = value;
}

final appForegroundProvider = NotifierProvider<AppForeground, bool>(AppForeground.new);

/// Aggiorna [appForegroundProvider] dal ciclo di vita dell'app.
class ForegroundObserver extends ConsumerStatefulWidget {
  const ForegroundObserver({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ForegroundObserver> createState() => _ForegroundObserverState();
}

class _ForegroundObserverState extends ConsumerState<ForegroundObserver> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    ref.read(appForegroundProvider.notifier).set(state == AppLifecycleState.resumed);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Quali schermate delle consegne sono visibili adesso (elenco, dettaglio). I ricarichi di
/// riserva girano solo se almeno una lo è, e l'app è in primo piano.
class VisibleScreens extends Notifier<Set<Object>> {
  @override
  Set<Object> build() => const {};

  void set(Object holder, bool visible) {
    if (state.contains(holder) == visible) return;
    state = visible ? {...state, holder} : ({...state}..remove(holder));
  }
}

final visibleScreensProvider = NotifierProvider<VisibleScreens, Set<Object>>(VisibleScreens.new);

/// Avvisa [onChanged] quando lo schermo che contiene [child] diventa visibile o nascosto:
/// scheda nascosta nella barra in basso o pagina coperta da un'altra pagina intera (`TickerMode`
/// spento), app in secondo piano.
class VisibilityScope extends StatefulWidget {
  const VisibilityScope({super.key, required this.onChanged, required this.child});

  final void Function(bool visible) onChanged;
  final Widget child;

  @override
  State<VisibilityScope> createState() => _VisibilityScopeState();
}

class _VisibilityScopeState extends State<VisibilityScope> with WidgetsBindingObserver {
  bool _app = true;
  bool _route = true;
  bool? _last;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _app = state == null || state == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Una pagina coperta da un'altra pagina intera, o una scheda nascosta, ha i ticker spenti; una
    // finestra o un pannello sopra (che lasciano vedere l'elenco) no.
    _route = TickerMode.valuesOf(context).enabled;
    _report();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _app = state == AppLifecycleState.resumed;
    // Subito, senza aspettare un frame: con l'app in secondo piano i frame sono sospesi.
    _report(immediately: true);
  }

  void _report({bool immediately = false}) {
    final visible = _app && _route;
    if (visible == _last) return;
    _last = visible;
    if (immediately) {
      widget.onChanged(visible);
      return;
    }
    // Dalla fase di costruzione (didChangeDependencies) si avvisa dopo il frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _last == visible) widget.onChanged(visible);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final wasVisible = _last == true;
    if (wasVisible) {
      // Il padre non è più costruito: lo si dice subito (fuori dal frame, in sicurezza).
      Future.microtask(() => widget.onChanged(false));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Registra la schermata fra quelle visibili ([visibleScreensProvider]) finché lo è davvero.
class ScreenVisibility extends StatefulWidget {
  const ScreenVisibility({super.key, required this.container, required this.child});

  /// Contenitore dei provider (catturato mentre il widget è vivo: serve anche allo smontaggio).
  final ProviderContainer container;
  final Widget child;

  @override
  State<ScreenVisibility> createState() => _ScreenVisibilityState();
}

class _ScreenVisibilityState extends State<ScreenVisibility> {
  final Object _holder = Object();
  late final ProviderContainer _container = widget.container;

  @override
  Widget build(BuildContext context) => VisibilityScope(
    onChanged: (visible) {
      try {
        _container.read(visibleScreensProvider.notifier).set(_holder, visible);
      } catch (_) {
        // contenitore già smontato (chiusura dell'app)
      }
    },
    child: widget.child,
  );
}
