import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/role_provider.dart';
import '../core/external_actions.dart';
import '../core/live_feed.dart';
import '../orders/order_format.dart' show clockProvider, formatEuro, formatWhen;
import '../riders/rider_models.dart';
import '../riders/riders_repository.dart';
import 'map_config.dart';

/// Centro predefinito quando non c'è nessun punto da mostrare (Lequile).
const _defaultCenter = LatLng(40.304, 18.128);

/// Oltre questo intervallo la posizione del rider è segnalata come vecchia.
const _staleAfter = Duration(minutes: 2);

/// Sezione "Mappa" (registrata in `main.dart`): consegne in corso per staff della sede e admin.
/// Marker della destinazione (`dest_lat/dest_lng`) e del rider (`rider_locations`), aggiornati
/// dalla Realtime con polling di riserva ogni 15 s. Senza fornitore di tessere configurato:
/// solo l'elenco, con i collegamenti a Google Maps.
class DeliveriesMapPage extends ConsumerWidget {
  const DeliveriesMapPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider).value;
    if (profile == null) return const Center(child: CircularProgressIndicator());
    if (!profile.usesPanel) return const Center(child: Text('Non autorizzato'));
    return DeliveriesMapView(key: ValueKey(profile.id));
  }
}

class DeliveriesMapView extends ConsumerStatefulWidget {
  const DeliveriesMapView({super.key});

  @override
  ConsumerState<DeliveriesMapView> createState() => _DeliveriesMapViewState();
}

class _DeliveriesMapViewState extends ConsumerState<DeliveriesMapView> {
  late final LiveFeed<RidersOverview> _feed;
  StreamSubscription<RidersOverview>? _sub;
  RidersOverview? _data;
  bool _loadError = false;
  final _mapController = MapController();
  bool _mapReady = false;

  /// L'utente ha spostato o ingrandito la mappa: non la si riposiziona più da sola (finché
  /// non preme "Mostra tutte").
  bool _userMoved = false;

  /// Tessere non caricate (chiave errata o scaduta, fornitore irraggiungibile): oltre una
  /// soglia si avvisa (§19, M6).
  int _tileErrors = 0;
  bool _tilesBroken = false;
  static const _tileErrorThreshold = 3;

  void _onTileError() {
    if (_tilesBroken || ++_tileErrors < _tileErrorThreshold) return;
    _tilesBroken = true;
    // il callback arriva durante la costruzione dei livelli: aggiorna dopo il frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  static List<LatLng> _points(RidersOverview data) => [
        for (final d in data.deliveries) ...[
          if (d.hasDestination) LatLng(d.destLat!, d.destLng!),
          if (d.position != null) LatLng(d.position!.lat, d.position!.lng),
        ],
      ];

  static CameraFit _fit(List<LatLng> points) =>
      CameraFit.coordinates(coordinates: points, padding: const EdgeInsets.all(48), maxZoom: 16);

  /// Inquadra tutte le consegne e i rider (dopo un aggiornamento, se l'utente non ha mosso
  /// la mappa; oppure su richiesta).
  void _refit() {
    final data = _data;
    if (!_mapReady || data == null) return;
    final points = _points(data);
    if (points.isEmpty) return;
    _mapController.fitCamera(_fit(points));
  }

