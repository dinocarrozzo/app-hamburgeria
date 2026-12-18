import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/auth_repository.dart';
import '../auth/auth_widgets.dart';
import '../auth/session.dart';
import '../auth/validators.dart';
import '../cart/cart_controller.dart';
import '../cart/cart_models.dart';
import '../cart/cart_page.dart';
import '../core/key_value_store.dart';
import '../core/load_errors.dart';
import '../core/money.dart';
import '../core/rome_time.dart';
import '../loyalty/loyalty_models.dart';
import '../loyalty/loyalty_repository.dart';
import '../menu/location_status.dart';
import '../menu/menu_models.dart';
import '../menu/menu_providers.dart';
import '../orders/orders_list.dart';
import '../widgets/price_text.dart';
import '../widgets/states.dart';
import 'checkout_draft.dart';
import 'checkout_memory.dart';
import 'delivery_zones.dart';
import 'location_fix.dart';
import 'order_submitter.dart';
import 'place_order_errors.dart';
import 'time_slots.dart';

/// Testo del pagamento: solo alla consegna o al ritiro, nessun pagamento online.
String paymentText(OrderType type) => type == OrderType.delivery
    ? 'Paghi alla consegna, in contanti o con carta (POS). Nessun pagamento online.'
    : 'Paghi al ritiro, in contanti o con carta (POS). Nessun pagamento online.';

/// Conferma ordine (`/checkout`, solo registrati: il router manda gli ospiti all'accesso).
class CheckoutPage extends ConsumerStatefulWidget {
  const CheckoutPage({super.key});

