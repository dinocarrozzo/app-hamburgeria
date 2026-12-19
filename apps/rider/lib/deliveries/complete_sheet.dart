import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/money.dart';
import 'deliveries_controllers.dart';
import 'my_delivery_models.dart';

/// Esito della scheda «Consegnata», per chi l'ha aperta.
class CompleteResult {
  const CompleteResult({required this.done, this.message});

  /// La consegna non è più in corso (registrata, o annullata/riassegnata/chiusa dal locale):
  /// si torna all'elenco.
  final bool done;
  final String? message;
}

/// Scheda «Consegnata» (piano D8): totale da incassare, **Contanti** / **POS** senza nulla di
/// preselezionato, poi conferma. Nessun importo da scrivere: il server usa il totale dell'ordine.
Future<CompleteResult?> showCompleteSheet(BuildContext context, MyDelivery delivery) =>
    showModalBottomSheet<CompleteResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => CompleteSheet(delivery: delivery),
    );

class CompleteSheet extends ConsumerStatefulWidget {
  const CompleteSheet({super.key, required this.delivery});

  final MyDelivery delivery;

  @override
  ConsumerState<CompleteSheet> createState() => _CompleteSheetState();
}

class _CompleteSheetState extends ConsumerState<CompleteSheet> {
  /// `cash` / `pos`; null finché il rider non sceglie (nessuna preselezione).
  String? _paid;
  bool _busy = false;
  String? _error;
  bool _retry = true;

  Future<void> _confirm() async {
    final paid = _paid;
    if (_busy || paid == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final outcome = await ref.read(deliveryActionsProvider.notifier).complete(widget.delivery, paid);
    if (!mounted || outcome == null) return;
    if (outcome.success || outcome.gone) {
      Navigator.of(context).pop(CompleteResult(done: true, message: outcome.message));
      return;
    }
    setState(() {
      _busy = false;
      _error = outcome.message;
      _retry = outcome.retryable;
    });
  }

  Widget _choice(String value, String label, IconData icon) {
    final selected = _paid == value;
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Semantics(
        selected: selected,
        button: true,
        child: SizedBox(
          height: 88,
          child: OutlinedButton.icon(
            key: Key('complete-$value'),
            style: OutlinedButton.styleFrom(
              backgroundColor: selected ? scheme.primaryContainer : null,
              foregroundColor: selected ? scheme.onPrimaryContainer : null,
              side: BorderSide(color: selected ? scheme.primary : scheme.outline, width: selected ? 3 : 1),
            ),
            onPressed: _busy ? null : () => setState(() => _paid = value),
            icon: Icon(selected ? Icons.check_circle : icon, size: 28),
            label: Text(label, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.delivery;
    final theme = Theme.of(context);
    final paidLabel = switch (_paid) {
      'cash' => 'in contanti',
      'pos' => 'con il POS',
      _ => null,
    };
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Consegnata?', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text(d.customerName.isEmpty ? 'Cliente' : d.customerName, style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            Semantics(
              label: 'Da incassare ${euroSpeech(d.totalCents)}',
              child: ExcludeSemantics(
                child: Text(
                  'Da incassare ${formatEuro(d.totalCents)}',
                  key: const Key('complete-total'),
                  style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text('Come ha pagato il cliente?', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Row(
              children: [
                _choice('cash', 'Contanti', Icons.payments_outlined),
                const SizedBox(width: 12),
                _choice('pos', 'POS', Icons.credit_card),
              ],
            ),
            const SizedBox(height: 16),
            if (_error != null) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  key: const Key('complete-error'),
                  style: TextStyle(color: theme.colorScheme.error, fontSize: 16),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (_error == null || _retry)
              SizedBox(
                height: 64,
                child: FilledButton(
                  key: const Key('complete-confirm'),
                  onPressed: _busy || _paid == null ? null : _confirm,
                  child: Text(
                    _busy
                        ? 'Registro…'
                        : paidLabel == null
                        ? 'Scegli contanti o POS'
                        : (_error == null ? 'Conferma: pagato $paidLabel' : 'Riprova'),
                    style: const TextStyle(fontSize: 18),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            const SizedBox(height: 8),
            SizedBox(
              height: 56,
              child: OutlinedButton(
                key: const Key('complete-cancel'),
                onPressed: _busy ? null : () => Navigator.of(context).pop(const CompleteResult(done: false)),
                child: Text(_error != null && !_retry ? 'Chiudi' : 'Annulla'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
