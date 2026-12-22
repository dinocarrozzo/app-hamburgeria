import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../news/news_dialogs.dart' show newsPickersProvider;
import '../orders/order_format.dart' show clockProvider, formatEuro;
import '../orders/order_models.dart' show LocationInfo;
import 'customer_models.dart';
import 'customers_page.dart';
import 'customers_repository.dart';

enum _Period {
  days30('Ultimi 30 giorni', 30),
  days90('Ultimi 90 giorni', 90),
  custom('Personalizzato', null);

  const _Period(this.label, this.days);
  final String label;
  final int? days;
}

/// Cruscotto: indicatori per periodo e sede.
class CustomerDashboardView extends ConsumerStatefulWidget {
  const CustomerDashboardView({super.key, required this.locations});

  final List<LocationInfo> locations;

  @override
  ConsumerState<CustomerDashboardView> createState() => _CustomerDashboardViewState();
}

class _CustomerDashboardViewState extends ConsumerState<CustomerDashboardView> {
  _Period _period = _Period.days30;
  late DateTime _from;
  late DateTime _to;
  String? _locationId;
  CustomerDashboard? _data;
  String? _error;
  int _seq = 0;

  DateTime get _today {
    final n = ref.read(clockProvider)();
    return DateTime(n.year, n.month, n.day);
  }

  @override
  void initState() {
    super.initState();
    _usePreset(_period);
    unawaited(_load());
  }

  /// «Ultimi N giorni» = oggi compreso.
  void _usePreset(_Period p) {
    final days = p.days;
    if (days == null) return;
    final t = _today;
    _to = t;
    _from = DateTime(t.year, t.month, t.day - days + 1);
  }

  Future<void> _load() async {
    final seq = ++_seq;
    setState(() {
      _data = null;
      _error = null;
    });
    try {
      final d = await ref.read(customersRepositoryProvider).dashboard(_from, _to, locationId: _locationId);
      if (mounted && seq == _seq) setState(() => _data = d);
    } catch (e) {
      if (mounted && seq == _seq) setState(() => _error = describeCustomerError(e));
    }
  }

  void _setPeriod(_Period p) {
    setState(() {
      _period = p;
      _usePreset(p);
    });
    if (p != _Period.custom) unawaited(_load());
  }

  /// Data d'inizio o di fine; l'altra si adegua se il periodo si rovescerebbe.
  Future<void> _pick({required bool start}) async {
    final d = await ref.read(newsPickersProvider).pickDate(context,
        initial: start ? _from : _to, first: DateTime(_today.year - 5), last: _today);
    if (d == null || !mounted) return;
    setState(() {
      if (start) {
        _from = d;
        if (_to.isBefore(d)) _to = d;
      } else {
        _to = d;
        if (_from.isAfter(d)) _from = d;
      }
    });
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final error = _error;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final p in _Period.values)
              ChoiceChip(
                key: ValueKey('period-${p.name}'),
                label: Text(p.label),
                selected: _period == p,
                onSelected: (_) => _setPeriod(p),
              ),
            if (_period == _Period.custom) ...[
              OutlinedButton(
                  key: const ValueKey('period-from'),
                  onPressed: () => _pick(start: true),
                  child: Text('Dal ${formatDay(_from)}')),
              OutlinedButton(
                  key: const ValueKey('period-to'),
                  onPressed: () => _pick(start: false),
                  child: Text('al ${formatDay(_to)}')),
            ],
            LocationFilter(
              key: const ValueKey('dashboard-location'),
              locations: widget.locations,
              value: _locationId,
              onChanged: (v) {
                _locationId = v;
                unawaited(_load());
              },
            ),
            IconButton(
                key: const ValueKey('dashboard-refresh'),
                tooltip: 'Aggiorna',
                onPressed: _load,
                icon: const Icon(Icons.refresh)),
          ],
        ),
        const SizedBox(height: 16),
        if (error != null)
          CustomersLoadError(message: error, onRetry: _load)
        else if (d == null)
          const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
        else ...[
          _group('Adesso', [
            ('registered', 'Clienti registrati', '${d.registered}', null),
            ('consented', 'Con consenso marketing', '${d.consented}', null),
          ]),
          _group('Dal ${formatDay(_from)} al ${formatDay(_to)}', [
            ('new', 'Nuovi clienti', '${d.newCustomers}', null),
            ('ordering', 'Clienti che hanno ordinato', '${d.ordering}', null),
            ('recurring', 'Clienti ricorrenti', '${d.recurring}', 'almeno 2 ordini nel periodo'),
            ('repeat-rate', 'Tasso di ripetizione', formatRate(d.repeatRate), 'ricorrenti su chi ha ordinato'),
            ('orders', 'Ordini', '${d.orders}', 'incasso ${formatEuro(d.revenueCents)}'),
            ('avg-ticket', 'Scontrino medio', d.avgTicketCents == null ? '—' : formatEuro(d.avgTicketCents!),
                'consegna compresa'),
            ('orders-per-customer', 'Ordini per cliente', formatDecimal(d.ordersPerCustomer), null),
            ('points-earned', 'Punti fedeltà emessi', '${d.pointsEarned}', null),
            ('points-redeemed', 'Punti fedeltà riscattati', '${d.pointsRedeemed}', null),
          ]),
          const Text('Contano gli ordini dei clienti registrati, esclusi quelli annullati. '
              'Gli account eliminati non compaiono, nemmeno nei periodi passati.'),
          if (_locationId != null)
            const Text('Con una sede scelta si considerano solo i clienti che hanno ordinato lì almeno una volta.'),
        ],
      ],
    );
  }

  Widget _group(String title, List<(String, String, String, String?)> tiles) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: text.titleLarge),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final (id, label, value, note) in tiles)
                SizedBox(
                  key: ValueKey('stat-$id'),
                  width: 220,
                  child: Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(label, style: text.labelLarge),
                          const SizedBox(height: 4),
                          Text(value, style: text.headlineMedium?.copyWith(fontWeight: FontWeight.bold)),
                          // stessa altezza per tutte le caselle, con o senza nota
                          Text(note ?? '', style: text.bodySmall),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
