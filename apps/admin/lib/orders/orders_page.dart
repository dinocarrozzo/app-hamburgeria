import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/role_provider.dart';
import '../device/device_controls.dart';
import '../push/notification_router.dart';
import 'accept_order_dialog.dart';
import 'new_order_alert.dart';
import 'order_card.dart';
import 'order_format.dart';
import 'order_models.dart';
import 'orders_header.dart';
import 'orders_repository.dart';

/// Attesa massima per un ordine richiesto da una notifica e non ancora in elenco.
const openOrderTimeout = Duration(seconds: 10);
const _locationsRefresh = Duration(seconds: 60);
const _highlightDuration = Duration(seconds: 8);
const _wideBreakpoint = 1000.0;

/// Sezione "Ordini" (registrata in `main.dart`).
class OrdersPage extends ConsumerWidget {
  const OrdersPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider).value;
    // Schermo del tablet sempre acceso finché la sezione Ordini è montata (dopo l'accesso).
    return KeepScreenOn(
      child: profile == null
          ? const Center(child: CircularProgressIndicator())
          : OrdersView(key: ValueKey(profile.id), profile: profile),
    );
  }
}

class OrdersView extends ConsumerStatefulWidget {
  const OrdersView({super.key, required this.profile});

  final Profile profile;

  @override
  ConsumerState<OrdersView> createState() => _OrdersViewState();
}

class _OrdersViewState extends ConsumerState<OrdersView> {
  late final OrdersRepository _repo;
  StreamSubscription<OrdersSnapshot>? _ordersSub;
  StreamSubscription<String>? _routerSub;
  List<Order>? _orders;
  bool _streamError = false;

  List<LocationInfo> _locations = const [];
  bool _loadingLocations = false;
  bool _reloadLocations = false;
  final Map<String, bool> _pendingEnabled = {};
  Timer? _locationsTimer;

  String? _locationFilter;
  Set<OrderGroup> _groups = {OrderGroup.nuovi, OrderGroup.inCorso};

  /// Chiamata in corso.
  final Set<String> _inFlight = {};

  /// Chiamata riuscita: i pulsanti restano disabilitati finché non arriva
  /// un'emissione di un caricamento avviato DOPO la chiamata (generazione ≥ valore):
  /// un caricamento partito prima mostrerebbe ancora lo stato vecchio.
  final Map<String, int> _awaitingRefresh = {};
  bool _dialogOpen = false;

  String? _highlighted;
  Timer? _highlightTimer;
  String? _pendingOpen;
  Timer? _pendingTimer;
  final Map<String, GlobalKey> _cardKeys = {};