  @override
  ConsumerState<CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends ConsumerState<CheckoutPage> with CartReconciler {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _address = TextEditingController();
  final _addressNotes = TextEditingController();
  final _note = TextEditingController();

  OrderType _type = OrderType.delivery;
  bool? _asap;
  DateTime? _slot;
  String? _zoneId;
  String? _rewardId;
  double? _lat;
  double? _lng;
  String? _fixMessage;
  bool _locating = false;
  bool _prefilled = false;

  bool _busy = false;
  bool _unknown = false;
  String? _message;
  String? _highlightProductId;
  String? _phoneServerError;
  String? _addressServerError;
  Timer? _minuteTimer;

  @override
  void initState() {
    super.initState();
    final memory = CheckoutMemory.read(ref.read(keyValueStoreProvider));
    _address.text = memory.address;
    _addressNotes.text = memory.addressNotes;
    _zoneId = memory.zoneId;
    // L'ora corrente cambia le fasce: si ridisegna ogni minuto.
    _minuteTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _minuteTimer?.cancel();
    for (final c in [_name, _phone, _email, _address, _addressNotes, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  void _prefill() {
    if (_prefilled) return;
    final profile = ref.read(currentCustomerProvider).value;
    if (profile == null) return;
    _prefilled = true;
    if (_name.text.isEmpty) _name.text = profile.fullName ?? '';
    if (_phone.text.isEmpty) _phone.text = profile.phone ?? '';
    if (_email.text.isEmpty) {
      _email.text = profile.email ?? ref.read(authRepositoryProvider).currentEmail ?? '';
    }
  }

  void _changed() {
    // Qualunque cambio dei dati fa sparire l'avviso «non sappiamo»: la chiave cambierà.
    if (_message != null || _unknown) {
      setState(() {
        _message = null;
        _unknown = false;
      });
    }
  }

  Future<void> _useMyPosition() async {
    if (_locating) return;
    setState(() {
      _locating = true;
      _fixMessage = null;
    });
    final r = await ref.read(locationFixProvider).current();
    if (!mounted) return;
    setState(() {
      _locating = false;
      switch (r) {
        case LocationFound(:final lat, :final lng):
          _lat = lat;
          _lng = lng;
          _fixMessage = 'Posizione aggiunta: il rider la vedrà sulla mappa';
        case LocationNotFound(:final problem):
          _fixMessage = locationFixMessage(problem);
      }
    });
    _changed();
  }

  Future<void> _submit({
    required Cart cart,
    required Location location,
    required DeliveryTerms? terms,
    required bool asap,
  }) async {
    if (_busy) return;
    _phoneServerError = null;
    _addressServerError = null;
    if (!(_form.currentState?.validate() ?? false)) return;
    final draft = CheckoutDraft(
      cart: cart,
      type: _type,
      requestedTime: asap ? null : _slot,
      customerName: cleanText(_name.text),
      phone: _phone.text.trim(),
      email: _email.text.trim(),
      address: _address.text.trim(),
      addressNotes: _addressNotes.text.trim(),
      note: _note.text.trim(),
      zoneId: terms is ZonedDelivery ? _zoneId : null,
      destLat: _lat,
      destLng: _lng,
      rewardId: _rewardId,
    );
    setState(() {
      _busy = true;
      _message = null;
      _highlightProductId = null;
    });
    final result = await ref.read(orderSubmitterProvider).submit(draft);
    if (!mounted) return;
    switch (result) {
      case Placed(:final orderId):
        if (_type == OrderType.delivery) {
          await CheckoutMemory(
            address: draft.address,
            addressNotes: draft.addressNotes,
            zoneId: draft.zoneId,
          ).save(ref.read(keyValueStoreProvider));
        }
        ref.read(cartProvider.notifier).clear();
        ref.invalidate(loyaltyBalanceProvider);
        ref.invalidate(loyaltyMovementsProvider);
        ref.invalidate(ordersListProvider);
        if (!mounted) return;
        context.go('/orders/$orderId?placed=1');
      case Unknown():
        setState(() {
          _busy = false;
          _unknown = true;
          _message = unknownResultMessage;
        });
      case Failed(:final problem):
        _handle(problem, location);
    }
  }

  void _handle(CheckoutProblem p, Location location) {
    setState(() {
      _busy = false;
      _unknown = false;
      _message = p.message;
      if (p.recomputeSlots) {
        _slot = null;
        if (p.kind != CheckoutProblemKind.invalidTime) _asap = false;
      }
      switch (p.kind) {
        case CheckoutProblemKind.productUnavailable || CheckoutProblemKind.choicesChanged:
          _highlightProductId = p.productId;
        case CheckoutProblemKind.invalidZone:
          _zoneId = null;
        case CheckoutProblemKind.deliveryUnavailable:
          _zoneId = null;
          _type = OrderType.pickup;
          _asap = null;
        case CheckoutProblemKind.insufficientPoints || CheckoutProblemKind.invalidReward:
          _rewardId = null;
        case CheckoutProblemKind.phoneRequired:
          _phoneServerError = p.message;
        case CheckoutProblemKind.addressRequired:
          _addressServerError = p.message;
        default:
          break;
      }
    });
    if (p.kind == CheckoutProblemKind.deliveryUnavailable) {
      ref.read(deliveryUnavailableProvider.notifier).mark(location.id);
    }
    if (p.reloadZones) ref.invalidate(deliveryZonesProvider(location.id));
    if (p.kind == CheckoutProblemKind.ordersDisabled || p.kind == CheckoutProblemKind.locationNotFound) {
      ref.invalidate(locationsProvider);
    }
    if (p.kind == CheckoutProblemKind.insufficientPoints || p.kind == CheckoutProblemKind.invalidReward) {
      ref.invalidate(loyaltyBalanceProvider);
      ref.invalidate(loyaltyProgramProvider);
    }
    if (p.kind == CheckoutProblemKind.phoneRequired || p.kind == CheckoutProblemKind.addressRequired) {
      _form.currentState?.validate();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cart = ref.watch(cartProvider);
    watchMenuForReconcile(cart.locationId);
    ref.watch(currentCustomerProvider);
    _prefill();
    if (cart.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Conferma ordine')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (reconcileNotice != null) ...[NoticeCard(text: reconcileNotice!), const SizedBox(height: 16)],
                const Text('Il carrello è vuoto', textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton(onPressed: () => context.go('/menu'), child: const Text('Guarda il menu')),
              ],
            ),
          ),
        ),
      );
    }
    final locations = ref.watch(locationsProvider);
    final location = cartLocation(ref, cart);
    if (location == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Conferma ordine')),
        body: locations.isLoading
            ? const LoadingView()
            : ErrorView(
                message: locations.hasError ? describeLoadError(locations.error!) : 'Sede non trovata: aggiorna l\'app',
                onRetry: () => ref.invalidate(locationsProvider),
              ),
      );
    }
    final now = ref.watch(clockProvider)();
    final status = locationStatus(location, now);
    final zonesAsync = ref.watch(deliveryZonesProvider(location.id));
    final unavailable = ref.watch(deliveryUnavailableProvider).contains(location.id);
    final terms = zonesAsync.hasValue ? deliveryTerms(location, zonesAsync.requireValue, unavailable: unavailable) : null;
    final deliveryOffered = terms is! DeliveryUnavailable;
    if (!deliveryOffered && _type == OrderType.delivery) _type = OrderType.pickup;
    final isDelivery = _type == OrderType.delivery;

    // Orario
    final asapOk = asapAvailable(location, _type, now);
    final allSlots = slots(location, _type, now);
    if (_slot != null && !allSlots.contains(_slot)) _slot = null;
    final asap = (_asap ?? asapOk) && asapOk;
    final days = groupByDay(allSlots, now);

    // Importi (indicativi)
    final subtotal = cart.subtotalCents;
    final fee = isDelivery ? (terms == null ? null : deliveryFeeFor(terms, _zoneId)) : 0;
    final missing = isDelivery && terms != null ? missingForMinimum(terms, _zoneId, subtotal) : 0;
    final zone = terms is ZonedDelivery ? terms.byId(_zoneId) : null;

    // Premi
    final balance = ref.watch(loyaltyBalanceProvider).value;
    final rewards = ref.watch(loyaltyProgramProvider).value?.rewards ?? const <Reward>[];
    final affordable = [for (final r in rewards) if (balance != null && r.pointsCost <= balance) r];
    if (_rewardId != null && !affordable.any((r) => r.id == _rewardId)) _rewardId = null;

    final blockers = <String>[
      if (!status.canOrder) status.orderingNotice ?? 'Non si può ordinare in questa sede',
      if (isDelivery && terms == null && zonesAsync.hasError) 'Non riusciamo a leggere i comuni serviti: riprova',
      if (isDelivery && terms is ZonedDelivery && zone == null) 'Scegli il comune di consegna',
      if (missing > 0)
        'Mancano ${formatEuro(missing)} per l\'ordine minimo di ${formatEuro(zone!.minOrderCents)} a ${zone.label}',
      if (!asap && _slot == null)
        allSlots.isEmpty ? 'Nessun orario disponibile nei prossimi giorni' : 'Scegli un orario',
    ];
    final canSubmit = blockers.isEmpty && !_busy;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Conferma ordine')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('Ordine a ${location.name}', style: theme.textTheme.titleMedium),
            if (reconcileNotice != null) ...[const SizedBox(height: 8), NoticeCard(text: reconcileNotice!)],
            if (status.orderingNotice != null) ...[const SizedBox(height: 8), NoticeCard(text: status.orderingNotice!)],
            const SizedBox(height: 16),
            _Section(title: 'Come lo vuoi?'),
            if (deliveryOffered)
              SegmentedButton<OrderType>(
                key: const Key('order-type'),
                segments: const [
                  ButtonSegment(value: OrderType.delivery, label: Text('Consegna'), icon: Icon(Icons.delivery_dining)),
                  ButtonSegment(value: OrderType.pickup, label: Text('Asporto'), icon: Icon(Icons.storefront)),
                ],
                selected: {_type},
                onSelectionChanged: (s) {
                  setState(() {
                    _type = s.first;
                    _asap = null;
                    _slot = null;
                  });
                  _changed();
                },
              )
            else
              const NoticeCard(
                key: Key('delivery-unavailable'),
                text: "Le consegne sono sospese in questo momento: puoi ordinare d'asporto",
              ),
            const SizedBox(height: 16),
            _Section(title: 'I tuoi dati'),
            TextFormField(
              key: const Key('field-name'),
              controller: _name,
              decoration: const InputDecoration(labelText: 'Nome'),
              textCapitalization: TextCapitalization.words,
              maxLength: 100,
              validator: validateFullName,
              onChanged: (_) => _changed(),
            ),
            TextFormField(
              key: const Key('field-phone'),
              controller: _phone,
              decoration: InputDecoration(labelText: 'Telefono', errorText: _phoneServerError),
              keyboardType: TextInputType.phone,
              validator: validatePhone,
              onChanged: (_) => _changed(),
            ),
            TextFormField(
              key: const Key('field-email'),
              controller: _email,
              decoration: const InputDecoration(labelText: 'Email per questo ordine'),
              keyboardType: TextInputType.emailAddress,
              validator: (v) => (v ?? '').trim().isEmpty ? null : validateEmail(v),
              onChanged: (_) => _changed(),
            ),
            if (isDelivery) ...[
              const SizedBox(height: 16),
              _Section(title: 'Dove consegniamo'),
              ..._zoneSection(location, terms, zonesAsync),
              TextFormField(
                key: const Key('field-address'),
                controller: _address,
                decoration: InputDecoration(
                  labelText: 'Indirizzo (via e numero)',
                  errorText: _addressServerError,
                ),
                maxLength: 300,
                validator: (v) => (v ?? '').trim().isEmpty ? "Scrivi l'indirizzo di consegna" : null,
                onChanged: (_) => _changed(),
              ),
              TextFormField(
                key: const Key('field-address-notes'),
                controller: _addressNotes,
                decoration: const InputDecoration(labelText: 'Citofono, scala, piano (facoltativo)'),
                maxLength: 300,
                onChanged: (_) => _changed(),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton.icon(
                  key: const Key('use-position'),
                  onPressed: _locating ? null : _useMyPosition,
                  icon: const Icon(Icons.my_location),
                  label: Text(_lat != null ? 'Aggiorna la posizione' : "Sono all'indirizzo: usa la mia posizione"),
                ),
              ),
              if (_fixMessage != null)
                Semantics(liveRegion: true, child: Padding(padding: const EdgeInsets.only(top: 4), child: Text(_fixMessage!))),
              if (_lat != null)
                TextButton(
                  onPressed: () {
                    setState(() {
                      _lat = null;
                      _lng = null;
                      _fixMessage = 'Posizione tolta';
                    });
                    _changed();
                  },
                  child: const Text('Togli la posizione'),
                ),
            ],
            const SizedBox(height: 16),
            _Section(title: isDelivery ? 'Quando vuoi riceverlo' : 'Quando passi a ritirarlo'),
            if (isDelivery && deliveryWindowText(location, now) != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(deliveryWindowText(location, now)!, key: const Key('delivery-window')),
              ),
            RadioGroup<bool>(
              groupValue: asap,
              onChanged: (v) {
                if (v == null) return;
                setState(() => _asap = v);
                _changed();
              },
              child: Column(
                children: [
                  RadioListTile<bool>(
                    key: const Key('time-asap'),
                    contentPadding: EdgeInsets.zero,
                    value: true,
                    enabled: asapOk,
                    title: const Text('Prima possibile'),
                    subtitle: asapOk
                        ? null
                        : Text(isDelivery && isOpenNow(location, now)
                            ? 'Non disponibile: a quest\'ora la consegna arriverebbe fuori fascia'
                            : 'Non disponibile: il locale ora è chiuso'),
                  ),
                  RadioListTile<bool>(
                    key: const Key('time-scheduled'),
                    contentPadding: EdgeInsets.zero,
                    value: false,
                    title: const Text('Scegli un orario'),
                  ),
                ],
              ),
            ),
            if (!asap) ..._slotPickers(days),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('field-note'),
              controller: _note,
              decoration: const InputDecoration(labelText: 'Note per la cucina (facoltativo)'),
              maxLength: 500,
              maxLines: 3,
              minLines: 1,
              onChanged: (_) => _changed(),
            ),
            if (affordable.isNotEmpty) ...[
              const SizedBox(height: 8),
              _Section(title: 'Premio fedeltà'),
              Text('Hai ${pointsText(balance!)}: puoi aggiungere un premio a questo ordine.'),
              RadioGroup<String?>(
                groupValue: _rewardId,
                onChanged: (v) {
                  setState(() => _rewardId = v);
                  _changed();
                },
                child: Column(
                  children: [
                    const RadioListTile<String?>(
                      key: Key('reward-none'),
                      contentPadding: EdgeInsets.zero,
                      value: null,
                      title: Text('Nessun premio'),
                    ),
                    for (final r in affordable)
                      RadioListTile<String?>(
                        key: Key('reward-${r.id}'),
                        contentPadding: EdgeInsets.zero,
                        value: r.id,
                        title: Text(r.name),
                        subtitle: Text('${pointsText(r.pointsCost)} · omaggio'),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            _Section(title: 'Riepilogo'),
            for (var i = 0; i < cart.lines.length; i++)
              CartLineTile(
                index: i,
                line: cart.lines[i],
                editable: cart.lines[i].productId == _highlightProductId,
                highlighted: cart.lines[i].productId == _highlightProductId,
              ),
            if (_rewardId != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Premio: ${affordable.firstWhere((r) => r.id == _rewardId).name}'),
                trailing: const Text('omaggio'),
              ),
            const SizedBox(height: 8),
            _Amount(label: 'Prodotti', cents: subtotal),
            if (isDelivery)
              fee == null
                  ? const _AmountText(label: 'Consegna', value: 'scegli il comune')
                  : _Amount(label: 'Consegna', cents: fee, key: const Key('fee-row')),
            _Amount(label: 'Totale stimato', cents: subtotal + (fee ?? 0), bold: true, key: const Key('total-row')),
            const SizedBox(height: 4),
            const Text('Il totale definitivo te lo conferma il locale all\'invio.'),
            const SizedBox(height: 8),
            Text(paymentText(_type), key: const Key('payment-text')),
            const SizedBox(height: 16),
            if (_message != null) ...[FormMessage(_message!, key: const Key('checkout-message')), const SizedBox(height: 12)],
            for (final b in blockers)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(b, key: Key('blocker-$b'), style: TextStyle(color: theme.colorScheme.error)),
              ),
            BusyButton(
              key: const Key('submit-order'),
              label: _unknown ? 'Riprova' : 'Invia ordine',
              busy: _busy,
              onPressed: canSubmit
                  ? () => _submit(cart: cart, location: location, terms: terms, asap: asap)
                  : null,
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  List<Widget> _zoneSection(Location location, DeliveryTerms? terms, AsyncValue<List<DeliveryZone>> zonesAsync) {
    if (zonesAsync.isLoading && !zonesAsync.hasValue) return const [LoadingView(label: 'Caricamento dei comuni')];
    if (zonesAsync.hasError && !zonesAsync.hasValue) {
      return [
        ErrorView(
          compact: true,
          message: describeLoadError(zonesAsync.error!),
          onRetry: () => ref.invalidate(deliveryZonesProvider(location.id)),
        ),
      ];
    }
    return switch (terms) {
      FlatDelivery(:final feeCents) => [Text('Consegna: ${formatEuro(feeCents)}')],
      ZonedDelivery(:final zones) => [
          DropdownButtonFormField<String>(
            key: const Key('field-zone'),
            initialValue: terms.byId(_zoneId)?.id,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Comune'),
            items: [
              for (final z in zones)
                DropdownMenuItem(
                  value: z.id,
                  child: Text('${z.label} · ${z.terms}', key: Key('zone-${z.id}'), overflow: TextOverflow.ellipsis),
                ),
            ],
            validator: (v) => v == null ? 'Scegli il comune di consegna' : null,
            onChanged: (v) {
              setState(() => _zoneId = v);
              _changed();
            },
          ),
          if (terms.byId(_zoneId) != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(terms.byId(_zoneId)!.terms, key: const Key('zone-terms')),
            ),
          const SizedBox(height: 8),
        ],
      _ => const [],
    };
  }

  List<Widget> _slotPickers(List<(String, List<DateTime>)> days) {
    if (days.isEmpty) return const [Text('Nessun orario disponibile nei prossimi giorni')];
    final now = ref.read(clockProvider)();
    final selectedDay = _slot == null ? days.first.$1 : dayLabel(_slot!, now);
    final daySlots = days.firstWhere((d) => d.$1 == selectedDay, orElse: () => days.first).$2;
    return [
      DropdownButtonFormField<String>(
        key: ValueKey('field-day-$selectedDay'),
        initialValue: selectedDay,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Giorno'),
        items: [for (final d in days) DropdownMenuItem(value: d.$1, child: Text(d.$1))],
        onChanged: (v) {
          final day = days.firstWhere((d) => d.$1 == v);
          setState(() => _slot = day.$2.first);
          _changed();
        },
      ),
      const SizedBox(height: 8),
      DropdownButtonFormField<DateTime>(
        key: ValueKey('field-slot-$selectedDay-${_slot?.toIso8601String()}'),
        initialValue: _slot,
        isExpanded: true,
        decoration: InputDecoration(labelText: _type == OrderType.delivery ? 'Orario di arrivo' : 'Orario di ritiro'),
        hint: const Text('Scegli'),
        items: [for (final s in daySlots) DropdownMenuItem(value: s, child: Text(formatRomeHm(s)))],
        validator: (v) => v == null ? 'Scegli un orario' : null,
        onChanged: (v) {
          setState(() => _slot = v);
          _changed();
        },
      ),
    ];
  }
}

bool isOpenNow(Location location, DateTime now) => locationStatus(location, now).open;

class _Section extends StatelessWidget {
  const _Section({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
      );
}

class _Amount extends StatelessWidget {
  const _Amount({super.key, required this.label, required this.cents, this.bold = false});

  final String label;
  final int cents;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final style = bold ? Theme.of(context).textTheme.titleMedium : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(children: [Expanded(child: Text(label, style: style)), PriceText(cents, style: style)]),
    );
  }
}

class _AmountText extends StatelessWidget {
  const _AmountText({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [Expanded(child: Text(label)), Text(value)]),
      );
}
