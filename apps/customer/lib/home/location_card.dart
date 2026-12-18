import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/opening_hours.dart';
import '../core/rome_time.dart';
import '../menu/location_status.dart';
import '../menu/menu_models.dart';

/// Riquadro della sede: indirizzo, aperto/chiuso (ora di Roma, aggiornato ogni minuto),
/// stato degli ordini a parole, orari e pulsante verso il menu.
class LocationCard extends ConsumerStatefulWidget {
  const LocationCard({super.key, required this.location});

  final Location location;

  @override
  ConsumerState<LocationCard> createState() => _LocationCardState();
}

class _LocationCardState extends ConsumerState<LocationCard> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.location;
    final now = ref.watch(clockProvider)();
    final status = locationStatus(l, now);
    final theme = Theme.of(context);
    final badge = status.orderingBadge;
    return Card(
      key: const Key('location-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l.name, style: theme.textTheme.titleLarge),
            if (l.address != null && l.address!.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(l.address!, style: theme.textTheme.bodyMedium),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _StatusChip(
                  key: const Key('open-status'),
                  icon: status.open ? Icons.storefront : Icons.schedule,
                  text: status.openLine,
                ),
                if (badge != null)
                  _StatusChip(key: const Key('ordering-badge'), icon: Icons.info_outline, text: badge),
              ],
            ),
            if (status.orderingNotice != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(status.orderingNotice!, style: theme.textTheme.bodyMedium),
              ),
            const SizedBox(height: 4),
            _HoursTile(location: l),
            const SizedBox(height: 8),
            FilledButton.icon(
              key: const Key('home-menu'),
              onPressed: () => context.go('/menu?location=${l.id}'),
              icon: const Icon(Icons.restaurant_menu),
              label: Text(status.canOrder ? 'Ordina a ${l.name}' : 'Guarda il menu'),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({super.key, required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(child: Icon(icon, size: 18, color: scheme.onSecondaryContainer)),
            const SizedBox(width: 6),
            Flexible(child: Text(text, style: TextStyle(color: scheme.onSecondaryContainer))),
          ],
        ),
      ),
    );
  }
}

/// Orari di apertura e, se diversi, delle consegne (orario di arrivo, 0021).
class _HoursTile extends StatelessWidget {
  const _HoursTile({required this.location});

  final Location location;

  @override
  Widget build(BuildContext context) {
    final opening = weeklySchedule(location.openingHours);
    final delivery = location.ordersSupported ? weeklySchedule(location.deliveryHours) : null;
    return ExpansionTile(
      key: const Key('hours-tile'),
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 8),
      title: const Text('Orari'),
      children: [
        if (opening == null)
          const Align(alignment: Alignment.centerLeft, child: Text('Orari non disponibili'))
        else
          _ScheduleTable(schedule: opening),
        if (delivery != null) ...[
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: Text('Consegne a domicilio', style: Theme.of(context).textTheme.titleSmall),
          ),
          const SizedBox(height: 4),
          _ScheduleTable(schedule: delivery),
        ],
      ],
    );
  }
}

class _ScheduleTable extends StatelessWidget {
  const _ScheduleTable({required this.schedule});

  final List<(String, List<String>)> schedule;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (day, ranges) in schedule)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 12,
                children: [
                  Text(day[0].toUpperCase() + day.substring(1)),
                  Text(ranges.isEmpty ? 'Chiuso' : ranges.join(', ')),
                ],
              ),
            ),
        ],
      );
}
