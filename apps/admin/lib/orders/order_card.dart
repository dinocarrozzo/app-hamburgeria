import 'package:material_ui/material_ui.dart';

import 'order_format.dart';
import 'order_models.dart';

/// Azioni disponibili sulla carta; quelle di stato portano lo stato di arrivo.
enum OrderAction {
  accept('Accetta'),
  reject('Rifiuta'),
  toPreparation('In preparazione', OrderStatus.inPreparazione),
  toReady('Pronto', OrderStatus.pronto),
  toDelivery('In consegna', OrderStatus.inConsegna),
  complete('Completato', OrderStatus.completato),
  changeTime('Modifica orario'),
  cancel('Annulla');

  const OrderAction(this.label, [this.target]);

  final String label;

  /// Stato inviato con `set_order_status`, null per le azioni con dialogo.
  final OrderStatus? target;
}

/// Esattamente la macchina a stati del server (0004): `nuovo` si accetta o si
/// rifiuta; poi in_preparazione → pronto → (in_consegna solo per la consegna)
/// → completato; il ritiro si completa da `pronto`. L'orario si modifica solo in
/// accettato/in_preparazione/pronto; ogni stato non finale si può annullare
/// (per `nuovo` l'annullamento è "Rifiuta").
List<OrderAction> actionsFor(Order o) => switch (o.status) {
      OrderStatus.nuovo => const [OrderAction.accept, OrderAction.reject],
      OrderStatus.accettato => const [
          OrderAction.toPreparation,
          OrderAction.changeTime,
          OrderAction.cancel,
        ],
      OrderStatus.inPreparazione => const [
          OrderAction.toReady,
          OrderAction.changeTime,
          OrderAction.cancel,
        ],
      OrderStatus.pronto => [
          o.type == OrderType.delivery ? OrderAction.toDelivery : OrderAction.complete,
          OrderAction.changeTime,
          OrderAction.cancel,
        ],
      OrderStatus.inConsegna => const [OrderAction.complete, OrderAction.cancel],
      OrderStatus.completato || OrderStatus.annullato => const [],
    };

const _primary = {
  OrderAction.accept,
  OrderAction.toPreparation,
  OrderAction.toReady,
  OrderAction.toDelivery,
  OrderAction.complete,
};

class OrderCard extends StatelessWidget {
  const OrderCard({
    super.key,
    required this.order,
    required this.now,
    required this.onAction,
    this.locationName,
    this.busy = false,
    this.highlighted = false,
  });

  final Order order;
  final DateTime now;

  /// Mostrato solo all'admin (lo staff vede una sola sede).
  final String? locationName;

  /// Chiamata in corso o in attesa dello stato aggiornato: pulsanti disabilitati.
  final bool busy;

  /// Ordine aperto da una notifica.
  final bool highlighted;
  final void Function(OrderAction action) onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = theme.textTheme;
    final isNew = order.status == OrderStatus.nuovo;
    final body = text.titleMedium?.copyWith(fontSize: 18);
    final actions = actionsFor(order);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      margin: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: isNew ? scheme.primaryContainer.withValues(alpha: 0.35) : scheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: highlighted ? scheme.tertiary : (isNew ? scheme.primary : scheme.outlineVariant),
          width: highlighted ? 5 : (isNew ? 2 : 1),
        ),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: isNew ? scheme.primary : scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(statusBadge(order.status),
                    style: text.labelLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: isNew ? scheme.onPrimary : scheme.onSecondaryContainer,
                    )),
              ),
              if (order.placedOutsideHours)
                Container(
                  key: const Key('outside-hours-badge'),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: scheme.tertiaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text('Prenotato fuori orario',
                      style: text.labelLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: scheme.onTertiaryContainer,
                      )),
                ),
              Text(typeLabel(order.type),
                  style: text.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
              if (locationName != null)
                Text(locationName!, style: text.titleMedium?.copyWith(color: scheme.secondary)),
              Text('Ricevuto ${formatWhen(order.createdAt, now)}', style: text.bodyMedium),
            ],
          ),
          const SizedBox(height: 8),
          Text(timeLine(order, now),
              style: text.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: isAwaitingTime(order) ? scheme.error : scheme.onSurface,
              )),
          const Divider(height: 24),
          for (final item in order.items) ...[
            Text(itemTitle(item), style: text.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
            if (removedText(item) case final senza?)
              Padding(
                padding: const EdgeInsets.only(left: 16, top: 2),
                child: Text(senza,
                    style: text.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w900, color: scheme.error)),
              ),
            if (addonsText(item) case final con?)
              Padding(
                padding: const EdgeInsets.only(left: 16, top: 2),
                child: Text(con, style: body),
              ),
            const SizedBox(height: 6),
          ],
          const Divider(height: 24),
          if (order.phone case final phone?) Text('Tel: $phone', style: body),
          if (order.email case final email?) Text('Email: $email', style: body),
          if (order.type == OrderType.delivery)
            if (order.address case final address?) Text('Indirizzo: $address', style: body),
          if (order.note case final note?)
            Text('Nota: $note', style: body?.copyWith(fontStyle: FontStyle.italic)),
          const SizedBox(height: 8),
          Text(paymentLine(order),
              style: text.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [for (final a in actions) _button(a)],
            ),
          ],
        ],
      ),
    );
  }

  Widget _button(OrderAction a) {
    final onPressed = busy ? null : () => onAction(a);
    const size = Size(120, 56);
    const textStyle = TextStyle(fontSize: 18, fontWeight: FontWeight.w600);
    final label = Text(a.label);
    if (_primary.contains(a)) {
      return FilledButton(
        style: FilledButton.styleFrom(minimumSize: size, textStyle: textStyle),
        onPressed: onPressed,
        child: label,
      );
    }
    return OutlinedButton(
      style: OutlinedButton.styleFrom(minimumSize: size, textStyle: textStyle),
      onPressed: onPressed,
      child: label,
    );
  }
}
