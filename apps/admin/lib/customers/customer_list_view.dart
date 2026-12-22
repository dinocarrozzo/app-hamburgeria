import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../orders/order_format.dart' show formatEuro;
import '../orders/order_models.dart' show LocationInfo;
import '../promotions/campaign_models.dart' show SegmentPreset;
import 'customer_detail_dialog.dart';
import 'customer_models.dart';
import 'customers_page.dart';
import 'customers_repository.dart';

const customersPageSize = 50;

/// Attesa dopo l'ultimo tasto prima di cercare.
const searchDelay = Duration(milliseconds: 400);

/// Elenco clienti con ricerca, filtri e pagine.
class CustomerListView extends ConsumerStatefulWidget {
  const CustomerListView({super.key, required this.locations, this.initialSegment});

  final List<LocationInfo> locations;
  final SegmentPreset? initialSegment;

  @override
  ConsumerState<CustomerListView> createState() => _CustomerListViewState();
}

class _CustomerListViewState extends ConsumerState<CustomerListView> {
  final _search = TextEditingController();
  Timer? _debounce;
  String? _locationId;
  late SegmentPreset? _segment = widget.initialSegment;
  bool? _consent;
  CustomerSort _sort = CustomerSort.lastOrder;
  int _offset = 0;
  CustomerPage? _page;
  String? _error;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _debounce?.cancel();
    final seq = ++_seq;
    setState(() {
      _page = null;
      _error = null;
    });
    try {
      final p = await ref.read(customersRepositoryProvider).list(
          CustomerFilter(
              search: _search.text.trim(), locationId: _locationId, segment: _segment, consent: _consent, sort: _sort),
          limit: customersPageSize,
          offset: _offset);
      if (mounted && seq == _seq) setState(() => _page = p);
    } catch (e) {
      if (mounted && seq == _seq) setState(() => _error = describeCustomerError(e));
    }
  }

  /// Un filtro cambiato riparte sempre dalla prima pagina.
  void _reload([VoidCallback? change]) {
    change?.call();
    _offset = 0;
    unawaited(_load());
  }

  void _goTo(int offset) {
    _offset = offset;
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    final error = _error;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 320,
              child: TextField(
                key: const ValueKey('customer-search'),
                controller: _search,
                maxLength: 100,
                decoration: const InputDecoration(
                    labelText: 'Cerca per nome, email o telefono', prefixIcon: Icon(Icons.search), counterText: ''),
                onChanged: (_) {
                  _debounce?.cancel();
                  _debounce = Timer(searchDelay, _reload);
                },
                onSubmitted: (_) => _reload(),
              ),
            ),
            LocationFilter(
              key: const ValueKey('customer-location'),
              locations: widget.locations,
              value: _locationId,
              onChanged: (v) => _reload(() => _locationId = v),
            ),
            DropdownButton<SegmentPreset?>(
              key: const ValueKey('customer-segment'),
              value: _segment,
              items: [
                const DropdownMenuItem<SegmentPreset?>(value: null, child: Text('Tutti i segmenti')),
                for (final s in SegmentPreset.values)
                  DropdownMenuItem<SegmentPreset?>(value: s, child: Text(s.label)),
              ],
              onChanged: (v) => _reload(() => _segment = v),
            ),
            DropdownButton<bool?>(
              key: const ValueKey('customer-consent'),
              value: _consent,
              items: const [
                DropdownMenuItem<bool?>(value: null, child: Text('Consenso: tutti')),
                DropdownMenuItem<bool?>(value: true, child: Text('Con consenso')),
                DropdownMenuItem<bool?>(value: false, child: Text('Senza consenso')),
              ],
              onChanged: (v) => _reload(() => _consent = v),
            ),
            DropdownButton<CustomerSort>(
              key: const ValueKey('customer-sort'),
              value: _sort,
              items: [
                for (final s in CustomerSort.values) DropdownMenuItem(value: s, child: Text('Ordina per: ${s.label}')),
              ],
              onChanged: (v) => _reload(() => _sort = v ?? CustomerSort.lastOrder),
            ),
            IconButton(
                key: const ValueKey('customers-refresh'),
                tooltip: 'Aggiorna',
                onPressed: _load,
                icon: const Icon(Icons.refresh)),
          ],
        ),
        const SizedBox(height: 8),
        if (error != null)
          CustomersLoadError(message: error, onRetry: _load)
        else if (page == null)
          const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
        else ...[
          _pager(page),
          for (final c in page.rows) _tile(c),
        ],
      ],
    );
  }

  Widget _pager(CustomerPage page) {
    final last = _offset + page.rows.length;
    return Row(
      children: [
        Text(
            page.total == 0
                ? 'Nessun cliente trovato'
                : page.rows.isEmpty
                    ? 'Nessun cliente in questa pagina (totale ${page.total})'
                    : '${_offset + 1}–$last di ${page.total}',
            key: const ValueKey('customers-count')),
        IconButton(
          key: const ValueKey('customers-prev'),
          tooltip: 'Pagina precedente',
          onPressed:
              _offset == 0 ? null : () => _goTo(_offset > customersPageSize ? _offset - customersPageSize : 0),
          icon: const Icon(Icons.chevron_left),
        ),
        IconButton(
          key: const ValueKey('customers-next'),
          tooltip: 'Pagina successiva',
          onPressed: page.rows.isEmpty || last >= page.total ? null : () => _goTo(_offset + customersPageSize),
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }

  Widget _tile(CustomerRow c) {
    final days = c.daysSinceLastOrder;
    final contacts = [
      if (c.fullName?.trim().isNotEmpty ?? false) ?c.email,
      if (c.phone?.trim().isNotEmpty ?? false) c.phone!,
    ];
    final stats = [
      c.ordersCount == 1 ? '1 ordine' : '${c.ordersCount} ordini',
      if (c.ordersCount > 0) formatEuro(c.totalSpentCents),
      if (days != null) 'ultimo ${daysAgoText(days)}',
      ?c.favoriteLocation,
      '${c.points} punti',
    ];
    return Card(
      key: ValueKey('customer-${c.id}'),
      child: ListTile(
        title: Text(c.displayName),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (contacts.isNotEmpty) Text(contacts.join(' · ')),
            Text(stats.join(' · ')),
            if (c.segments.isNotEmpty) SegmentChips(c.segments),
          ],
        ),
        trailing: Tooltip(
          message: c.consent ? 'Con consenso alle promozioni' : 'Senza consenso alle promozioni',
          child: Icon(c.consent ? Icons.notifications_active : Icons.notifications_off_outlined),
        ),
        onTap: () => CustomerDetailDialog.show(context, c.id, name: c.displayName),
      ),
    );
  }
}
