import 'package:material_ui/material_ui.dart';

import '../core/money.dart';
import '../core/rome_time.dart';
import 'available_models.dart';
import 'delivery_labels.dart';
import 'my_delivery_models.dart';

/// Altezza minima di una scheda toccabile (accessibilità: ben oltre i 48 dp).
const cardMinHeight = 80.0;

/// Scheda di una consegna libera: nome, via, orario, voci e totale, da quanto è pronta.
/// **Nessun telefono, nota o distanza** (il modello non li ha).
class AvailableCard extends StatelessWidget {
  const AvailableCard({super.key, required this.delivery, required this.now, required this.onTap, this.enabled = true});

  final AvailableDelivery delivery;
  final DateTime now;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final d = delivery;
    final ready = readyLabel(d.readyAt, now);
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: availableSpeech(d, now),
      hint: 'Tocca per prenderla',
      onTap: enabled ? onTap : null,
      child: ExcludeSemantics(
        child: Card(
          key: Key('available-${d.id}'),
          child: InkWell(
            onTap: enabled ? onTap : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: cardMinHeight),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      d.customerName.isEmpty ? 'Cliente' : d.customerName,
                      style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 2),
                    Text(d.address, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 6),
                    Text(dueLabel(d.dueAt), style: theme.textTheme.bodyLarge),
                    Text(itemsAndTotal(d.itemsCount, d.totalCents), style: theme.textTheme.bodyLarge),
                    if (ready != null) Text(ready, style: theme.textTheme.bodyLarge),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Scheda di una delle mie consegne (in corso o conclusa).
class MineCard extends StatelessWidget {
  const MineCard({super.key, required this.delivery, required this.onTap, this.next = false, this.selected = false});

  final MyDelivery delivery;
  final VoidCallback onTap;

  /// La consegna «prossima» tra più consegne in corso.
  final bool next;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final d = delivery;
    final theme = Theme.of(context);
    final status = statusLabel(d);
    final extra = d.status == DeliveryStatus.completato
        ? '$status · ${paidWithLabel(d.paidWith)}${d.deliveredAt == null ? '' : ' alle ${formatRomeHm(d.deliveredAt!)}'}'
        : status;
    final speech = [
      d.customerName,
      d.address,
      if (next) 'È la prossima',
      extra,
      'Totale ${euroSpeech(d.totalCents)}',
    ].join('. ');
    return Semantics(
      container: true,
      button: true,
      label: speech,
      hint: 'Tocca per aprire',
      onTap: onTap,
      child: ExcludeSemantics(
        child: Card(
          key: Key('mine-${d.id}'),
          color: selected ? theme.colorScheme.secondaryContainer : null,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: cardMinHeight),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (next)
                      Text(
                        'Prossima',
                        key: Key('next-${d.id}'),
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    Text(
                      d.customerName.isEmpty ? 'Cliente' : d.customerName,
                      style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    Text(d.address, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text('$extra · ${formatEuro(d.totalCents)}', style: theme.textTheme.bodyLarge),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
