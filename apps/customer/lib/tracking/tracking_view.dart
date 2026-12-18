import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../core/link_opener.dart';
import '../core/rome_time.dart';
import '../orders/order_refresh.dart';
import 'map_config.dart';
import 'tracking_models.dart';
import 'tracking_repository.dart';

/// Pagina dei diritti d'autore di OpenStreetMap (attribuzione sempre visibile).
final osmCopyrightUri = Uri.https('www.openstreetmap.org', '/copyright');

/// Errori di tessera dopo i quali la mappa si considera guasta (come il pannello, §19 M6).
const tileErrorThreshold = 3;

/// Tracciamento del rider nel dettaglio dell'ordine (piano E1). Il dettaglio la mostra SOLO
/// mentre lo stato che legge lui è `in_consegna`: quando cambia, la vista sparisce e il polling
/// si ferma (non si guarda la scomparsa della posizione, decisions §16.1 M1).
/// Polling ogni 5 s, un caricamento alla volta, solo con la schermata visibile (app in primo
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
  int _tileErrors = 0;
  bool _tilesBroken = false;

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

  void _onTileError() {
    if (_tilesBroken || ++_tileErrors < tileErrorThreshold) return;
    _tilesBroken = true;
    // il callback arriva durante la costruzione dei livelli: aggiorna dopo il frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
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
      final config = ref.watch(mapTileConfigProvider);
      final points = [?t.dest, ?t.rider];
      final showMap = config.urlTemplate != null && !_tilesBroken && points.isNotEmpty;
      children.addAll([
        Semantics(
          liveRegion: true,
          child: Text(notice.title, key: const Key('tracking-title'), style: theme.textTheme.titleMedium),
        ),
        if (notice.detail != null) Text(notice.detail!, key: const Key('tracking-detail')),
        if (_error) const Text('Non riusciamo ad aggiornare la posizione: riprovo tra poco'),
        if (showMap) ...[
          const SizedBox(height: 12),
          SizedBox(
            height: 260,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: _RiderMap(
                tracking: t,
                urlTemplate: config.urlTemplate!,
                tileProvider: ref.watch(mapTileProviderProvider),
                onTileError: _onTileError,
              ),
            ),
          ),
          _Attribution(provider: config.providerAttribution),
        ],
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

/// «© OpenStreetMap contributors» (più il fornitore), sempre visibile sotto la mappa e
/// cliccabile, con il ruolo di collegamento per i lettori di schermo.
class _Attribution extends ConsumerWidget {
  const _Attribution({this.provider});

  final String? provider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void open() => unawaited(ref.read(linkOpenerProvider).open(osmCopyrightUri));
    final text = ['© OpenStreetMap contributors', ?provider].join(' · ');
    // Un solo nodo per i lettori di schermo: collegamento con il testo come etichetta.
    return Semantics(
      key: const Key('map-attribution-link'),
      link: true,
      linkUrl: osmCopyrightUri,
      label: text,
      onTap: open,
      excludeSemantics: true,
      child: TextButton(
        onPressed: open,
        child: Text(text, textAlign: TextAlign.center),
      ),
    );
  }
}

class _RiderMap extends StatefulWidget {
  const _RiderMap({
    required this.tracking,
    required this.urlTemplate,
    required this.tileProvider,
    required this.onTileError,
  });

  final Tracking tracking;
  final String urlTemplate;
  final TileProvider? tileProvider;
  final VoidCallback onTileError;

  @override
  State<_RiderMap> createState() => _RiderMapState();
}

class _RiderMapState extends State<_RiderMap> {
  final _controller = MapController();
  bool _ready = false;

  /// L'utente ha spostato la mappa: non la si riposiziona più da sola.
  bool _userMoved = false;

  List<LatLng> get _points => [
        if (widget.tracking.dest != null) LatLng(widget.tracking.dest!.lat, widget.tracking.dest!.lng),
        if (widget.tracking.rider != null) LatLng(widget.tracking.rider!.lat, widget.tracking.rider!.lng),
      ];

  static CameraFit _fit(List<LatLng> points) =>
      CameraFit.coordinates(coordinates: points, padding: const EdgeInsets.all(40), maxZoom: 16);

  @override
  void didUpdateWidget(_RiderMap old) {
    super.didUpdateWidget(old);
    if (_ready && !_userMoved && _points.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _ready) _controller.fitCamera(_fit(_points));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final points = _points;
    final t = widget.tracking;
    return Semantics(
      label: t.rider != null ? 'Mappa con la posizione del rider e il tuo indirizzo' : 'Mappa con il tuo indirizzo',
      child: FlutterMap(
        mapController: _controller,
        options: MapOptions(
          initialCenter: points.first,
          initialZoom: 15,
          initialCameraFit: points.length > 1 ? _fit(points) : null,
          onMapReady: () => _ready = true,
          onPositionChanged: (_, hasGesture) {
            if (hasGesture) _userMoved = true;
          },
        ),
        children: [
          TileLayer(
            urlTemplate: widget.urlTemplate,
            userAgentPackageName: 'it.hamburgeria.app',
            tileProvider: widget.tileProvider,
            errorTileCallback: (_, _, _) => widget.onTileError(),
          ),
          MarkerLayer(markers: [
            if (t.dest != null)
              Marker(
                point: LatLng(t.dest!.lat, t.dest!.lng),
                width: 40,
                height: 40,
                child: Icon(Icons.home, key: const Key('tracking-dest'), color: scheme.error, size: 34,
                    semanticLabel: 'Il tuo indirizzo'),
              ),
            if (t.rider != null)
              Marker(
                point: LatLng(t.rider!.lat, t.rider!.lng),
                width: 40,
                height: 40,
                child: CircleAvatar(
                  key: const Key('tracking-rider'),
                  backgroundColor: scheme.primary,
                  foregroundColor: scheme.onPrimary,
                  child: const Icon(Icons.delivery_dining, size: 22, semanticLabel: 'Il rider'),
                ),
              ),
          ]),
        ],
      ),
    );
  }
}