  bool get _isAdmin => widget.profile.role == AppRole.admin;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(ordersRepositoryProvider);
    _ordersSub = _repo.watchOrders().listen(_onOrders, onError: _onOrdersError);
    _routerSub = ref.read(notificationRouterProvider).openOrderRequests.listen(_openOrder);
    _loadLocations();
    _locationsTimer = Timer.periodic(_locationsRefresh, (_) => _loadLocations());
  }

  @override
  void dispose() {
    _ordersSub?.cancel();
    _routerSub?.cancel();
    _locationsTimer?.cancel();
    _highlightTimer?.cancel();
    _pendingTimer?.cancel();
    super.dispose();
  }

  // ---- dati ----

  void _onOrders(OrdersSnapshot snapshot) {
    if (!mounted) return;
    final orders = snapshot.orders;
    setState(() {
      _orders = orders;
      _streamError = false;
      _awaitingRefresh.removeWhere((_, generation) => snapshot.generation >= generation);
      final ids = {for (final o in orders) o.id};
      _cardKeys.removeWhere((id, _) => !ids.contains(id));
    });
    _loadLocations();
    final pending = _pendingOpen;
    if (pending != null && orders.any((o) => o.id == pending)) {
      _clearPending();
      _focus(pending);
    }
  }

  void _onOrdersError(Object error) {
    if (!mounted) return;
    setState(() => _streamError = true);
  }

  Future<void> _loadLocations() async {
    if (_loadingLocations) {
      _reloadLocations = true;
      return;
    }
    _loadingLocations = true;
    try {
      final locations = await _repo.loadLocations();
      if (mounted) setState(() => _locations = locations);
    } catch (_) {
      // Si tiene l'ultimo stato noto; il prossimo aggiornamento riprova.
    } finally {
      _loadingLocations = false;
      if (_reloadLocations && mounted) {
        _reloadLocations = false;
        unawaited(_loadLocations());
      }
    }
  }

  Future<void> _setEnabled(LocationInfo location, bool enabled) async {
    if (_pendingEnabled.containsKey(location.id)) return;
    setState(() => _pendingEnabled[location.id] = enabled);
    try {
      await _repo.setOrdersEnabled(location.id, enabled);
      if (!mounted) return;
      setState(() {
        _pendingEnabled.remove(location.id);
        _locations = [
          for (final l in _locations) l.id == location.id ? l.copyWith(ordersEnabled: enabled) : l,
        ];
      });
      unawaited(_loadLocations());
    } catch (e) {
      if (!mounted) return;
      setState(() => _pendingEnabled.remove(location.id)); // rollback
      _snack(describeOrderError(e));
    }
  }

  // ---- apertura da notifica ----

  void _openOrder(String id) {
    if (!mounted) return;
    _clearPending();
    final orders = _orders;
    if (orders != null && orders.any((o) => o.id == id)) {
      _focus(id);
      return;
    }
    _pendingOpen = id;
    _pendingTimer = Timer(openOrderTimeout, () {
      _pendingOpen = null;
      _pendingTimer = null;
      if (mounted) _snack('Ordine non trovato');
    });
    _repo.refresh();
  }

  void _clearPending() {
    _pendingTimer?.cancel();
    _pendingTimer = null;
    _pendingOpen = null;
  }

  void _focus(String id) {
    final order = _orders?.where((o) => o.id == id).firstOrNull;
    if (order == null) return;
    setState(() {
      final group = groupOf(order.status);
      if (!_groups.contains(group)) _groups = {..._groups, group};
      if (_locationFilter != null && _locationFilter != order.locationId) _locationFilter = null;
      _highlighted = id;
    });
    _highlightTimer?.cancel();
    _highlightTimer = Timer(_highlightDuration, () {
      if (mounted) setState(() => _highlighted = null);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _cardKeys[id]?.currentContext;
      if (ctx != null && mounted) {
        unawaited(Scrollable.ensureVisible(ctx,
            duration: const Duration(milliseconds: 300), alignment: 0.05));
      }
    });
    if (order.status == OrderStatus.nuovo) unawaited(_handle(order, OrderAction.accept));
  }

  // ---- azioni ----

  bool _isBusy(String id) => _inFlight.contains(id) || _awaitingRefresh.containsKey(id);

  Future<void> _handle(Order order, OrderAction action) async {
    if (_isBusy(order.id) || _dialogOpen) return;
    final id = order.id;
    switch (action) {
      case OrderAction.accept:
        final decision = await _withDialog(() => AcceptOrderDialog.show(context, order));
        if (decision == null || !mounted) return;
        await _run(id, () => _repo.accept(id, promisedTime: decision.promisedTime));
      case OrderAction.reject:
        if (await _confirm('Rifiutare l\'ordine?', 'Sì, rifiuta')) {
          await _run(id, () => _repo.cancel(id));
        }
      case OrderAction.cancel:
        if (await _confirm('Annullare l\'ordine?', 'Sì, annulla')) {
          await _run(id, () => _repo.cancel(id));
        }
      case OrderAction.changeTime:
        final time = await _withDialog(() => PromisedTimeDialog.show(context, order));
        if (time == null || !mounted) return;
        await _run(id, () => _repo.setPromisedTime(id, time));
      case OrderAction.toPreparation ||
            OrderAction.toReady ||
            OrderAction.toDelivery ||
            OrderAction.complete:
        await _run(id, () => _repo.setStatus(id, action.target!));
    }
  }

  Future<T?> _withDialog<T>(Future<T?> Function() open) async {
    _dialogOpen = true;
    try {
      return await open();
    } finally {
      _dialogOpen = false;
    }
  }

  Future<bool> _confirm(String title, String yes) async {
    final ok = await _withDialog(() => showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            content: const Text('Il cliente vedrà l\'ordine come annullato.'),
            actions: [
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(96, 56)),
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('No'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(120, 56),
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                ),
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(yes),
              ),
            ],
          ),
        ));
    return ok == true && mounted;
  }

  Future<void> _run(String id, Future<void> Function() call) async {
    if (_isBusy(id)) return;
    setState(() => _inFlight.add(id));
    try {
      await call();
      if (!mounted) return;
      final generation = _repo.refresh();
      setState(() {
        _inFlight.remove(id);
        _awaitingRefresh[id] = generation;
      });
    } catch (e) {
      if (!mounted) return;
      // Anche dopo un errore (invalid_transition, order_not_found…) lo stato
      // mostrato è probabilmente vecchio: si ricarica subito.
      _repo.refresh();
      setState(() => _inFlight.remove(id));
      _snack(describeOrderError(e));
    }
  }

  void _snack(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message, style: const TextStyle(fontSize: 18)),
      ));
  }

  // ---- interfaccia ----

  List<LocationInfo> get _manageable => [
        for (final l in _locations)
          if (l.ordersSupported && (_isAdmin || l.id == widget.profile.locationId)) l,
      ];

  List<Order> _visible(List<Order> orders) => sortOrders(orders.where((o) =>
      _groups.contains(groupOf(o.status)) &&
      (_locationFilter == null || o.locationId == _locationFilter)));

  Widget _card(Order o, DateTime now, Map<String, String> names) => KeyedSubtree(
        key: _cardKeys.putIfAbsent(o.id, GlobalKey.new),
        child: OrderCard(
          key: ValueKey('order-${o.id}'),
          order: o,
          now: now,
          locationName: _isAdmin ? (names[o.locationId] ?? 'Sede sconosciuta') : null,
          busy: _isBusy(o.id),
          highlighted: _highlighted == o.id,
          onAction: (a) => _handle(o, a),
        ),
      );

  Widget _content(BuildContext context) {
    final orders = _orders;
    if (orders == null) {
      return _streamError
          ? const SizedBox.shrink()
          : const Center(child: CircularProgressIndicator());
    }
    final visible = _visible(orders);
    if (visible.isEmpty) {
      return Center(
        child: Text('Nessun ordine', style: Theme.of(context).textTheme.headlineSmall),
      );
    }
    final now = ref.read(clockProvider)();
    final names = {for (final l in _locations) l.id: l.name};
    return LayoutBuilder(builder: (context, constraints) {
      Widget column(List<Order> list, String? title) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (title != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                  child: Text('$title (${list.length})',
                      style: Theme.of(context).textTheme.titleLarge),
                ),
              for (final o in list) _card(o, now, names),
            ],
          );
      final Widget body;
      if (constraints.maxWidth >= _wideBreakpoint) {
        final fresh = [for (final o in visible) if (o.status == OrderStatus.nuovo) o];
        final others = [for (final o in visible) if (o.status != OrderStatus.nuovo) o];
        body = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: column(fresh, 'Da accettare')),
            Expanded(child: column(others, 'In lavorazione e chiusi')),
          ],
        );
      } else {
        body = column(visible, null);
      }
      return SingleChildScrollView(padding: const EdgeInsets.all(8), child: body);
    });
  }

  @override
  Widget build(BuildContext context) {
    final orders = _orders ?? const <Order>[];
    // Fuori orario: silenzio fino all'apertura. L'elenco si ricarica almeno ogni 30 s, quindi il
    // suono parte da solo poco dopo l'apertura.
    final now = ref.read(clockProvider)();
    final newIds = {
      for (final o in orders)
        if (o.status == OrderStatus.nuovo && !o.waitingForOpening(now)) o.id,
    };
    return NewOrderAlert(
      newOrderIds: newIds,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OrdersHeader(
            isAdmin: _isAdmin,
            locations: _locations,
            locationFilter: _locationFilter,
            onLocationFilter: (id) => setState(() => _locationFilter = id),
            groups: _groups,
            onGroupToggled: (g) => setState(() {
              _groups = _groups.contains(g) ? ({..._groups}..remove(g)) : {..._groups, g};
            }),
            manageable: _manageable,
            enabledOf: (l) => _pendingEnabled[l.id] ?? l.ordersEnabled,
            isPending: (l) => _pendingEnabled.containsKey(l.id),
            onEnabledChanged: _setEnabled,
            streamError: _streamError,
          ),
          Expanded(child: _content(context)),
        ],
      ),
    );
  }
}
