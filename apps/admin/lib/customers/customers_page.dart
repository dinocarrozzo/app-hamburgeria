import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/role_provider.dart';
import '../orders/order_models.dart' show LocationInfo;
import '../promotions/campaign_models.dart' show SegmentPreset;
import 'customer_dashboard_view.dart';
import 'customer_list_view.dart';
import 'customer_segments_view.dart';
import 'customers_repository.dart';

/// Sezione «Clienti» (registrata in `main.dart`). Solo admin: contiene dati personali e per gli
/// altri profili non si legge nulla.
class CustomersPage extends ConsumerWidget {
  const CustomersPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider).value;
    if (profile == null) return const Center(child: CircularProgressIndicator());
    if (profile.role != AppRole.admin) return const Center(child: Text('Non autorizzato'));
    return CustomersView(key: ValueKey(profile.id));
  }
}

enum _Tab {
  dashboard('Cruscotto'),
  list('Elenco clienti'),
  segments('Segmenti');

  const _Tab(this.label);
  final String label;
}

class CustomersView extends ConsumerStatefulWidget {
  const CustomersView({super.key});

  @override
  ConsumerState<CustomersView> createState() => _CustomersViewState();
}

class _CustomersViewState extends ConsumerState<CustomersView> {
  _Tab _tab = _Tab.dashboard;

  /// Le schede già aperte restano montate (filtri e pagina non si perdono).
  final Set<_Tab> _visited = {_Tab.dashboard};

  /// Sedi per i filtri: senza (lettura fallita) i filtri restano su «Tutte le sedi».
  List<LocationInfo> _locations = const [];

  /// Segmento da cui aprire l'elenco; [_listVersion] ricrea l'elenco a ogni scelta.
  SegmentPreset? _listSegment;
  int _listVersion = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadLocations());
  }

  Future<void> _loadLocations() async {
    try {
      final l = await ref.read(customersRepositoryProvider).locations();
      if (mounted) setState(() => _locations = l);
    } catch (_) {}
  }

  void _open(_Tab tab) => setState(() {
        _tab = tab;
        _visited.add(tab);
      });

  void _openSegment(SegmentPreset preset) {
    _listSegment = preset;
    _listVersion++;
    _open(_Tab.list);
  }

  Widget _view(_Tab tab) => switch (tab) {
        _Tab.dashboard => CustomerDashboardView(locations: _locations),
        _Tab.list => CustomerListView(
            key: ValueKey(_listVersion), locations: _locations, initialSegment: _listSegment),
        _Tab.segments => CustomerSegmentsView(onOpen: _openSegment),
      };

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Wrap(
              spacing: 24,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Clienti',
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold)),
                SegmentedButton<_Tab>(
                  key: const ValueKey('customers-tabs'),
                  segments: [for (final t in _Tab.values) ButtonSegment(value: t, label: Text(t.label))],
                  selected: {_tab},
                  onSelectionChanged: (s) => _open(s.single),
                ),
              ],
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: _tab.index,
              children: [for (final t in _Tab.values) _visited.contains(t) ? _view(t) : const SizedBox.shrink()],
            ),
          ),
        ],
      );
}

/// Menu «Sede» dei filtri (null = tutte).
class LocationFilter extends StatelessWidget {
  const LocationFilter({super.key, required this.locations, required this.value, required this.onChanged});

  final List<LocationInfo> locations;
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButton<String?>(
        value: value,
        items: [
          const DropdownMenuItem<String?>(value: null, child: Text('Tutte le sedi')),
          for (final l in locations) DropdownMenuItem<String?>(value: l.id, child: Text(l.name)),
        ],
        onChanged: onChanged,
      );
}

/// Errore di caricamento con «Riprova».
class CustomersLoadError extends StatelessWidget {
  const CustomersLoadError({super.key, required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(message),
            const SizedBox(height: 8),
            FilledButton(onPressed: onRetry, child: const Text('Riprova')),
          ],
        ),
      );
}
