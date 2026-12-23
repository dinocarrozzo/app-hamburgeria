import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/auth_repository.dart';
import '../auth/auth_widgets.dart';
import '../auth/session.dart';
import '../auth/sign_out.dart';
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

  /// Apertura per cui il cliente ha scelto «Appena aprite» (sede chiusa). «Prima possibile» scelto a
  /// sede aperta non diventa mai «appena aprite» da solo se la sede chiude nel frattempo.
  DateTime? _asapOpening;
  DateTime? _slot;
  String? _zoneId;
  String? _rewardId;
  double? _lat;
  double? _lng;
  String? _fixMessage;
  bool _locating = false;
  bool _prefilled = false;

  bool _busy = false;
  String? _message;

  /// Bozza inviata senza risposta certa e la sua chiave: «Riprova» rimanda QUESTA, con il
  /// modulo bloccato finché il server non risponde davvero (revisione D, MJ1).
  CheckoutDraft? _frozen;
  String? _frozenKey;

  /// Un invio precedente (anche prima di un riavvio) è rimasto senza risposta.
  bool _previousUncertain = false;

  /// Il server ha detto `delivery_unavailable` in questa apertura della cassa: la consegna
  /// è nascosta finché non si riapre la cassa (revisione D, MD2).
  bool _deliveryUnavailable = false;

  /// Dopo `delivery_unavailable` l'asporto va scelto dal cliente, mai da solo (MD4).
  bool _pickupConfirmNeeded = false;

  /// Le zone sono state rilette in questa apertura (MD2).
  bool _zonesRefreshed = false;
  bool _signInNeeded = false;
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
    _previousUncertain = ref.read(orderSubmitterProvider).pending() != null;
    // Tariffe e minimi di adesso: le zone si rileggono a ogni apertura della cassa (MD2).
    // Dopo il primo frame (un provider non si invalida mentre si costruiscono i widget);
    // fino ad allora la consegna resta bloccata come «in caricamento».
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final locationId = ref.read(cartProvider).locationId;
      if (locationId != null && !ref.read(deliveryZonesProvider(locationId)).isLoading) {
        ref.invalidate(deliveryZonesProvider(locationId));
      }
      setState(() => _zonesRefreshed = true);
    });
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
    if (_message != null || _signInNeeded) {
      setState(() {
        _message = null;
        _signInNeeded = false;
      });
    }
  }

  void _addressChanged() {
    // Coordinate prese per un altro indirizzo: il rider andrebbe nel posto sbagliato (mn5).
    if (_lat != null) {
      setState(() {
        _lat = null;
        _lng = null;
        _fixMessage = "Posizione tolta perché hai cambiato l'indirizzo: se sei lì, aggiungila di nuovo";
      });
    }
    _changed();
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
          _fixMessage = 'Posizione aggiunta: aiuterà il rider a trovarti';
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
    required OrderType type,
    required DateTime? slot,
    required DateTime? atOpening,
    required String? rewardId,
  }) async {
    if (_busy) return;
    _phoneServerError = null;
    _addressServerError = null;
    if (!(_form.currentState?.validate() ?? false)) return;
    final draft = CheckoutDraft(
      cart: cart,
      type: type,
      requestedTime: slot,
      atOpening: atOpening,
      customerName: cleanText(_name.text),
      phone: _phone.text.trim(),
      email: _email.text.trim(),
      address: _address.text.trim(),
      addressNotes: _addressNotes.text.trim(),
      note: _note.text.trim(),
      zoneId: terms is ZonedDelivery ? _zoneId : null,
      destLat: type == OrderType.delivery ? _lat : null,
      destLng: type == OrderType.delivery ? _lng : null,
      rewardId: rewardId,
    );
    await _send(draft, location, null);
  }

  /// Rimanda la bozza congelata con la sua chiave (dopo un esito ignoto).
  Future<void> _retryFrozen(Location location) async {
    final draft = _frozen;
    if (_busy || draft == null) return;
    await _send(draft, location, _frozenKey);
  }

  Future<void> _send(CheckoutDraft draft, Location location, String? retryKey) async {
    setState(() {
      _busy = true;
      _message = null;
      _highlightProductId = null;
      _signInNeeded = false;
    });
    final result = await ref.read(orderSubmitterProvider).submit(draft, retryKey: retryKey);
    if (!mounted) return;
    switch (result) {
      case Placed(:final orderId):
        if (draft.type == OrderType.delivery) {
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
      case Unknown(:final key):
        setState(() {
          _busy = false;
          _frozen = draft;
          _frozenKey = key;
          _message = unknownResultMessage;
        });
      case Failed(:final problem):
        // Risposta certa: il modulo si sblocca (nessun ordine con quella chiave).
        _frozen = null;
        _frozenKey = null;
        _previousUncertain = false;
        _handle(problem, location);
    }
  }

  void _handle(CheckoutProblem p, Location location) {
    setState(() {
      _busy = false;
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
          _deliveryUnavailable = true;
          if (_type == OrderType.delivery) _pickupConfirmNeeded = true;
          _asap = null;
          _slot = null;
        case CheckoutProblemKind.signIn:
          _signInNeeded = true;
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
    if (p.reloadZones) ref.invalidate(deliveryZonesProvider(location.id));
    if (p.reloadLocation) ref.invalidate(locationsProvider);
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
    final frozen = _frozen;
    if (frozen != null) {
      // Anche se nel frattempo il carrello è cambiato: si rimanda ciò che era partito.
      final frozenLocation = cartLocation(ref, frozen.cart);
      if (frozenLocation != null) return _frozenView(frozenLocation, frozen);
    }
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
    final terms = zonesAsync.hasValue
        ? deliveryTerms(location, zonesAsync.requireValue, unavailable: _deliveryUnavailable)
        : null;
    // Valori ricavati, senza cambiare lo stato nel build (mn9).
    final deliveryOffered = terms is! DeliveryUnavailable;
    final type = deliveryOffered ? _type : OrderType.pickup;
    final confirmPickup = !deliveryOffered && _type == OrderType.delivery && _pickupConfirmNeeded;
    final isDelivery = type == OrderType.delivery;
    final zonesLoading = isDelivery && (zonesAsync.isLoading || !_zonesRefreshed);

    // Orario
    final window = nextOpeningWindow(location, now);
    final asapOk = window == null ? asapAvailable(location, type, now) : atOpeningAvailable(location, type, window);
    final allSlots = slots(location, type, now);
    final slot = _slot != null && allSlots.contains(_slot) ? _slot : null;
    // A sede chiusa niente è già scelto: «Appena aprite» lo tocca il cliente.
    final asap = asapOk &&
        (window == null ? _asap ?? true : _asap == true && _asapOpening?.isAtSameMomentAs(window.opensAt) == true);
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
    final rewardId = affordable.any((r) => r.id == _rewardId) ? _rewardId : null;

    final blockers = <String>[
      if (!status.canOrder) status.orderingNotice ?? 'Non si può ordinare in questa sede',
      if (confirmPickup) "Le consegne sono sospese: tocca «Ordina d'asporto» per continuare",
      if (zonesLoading) 'Caricamento dei comuni e delle tariffe',
      if (isDelivery && terms == null && zonesAsync.hasError) 'Non riusciamo a leggere i comuni serviti: riprova',
      if (isDelivery && terms is ZonedDelivery && zone == null) 'Scegli il comune di consegna',
      if (missing > 0)
        'Mancano ${formatEuro(missing)} per l\'ordine minimo di ${formatEuro(zone!.minOrderCents)} a ${zone.label}',
      if (!asap && slot == null)
        allSlots.isNotEmpty
            ? 'Scegli un orario'
            : asapOk
                ? 'Scegli «Appena aprite»'
                : _noSlotsText(window, type),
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
            if (_previousUncertain) ...[
              const SizedBox(height: 8),
              const NoticeCard(
                key: Key('previous-uncertain'),
                text: "L'ultimo invio è rimasto senza risposta: prima di inviare di nuovo controlla in "
                    '«I miei ordini» che non sia già arrivato.',
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: const Key('previous-check-orders'),
                  onPressed: () => context.go('/orders'),
                  child: const Text('Controlla i miei ordini'),
                ),
              ),
            ],
            const SizedBox(height: 16),
            _Section(title: 'Come lo vuoi?'),
            if (deliveryOffered)
              SegmentedButton<OrderType>(
                key: const Key('order-type'),
                segments: const [
                  ButtonSegment(value: OrderType.delivery, label: Text('Consegna'), icon: Icon(Icons.delivery_dining)),
                  ButtonSegment(value: OrderType.pickup, label: Text('Asporto'), icon: Icon(Icons.storefront)),
                ],
                selected: {type},
                onSelectionChanged: (s) {
                  setState(() {
                    _type = s.first;
                    _asap = null;
                    _slot = null;
                  });
                  _changed();
                },
              )
            else ...[
              const NoticeCard(
                key: Key('delivery-unavailable'),
                text: "Le consegne sono sospese in questo momento: puoi ordinare d'asporto",
              ),
              if (confirmPickup) ...[
                const SizedBox(height: 8),
                FilledButton.tonal(
                  key: const Key('switch-to-pickup'),
                  onPressed: () {
                    setState(() {
                      _type = OrderType.pickup;
                      _pickupConfirmNeeded = false;
                      _asap = null;
                      _slot = null;
                      _message = null;
                    });
                  },
                  child: const Text("Ordina d'asporto"),
                ),
              ],
            ],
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
                onChanged: (_) => _addressChanged(),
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
                setState(() {
                  _asap = v;
                  _asapOpening = window?.opensAt;
                });
                _changed();
              },
              child: Column(
                children: [
                  RadioListTile<bool>(
                    key: const Key('time-asap'),
                    contentPadding: EdgeInsets.zero,
                    value: true,
                    enabled: asapOk,
                    title: Text(window == null ? 'Prima possibile' : 'Appena aprite'),
                    subtitle: _asapSubtitle(location, window, asapOk, now),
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
            if (!asap) ..._slotPickers(days, slot, type, window),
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
                groupValue: rewardId,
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
            if (rewardId != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Premio: ${affordable.firstWhere((r) => r.id == rewardId).name}'),
                trailing: const Text('omaggio'),
              ),
            const SizedBox(height: 8),
            _Amount(label: 'Prodotti', cents: subtotal),
            if (isDelivery)
              fee == null
                  ? _AmountText(label: 'Consegna', value: zonesLoading ? 'in caricamento' : 'scegli il comune')
                  : _Amount(label: 'Consegna', cents: fee, key: const Key('fee-row')),
            _Amount(label: 'Totale stimato', cents: subtotal + (fee ?? 0), bold: true, key: const Key('total-row')),
            const SizedBox(height: 4),
            const Text('Il totale definitivo te lo conferma il locale all\'invio.'),
            const SizedBox(height: 8),
            Text(paymentText(type), key: const Key('payment-text')),
            const SizedBox(height: 16),
            if (status.canOrder && window != null) ...[
              NoticeCard(
                key: const Key('outside-hours-note'),
                text: '$outsideHoursNote. ${openingText(window.opensAt, now)}.',
              ),
              const SizedBox(height: 16),
            ],
            if (_message != null) ...[FormMessage(_message!, key: const Key('checkout-message')), const SizedBox(height: 12)],
            if (_signInNeeded) ...[
              OutlinedButton(
                key: const Key('checkout-sign-in'),
                onPressed: () async {
                  // La sessione sul telefono non vale più per il server: si esce e si rientra.
                  await ref.read(signOutProvider)();
                  if (context.mounted) context.go('/login?next=${Uri.encodeComponent('/checkout')}');
                },
                child: const Text('Accedi di nuovo'),
              ),
              const SizedBox(height: 12),
            ],
            for (final b in blockers)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(b, key: Key('blocker-$b'), style: TextStyle(color: theme.colorScheme.error)),
              ),
            BusyButton(
              key: const Key('submit-order'),
              label: 'Invia ordine',
              busy: _busy,
              onPressed: canSubmit
                  ? () => _submit(
                        cart: cart,
                        location: location,
                        terms: terms,
                        type: type,
                        slot: asap ? null : slot,
                        atOpening: asap ? window?.opensAt : null,
                        rewardId: rewardId,
                      )
                  : null,
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  /// Esito ignoto: modulo bloccato, solo «Riprova» (stessa bozza, stessa chiave) oppure il
  /// controllo in «I miei ordini» (revisione D, MJ1).
  Widget _frozenView(Location location, CheckoutDraft draft) {
    final theme = Theme.of(context);
    String at(DateTime t) => '${dayLabel(t, ref.read(clockProvider)()).toLowerCase()} alle ${formatRomeHm(t)}';
    final when = switch (draft) {
      CheckoutDraft(:final requestedTime?) => at(requestedTime),
      CheckoutDraft(:final atOpening?) => 'appena apriamo (${at(atOpening)})',
      _ => 'prima possibile',
    };
    final what = draft.type == OrderType.delivery ? 'Consegna a ${draft.address}' : "Asporto a ${location.name}";
    return Scaffold(
      appBar: AppBar(title: const Text('Conferma ordine')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FormMessage(_message ?? unknownResultMessage, key: const Key('checkout-message')),
          const SizedBox(height: 16),
          Text('Il tuo ordine', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text('$what, $when', key: const Key('frozen-summary')),
          Text('Prodotti: ${formatEuro(draft.cart.subtotalCents)}'),
          const SizedBox(height: 12),
          const Text('Finché il locale non risponde i dati restano questi, così l\'ordine non parte due volte. '
              'Puoi anche controllare se è già arrivato in «I miei ordini».'),
          const SizedBox(height: 16),
          BusyButton(
            key: const Key('submit-order'),
            label: 'Riprova',
            busy: _busy,
            onPressed: () => _retryFrozen(location),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('check-orders'),
            onPressed: _busy ? null : () => context.go('/orders'),
            child: const Text('Controlla i miei ordini'),
          ),
        ],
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

  /// Riga sotto «Prima possibile» / «Appena aprite»: perché non si può scegliere, o quando si apre.
  Widget? _asapSubtitle(Location location, OpeningWindow? window, bool available, DateTime now) {
    if (window != null) {
      return Text(available
          ? '${openingText(window.opensAt, now)}: il locale ti dirà a che ora sarà pronto'
          : "Non disponibile: all'apertura la consegna arriverebbe fuori fascia");
    }
    if (available) return null;
    return Text(isOpenNow(location, now)
        ? "Non disponibile: a quest'ora la consegna arriverebbe fuori fascia"
        : 'Non disponibile: il locale ora è chiuso');
  }

  String _noSlotsText(OpeningWindow? window, OrderType type) => window == null
      ? 'Nessun orario disponibile nei prossimi giorni'
      : type == OrderType.delivery
          ? "Nessun orario di consegna alla prossima apertura: scegli l'asporto"
          : 'Nessun orario disponibile alla prossima apertura';

  List<Widget> _slotPickers(
      List<(String, List<DateTime>)> days, DateTime? slot, OrderType type, OpeningWindow? window) {
    if (days.isEmpty) return [Text(_noSlotsText(window, type))];
    final now = ref.read(clockProvider)();
    final selectedDay = slot == null ? days.first.$1 : dayLabel(slot, now);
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
        key: ValueKey('field-slot-$selectedDay-${slot?.toIso8601String()}'),
        initialValue: slot,
        isExpanded: true,
        decoration: InputDecoration(labelText: type == OrderType.delivery ? 'Orario di arrivo' : 'Orario di ritiro'),
        hint: const Text('Scegli'),
        items: [for (final s in daySlots) DropdownMenuItem(value: s, child: Text(slotText(s)))],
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
