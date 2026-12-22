import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../promotions/campaign_models.dart' show SegmentPreset;
import 'customer_models.dart';
import 'customers_page.dart';
import 'customers_repository.dart';

/// Segmenti predefiniti con regola e numerosità; il tocco apre l'elenco filtrato.
class CustomerSegmentsView extends ConsumerStatefulWidget {
  const CustomerSegmentsView({super.key, required this.onOpen});

  final ValueChanged<SegmentPreset> onOpen;

  @override
  ConsumerState<CustomerSegmentsView> createState() => _CustomerSegmentsViewState();
}

class _CustomerSegmentsViewState extends ConsumerState<CustomerSegmentsView> {
  List<SegmentCount>? _items;
  String? _error;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final seq = ++_seq;
    setState(() {
      _items = null;
      _error = null;
    });
    try {
      final s = await ref.read(customersRepositoryProvider).segments();
      if (mounted && seq == _seq) setState(() => _items = s);
    } catch (e) {
      if (mounted && seq == _seq) setState(() => _error = describeCustomerError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final error = _error;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('Gruppi calcolati in automatico; un cliente può stare in più gruppi. Per scrivere a un '
                  'gruppo crea una promozione e sceglilo come destinatario: arriva solo a chi ha dato il consenso.'),
            ),
            IconButton(
                key: const ValueKey('segments-refresh'),
                tooltip: 'Aggiorna',
                onPressed: _load,
                icon: const Icon(Icons.refresh)),
          ],
        ),
        const SizedBox(height: 8),
        if (error != null)
          CustomersLoadError(message: error, onRetry: _load)
        else if (items == null)
          const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
        else
          for (final s in items)
            Card(
              key: ValueKey('segment-${s.preset.db}'),
              child: ListTile(
                title: Text(s.preset.label),
                subtitle: Text(s.rule),
                trailing: Text('${s.total} ${s.total == 1 ? 'cliente' : 'clienti'}\n${s.consented} con consenso',
                    textAlign: TextAlign.end),
                onTap: () => widget.onOpen(s.preset),
              ),
            ),
      ],
    );
  }
}
