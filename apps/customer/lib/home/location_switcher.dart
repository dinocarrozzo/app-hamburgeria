import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../menu/menu_models.dart';
import '../menu/menu_providers.dart';

/// Scelta della sede (piano C2): una pastiglia per sede; la scelta si ricorda sul telefono.
class LocationSwitcher extends ConsumerWidget {
  const LocationSwitcher({super.key, required this.locations, required this.currentId, this.onSelected});

  final List<Location> locations;
  final String? currentId;

  /// Chiamata dopo aver salvato la scelta (il menu cambia anche l'indirizzo della pagina).
  final ValueChanged<String>? onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (locations.length < 2) return const SizedBox.shrink();
    return Semantics(
      container: true,
      label: 'Scegli la sede',
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final l in locations)
            ChoiceChip(
              key: Key('location-${l.id}'),
              label: Text(l.name),
              selected: l.id == currentId,
              onSelected: (_) async {
                await ref.read(selectedLocationIdProvider.notifier).select(l.id);
                onSelected?.call(l.id);
              },
            ),
        ],
      ),
    );
  }
}
