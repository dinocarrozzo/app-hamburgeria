import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'available_models.dart';
import 'deliveries_controllers.dart';
import 'delivery_labels.dart';

/// Pannello «Prendi questa consegna?» (primo di due passi: il tocco sulla scheda non prende nulla).
/// Chiude con `true` se la consegna è stata presa. Pulsante bloccato in volo; la guardia contro il
/// doppio tocco sta anche in [DeliveryActions].
Future<bool?> showClaimSheet(BuildContext context, AvailableDelivery delivery) => showModalBottomSheet<bool>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => ClaimSheet(delivery: delivery),
);

class ClaimSheet extends ConsumerStatefulWidget {
  const ClaimSheet({super.key, required this.delivery});

  final AvailableDelivery delivery;

  @override
  ConsumerState<ClaimSheet> createState() => _ClaimSheetState();
}

class _ClaimSheetState extends ConsumerState<ClaimSheet> {
  bool _busy = false;
  String? _error;
  bool _retry = true;

  Future<void> _claim() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final outcome = await ref.read(deliveryActionsProvider.notifier).claim(widget.delivery);
    if (!mounted) return;
    if (outcome == null) {
      // un'altra azione è già in corso: nessuna chiamata, i pulsanti tornano attivi (m-3)
      setState(() => _busy = false);
      return;
    }
    if (outcome.success) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _error = outcome.message;
      _retry = outcome.retryable;
    });
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.delivery;
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Prendi questa consegna?', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 12),
            Text(
              d.customerName.isEmpty ? 'Cliente' : d.customerName,
              key: const Key('claim-name'),
              style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
            ),
            Text(d.address, key: const Key('claim-address'), style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text('${dueLabel(d.dueAt)} · ${itemsAndTotal(d.itemsCount, d.totalCents)}'),
            const SizedBox(height: 16),
            if (_error != null) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  key: const Key('claim-error'),
                  style: TextStyle(color: theme.colorScheme.error, fontSize: 16),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (_error == null || _retry)
              SizedBox(
                height: 64,
                child: FilledButton(
                  key: const Key('claim-confirm'),
                  onPressed: _busy ? null : _claim,
                  child: Text(
                    _busy ? 'Sto prendendo…' : (_error == null ? 'Prendi' : 'Riprova'),
                    style: const TextStyle(fontSize: 20),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            SizedBox(
              height: 56,
              child: OutlinedButton(
                key: const Key('claim-cancel'),
                onPressed: _busy ? null : () => Navigator.of(context).pop(false),
                child: Text(_error != null && !_retry ? 'Chiudi' : 'Annulla'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
