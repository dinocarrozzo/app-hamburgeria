import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../orders/order_format.dart' show formatEuro, typeLabel;
import '../promotions/campaign_models.dart' show SegmentPreset;
import 'customer_models.dart';
import 'customers_page.dart' show CustomersLoadError;
import 'customers_repository.dart';

/// Etichette dei segmenti di un cliente.
class SegmentChips extends StatelessWidget {
  const SegmentChips(this.segments, {super.key});

  final List<SegmentPreset> segments;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final s in segments) Chip(label: Text(s.label), visualDensity: VisualDensity.compact),
        ],
      );
}

/// Scheda di un cliente (letta all'apertura).
class CustomerDetailDialog extends ConsumerStatefulWidget {
  const CustomerDetailDialog({super.key, required this.id, required this.name});

  final String id;
  final String name;

  static Future<void> show(BuildContext context, String id, {required String name}) =>
      showDialog<void>(context: context, builder: (_) => CustomerDetailDialog(id: id, name: name));

  @override
  ConsumerState<CustomerDetailDialog> createState() => _CustomerDetailDialogState();
}

class _CustomerDetailDialogState extends ConsumerState<CustomerDetailDialog> {
  CustomerDetail? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final d = await ref.read(customersRepositoryProvider).detail(widget.id);
      if (mounted) setState(() => _data = d);
    } catch (e) {
      if (mounted) setState(() => _error = describeCustomerError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final error = _error;
    return AlertDialog(
      title: Text(d?.displayName ?? widget.name),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: error != null
              ? CustomersLoadError(message: error, onRetry: _load)
              : d == null
                  ? const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
                  : _content(d),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Chiudi'))],
    );
  }

  String _consent(CustomerDetail d) {
    final at = d.consentAt;
    if (d.consent) return at == null ? 'Sì' : 'Sì, dal ${formatDay(at)}';
    return at == null ? 'No' : 'No, ritirato il ${formatDay(at)}';
  }

  Widget _content(CustomerDetail d) {
    final last = d.lastOrderAt;
    final type = d.favoriteType;
    final avg = d.avgTicketCents;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (d.segments.isNotEmpty) ...[SegmentChips(d.segments), const SizedBox(height: 8)],
        _row('Email', d.email),
        _row('Telefono', d.phone),
        if (d.registeredAt case final t?) _row('Registrato il', formatDay(t)),
        _row('Consenso alle promozioni', _consent(d)),
        _row('Punti fedeltà', '${d.points}'),
        const Divider(),
        if (d.ordersCount == 0)
          const Text('Non ha ancora ordinato')
        else ...[
          _row('Ordini totali', '${d.ordersCount}'),
          _row('Spesa totale', formatEuro(d.totalSpentCents)),
          if (avg != null) _row('Scontrino medio', formatEuro(avg)),
          if (d.firstOrderAt case final t?) _row('Primo ordine', formatDay(t)),
          if (last != null) _row('Ultimo ordine', '${formatDay(last)} (${daysAgoText(d.daysSinceLastOrder ?? 0)})'),
          _row('Sede preferita', d.favoriteLocation),
          if (type != null)
            _row('Preferisce', '${typeLabel(type)} (${d.deliveryCount} consegne, ${d.pickupCount} asporti)'),
          _row('Categorie più ordinate', _items(d.topCategories)),
          _row('Prodotti più ordinati', _items(d.topProducts)),
        ],
      ],
    );
  }

  String _items(List<TopItem> items) =>
      items.isEmpty ? '—' : [for (final i in items) '${i.name} (${i.quantity})'].join(', ');

  Widget _row(String label, String? value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 200, child: Text(label, style: Theme.of(context).textTheme.labelLarge)),
            Expanded(child: SelectableText(value == null || value.trim().isEmpty ? '—' : value)),
          ],
        ),
      );
}
