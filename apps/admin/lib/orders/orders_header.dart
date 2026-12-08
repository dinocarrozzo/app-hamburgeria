import 'package:material_ui/material_ui.dart';

import 'order_format.dart';
import 'order_models.dart';

/// Intestazione della pagina ordini: interruttori "Ordini aperti", filtro sede
/// (solo admin), chip dei gruppi e avviso di errore di aggiornamento.
class OrdersHeader extends StatelessWidget {
  const OrdersHeader({
    super.key,
    required this.isAdmin,
    required this.locations,
    required this.locationFilter,
    required this.onLocationFilter,
    required this.groups,
    required this.onGroupToggled,
    required this.manageable,
    required this.enabledOf,
    required this.isPending,
    required this.onEnabledChanged,
    required this.streamError,
  });

  final bool isAdmin;
  final List<LocationInfo> locations;
  final String? locationFilter;
  final ValueChanged<String?> onLocationFilter;
  final Set<OrderGroup> groups;
  final ValueChanged<OrderGroup> onGroupToggled;

  /// Sedi con interruttore: solo quelle con `ordersSupported` (già filtrate).
  final List<LocationInfo> manageable;
  final bool Function(LocationInfo) enabledOf;
  final bool Function(LocationInfo) isPending;
  final void Function(LocationInfo, bool) onEnabledChanged;
  final bool streamError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 24,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Ordini', style: text.headlineMedium?.copyWith(fontWeight: FontWeight.bold)),
              for (final l in manageable)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(isAdmin ? 'Ordini aperti — ${l.name}' : 'Ordini aperti',
                        style: text.titleMedium),
                    const SizedBox(width: 8),
                    Switch(
                      key: ValueKey('orders-open-${l.id}'),
                      value: enabledOf(l),
                      onChanged: isPending(l) ? null : (v) => onEnabledChanged(l, v),
                    ),
                  ],
                ),
              if (isAdmin)
                DropdownButton<String?>(
                  value: locationFilter,
                  style: text.titleMedium,
                  itemHeight: 56,
                  onChanged: onLocationFilter,
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('Tutte le sedi')),
                    for (final l in locations)
                      DropdownMenuItem<String?>(value: l.id, child: Text(l.name)),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              for (final g in OrderGroup.values)
                FilterChip(
                  label: Text(g.label, style: const TextStyle(fontSize: 18)),
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  selected: groups.contains(g),
                  onSelected: (_) => onGroupToggled(g),
                ),
            ],
          ),
          if (streamError)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Impossibile aggiornare gli ordini: nuovo tentativo in corso',
                  style: text.titleMedium?.copyWith(color: theme.colorScheme.error)),
            ),
        ],
      ),
    );
  }
}
