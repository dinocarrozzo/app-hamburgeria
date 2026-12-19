import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/rome_time.dart';
import '../orders/order_refresh.dart';
import 'tracking_models.dart';
import 'tracking_repository.dart';

/// Tracciamento del rider nel dettaglio dell'ordine (piano E1), **solo come riquadro di testo**:
/// nessuna mappa, nessuna coordinata né distanza (decisions §30). Il dettaglio la mostra SOLO
/// mentre lo stato che legge lui è `in_consegna`: quando cambia, la vista sparisce e il polling
/// si ferma (non si guarda la scomparsa della posizione, decisions §16.1 M1).
/// Polling ogni 15 s, un caricamento alla volta, solo con la schermata visibile (app in primo
/// piano, sezione attiva, rotta in cima).
class TrackingView extends ConsumerStatefulWidget {
  const TrackingView({super.key, required this.orderId});

  final String orderId;

  @override
  ConsumerState<TrackingView> createState() => _TrackingViewState();
}

class _TrackingViewState extends ConsumerState<TrackingView> with WidgetsBindingObserver {
  late final SerialRefresher _refresher = SerialRefresher(_load);
  Tracking? _tracking;
  bool _error = false;
  Timer? _poll;
  bool _appVisible = true;
  bool _routeVisible = true;

  bool get _visible => _appVisible && _routeVisible;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _appVisible = state == null || state == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled && (ModalRoute.of(context)?.isCurrent ?? true);
    if (visible != _routeVisible || _poll == null && _visible) {
      _routeVisible = visible;
      _sync(refreshNow: visible);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = state == AppLifecycleState.resumed;
    if (visible == _appVisible) return;
    _appVisible = visible;
    _sync(refreshNow: visible);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refresher.dispose();
    _poll?.cancel();
    super.dispose();
  }

  void _sync({bool refreshNow = false}) {
    if (!_visible) {
      _poll?.cancel();
      _poll = null;
      return;
    }
    _poll ??= Timer.periodic(ref.read(trackingPollIntervalProvider), (_) => _refresher.trigger());
    if (refreshNow) unawaited(_refresher.trigger());
  }

  Future<void> _load() async {
    try {
      final t = await ref.read(trackingRepositoryProvider).track(widget.orderId);
      if (!mounted) return;
      setState(() {
        _tracking = t;
        _error = false;
      });
    } catch (e) {
      debugPrint('Tracciamento: lettura non riuscita (${e.runtimeType})');
      if (mounted) setState(() => _error = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _tracking;
    final theme = Theme.of(context);
    final children = <Widget>[];
    if (t == null) {
      children.add(_error
          ? const Text('Non riusciamo a leggere la posizione del rider')
          : const LinearProgressIndicator(semanticsLabel: 'Caricamento della posizione del rider'));
    } else {
      final notice = trackingNotice(t, ref.read(clockProvider)());
      children.addAll([
        Semantics(
          liveRegion: true,
          child: Text(notice.title, key: const Key('tracking-title'), style: theme.textTheme.titleMedium),
        ),
        if (notice.detail != null) Text(notice.detail!, key: const Key('tracking-detail')),
        if (_error) const Text('Non riusciamo ad aggiornare la posizione: riprovo tra poco'),
      ]);
    }
    return Card(
      key: const Key('tracking-view'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      ),
    );
  }
}