  @override
  void initState() {
    super.initState();
    final repo = ref.read(ridersRepositoryProvider);
    // eventi di rider_locations: si rileggono solo le posizioni (§19, I2)
    _feed = LiveFeed(
      fetch: repo.overview,
      patch: (current) async => current.withPositions(await repo.positions()),
      changes: repo.changes,
      pollInterval: const Duration(seconds: 15),
    );
    _sub = _feed.stream.listen(
      (d) {
        if (mounted) {
          setState(() {
            _data = d;
            _loadError = false;
          });
          if (!_userMoved) WidgetsBinding.instance.addPostFrameCallback((_) => _refit());
        }
      },
      onError: (Object _) {
        if (mounted && _data == null) setState(() => _loadError = true);
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _feed.visible = Visibility.of(context);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _mapController.dispose();
    super.dispose();
  }

  Future<void> _open(Uri? uri) async {
    if (uri == null) return;
    final ok = await ref.read(linkOpenerProvider).open(uri);
    if (!ok && mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Impossibile aprire il collegamento')));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loadError) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Impossibile caricare le consegne'),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () {
                setState(() => _loadError = false);
                _feed.refresh();
              },
              child: const Text('Riprova'),
            ),
          ],
        ),
      );
    }
    final data = _data;
    if (data == null) return const Center(child: CircularProgressIndicator());
    final config = ref.watch(mapTileConfigProvider);
    final list = _list(data);
    if (config.urlTemplate == null) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [_notConfigured(config.problem), const SizedBox(height: 16), list],
      );
    }
    return LayoutBuilder(builder: (context, c) {
      final map = _map(data, config);
      if (c.maxWidth >= 900) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: map),
            SizedBox(width: 380, child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: list)),
          ],
        );
      }
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [SizedBox(height: 420, child: map), const SizedBox(height: 16), list],
      );
    });
  }

  Widget _notConfigured(MapConfigProblem? problem) {
    final scheme = Theme.of(context).colorScheme;
    final why = problem == MapConfigProblem.publicOsm
        ? 'Il fornitore delle mappe indicato non può essere usato da un\'app commerciale.'
        : 'Manca il fornitore delle mappe (va scelto e impostato da chi installa l\'app).';
    return Card(
      key: const ValueKey('map-not-configured'),
      color: scheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            const Icon(Icons.map_outlined),
            const SizedBox(width: 12),
            Expanded(
              child: Text('La mappa non è configurata. $why '
                  'Intanto puoi aprire ogni consegna su Google Maps dall\'elenco qui sotto.'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _map(RidersOverview data, MapTileConfig config) {
    final points = _points(data);
    final scheme = Theme.of(context).colorScheme;
    final tileProvider = ref.watch(mapTileProviderProvider);
    return FlutterMap(
      key: const ValueKey('deliveries-map'),
      mapController: _mapController,
      options: MapOptions(
        initialCenter: _defaultCenter,
        initialZoom: 12,
        initialCameraFit: points.isEmpty ? null : _fit(points),
        onMapReady: () => _mapReady = true,
        onPositionChanged: (_, hasGesture) {
          if (hasGesture) _userMoved = true;
        },
      ),
      children: [
        TileLayer(
          urlTemplate: config.urlTemplate,
          userAgentPackageName: 'it.hamburgeria.staff',
          tileProvider: tileProvider,
          errorTileCallback: (_, _, _) => _onTileError(),
        ),
        MarkerLayer(markers: [
          for (final d in data.deliveries) ...[
            if (d.hasDestination)
              Marker(
                point: LatLng(d.destLat!, d.destLng!),
                width: 40,
                height: 40,
                child: Tooltip(
                  message: d.customerName ?? 'Destinazione',
                  child: Icon(Icons.location_on, key: ValueKey('dest-${d.orderId}'), color: scheme.error, size: 36),
                ),
              ),
            if (d.position != null)
              Marker(
                point: LatLng(d.position!.lat, d.position!.lng),
                width: 40,
                height: 40,
                child: Tooltip(
                  message: riderLabel(d.riderId, data.riderNames),
                  child: CircleAvatar(
                    key: ValueKey('rider-${d.orderId}'),
                    backgroundColor: scheme.primary,
                    foregroundColor: scheme.onPrimary,
                    child: const Icon(Icons.delivery_dining, size: 22),
                  ),
                ),
              ),
          ],
        ]),
        Align(
          alignment: Alignment.topRight,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: FilledButton.tonalIcon(
              key: const ValueKey('map-fit'),
              onPressed: () {
                _userMoved = false;
                _refit();
              },
              icon: const Icon(Icons.zoom_out_map),
              label: const Text('Mostra tutte'),
            ),
          ),
        ),
        if (_tilesBroken)
          Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Card(
                key: const ValueKey('tiles-error'),
                color: scheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: Text(
                      'La mappa non si carica: controlla il fornitore delle mappe (chi installa l\'app). '
                      'Intanto usa l\'elenco con i link a Google Maps.',
                      style: TextStyle(color: scheme.onErrorContainer),
                    ),
                  ),
                ),
              ),
            ),
          ),
        Align(
          alignment: Alignment.bottomRight,
          // link per le tecnologie assistive (§19, M9)
          child: Semantics(
            key: const ValueKey('map-attribution-link'),
            link: true,
            linkUrl: Uri.https('www.openstreetmap.org', '/copyright'),
            onTap: () => _open(Uri.https('www.openstreetmap.org', '/copyright')),
            child: GestureDetector(
            onTap: () => _open(Uri.https('www.openstreetmap.org', '/copyright')),
            child: ColoredBox(
              color: scheme.surface.withValues(alpha: 0.85),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                child: Text(
                  [
                    '© OpenStreetMap contributors',
                    ?config.providerAttribution,
                  ].join(' · '),
                  key: const ValueKey('map-attribution'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
          ),
          ),
        ),
      ],
    );
  }

  Widget _list(RidersOverview data) {
    final text = Theme.of(context).textTheme;
    final now = ref.watch(clockProvider)();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Consegne in corso', style: text.titleLarge),
        if (data.deliveries.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Nessuna consegna in corso')),
        for (final d in data.deliveries) _deliveryCard(d, data.riderNames, now),
      ],
    );
  }

  Widget _deliveryCard(ActiveDelivery d, Map<String, String> names, DateTime now) {
    final p = d.position;
    final String positionText;
    if (p == null) {
      positionText = 'Posizione del rider non disponibile';
    } else {
      final age = now.difference(p.recordedAt);
      positionText = age > _staleAfter
          ? 'Posizione del rider non aggiornata da ${age.inMinutes} min'
          : 'Posizione del rider aggiornata alle ${formatWhen(p.recordedAt, now)}';
    }
    final destination = googleMapsUrl(lat: d.destLat, lng: d.destLng, address: d.address);
    return Card(
      key: ValueKey('map-delivery-${d.orderId}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(d.customerName?.trim().isNotEmpty == true ? d.customerName!.trim() : 'Cliente',
                style: Theme.of(context).textTheme.titleMedium),
            if (d.address != null) Text(d.address!),
            Text('${d.riderId == null ? 'Senza rider' : riderLabel(d.riderId, names)} · ${formatEuro(d.totalCents)}'),
            Text(positionText),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  key: ValueKey('gmaps-dest-${d.orderId}'),
                  onPressed: destination == null ? null : () => _open(destination),
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Apri in Google Maps'),
                ),
                if (p != null)
                  TextButton.icon(
                    key: ValueKey('gmaps-rider-${d.orderId}'),
                    onPressed: () => _open(googleMapsUrl(lat: p.lat, lng: p.lng)),
                    icon: const Icon(Icons.delivery_dining),
                    label: const Text('Posizione rider'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
