import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/role_provider.dart';
import '../menu/menu_dialogs.dart' show confirmMenuAction;
import '../orders/order_models.dart' show LocationInfo;
import 'zone_dialog.dart';
import 'zone_models.dart';
import 'zone_repository.dart';

/// Sezione «Zone di consegna» (registrata in `main.dart`). Solo admin: le policy di 0021
/// lasciano scrivere solo all'admin, quindi agli altri profili nessun controllo.
class ZonePage extends ConsumerWidget {
  const ZonePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider).value;
    if (profile == null) return const Center(child: CircularProgressIndicator());
    if (profile.role != AppRole.admin) return const Center(child: Text('Non autorizzato'));
    return ZoneView(key: ValueKey(profile.id));
  }
}

class ZoneView extends ConsumerStatefulWidget {
  const ZoneView({super.key});

  @override
  ConsumerState<ZoneView> createState() => _ZoneViewState();
}

class _ZoneViewState extends ConsumerState<ZoneView> {
  late final ZoneRepository _repo;
  bool _loading = true;
  bool _loadError = false;
  bool _busy = false;
  List<LocationInfo> _locations = const [];
  String? _locationId;
  List<ZoneItem> _zones = const [];

  @override
  void initState() {
    super.initState();
    _repo = ref.read(zoneRepositoryProvider);
    unawaited(_load());
  }

  List<ZoneItem> _sorted(List<ZoneItem> zones) => [...zones]
    ..sort((a, b) {
      final c = a.sortOrder.compareTo(b.sortOrder);
      return c != 0 ? c : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = false;
    });
    try {
      final locations = await _repo.locations();
      final id = locations.any((l) => l.id == _locationId)
          ? _locationId
          : (locations.isEmpty ? null : locations.first.id);
      final zones = id == null ? <ZoneItem>[] : await _repo.list(id);
      if (!mounted) return;
      setState(() {
        _locations = locations;
        _locationId = id;
        _zones = _sorted(zones);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = true;
      });
    }
  }

  Future<void> _reloadList() async {
    final id = _locationId;
    if (id == null) return;
    try {
      final zones = await _repo.list(id);
      if (mounted && id == _locationId) setState(() => _zones = _sorted(zones));
    } catch (_) {
      if (mounted) _snack("Impossibile aggiornare l'elenco. Riprova.");
    }
  }

  Future<void> _selectLocation(String id) async {
    if (id == _locationId || _busy) return;
    setState(() {
      _locationId = id;
      _zones = const [];
    });
    await _reloadList();
  }

  void _snack(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Una scrittura alla volta; poi si ricarica l'elenco (sempre, anche dopo un errore).
  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) _snack(describeZoneError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
      await _reloadList();
    }
  }

  Future<void> _edit([ZoneItem? existing]) async {
    final loc = _locationId;
    if (loc == null) return;
    final item = await ZoneDialog.show(context,
        existing: existing, locationId: loc, canBeFallback: !_zones.any((z) => z.isFallback));
    if (item == null || !mounted) return;
    await _run(() => _repo.save(item));
  }

  Future<void> _delete(ZoneItem z) async {
    final ok = await confirmMenuAction(context,
        title: 'Eliminare la zona "${z.name}"?',
        message: z.isFallback ? 'È la zona «fuori zona» di questa sede.' : null,
        yes: 'Elimina');
    if (!ok || !mounted) return;
    await _run(() => _repo.delete(z.id!));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_loadError) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Impossibile caricare le zone'),
            const SizedBox(height: 8),
            FilledButton(onPressed: _load, child: const Text('Riprova')),
          ],
        ),
      );
    }
    final text = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Zone di consegna',
                  style: text.headlineMedium?.copyWith(fontWeight: FontWeight.bold)),
            ),
            FilledButton.icon(
              key: const ValueKey('add-zone'),
              onPressed: _busy || _locationId == null ? null : () => _edit(),
              icon: const Icon(Icons.add),
              label: const Text('Nuova zona'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_locations.length > 1)
          Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: 320,
              child: InputDecorator(
                decoration: const InputDecoration(labelText: 'Sede'),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    key: const ValueKey('zone-location'),
                    isExpanded: true,
                    value: _locationId,
                    items: [
                      for (final l in _locations)
                        DropdownMenuItem(value: l.id, child: Text(l.name)),
                    ],
                    onChanged: _busy ? null : (v) => v == null ? null : _selectLocation(v),
                  ),
                ),
              ),
            ),
          )
        else if (_locations.isNotEmpty)
          Text('Sede: ${_locations.first.name}'),
        const SizedBox(height: 8),
        if (_zones.isEmpty)
          const Padding(padding: EdgeInsets.all(8), child: Text('Nessuna zona per questa sede')),
        for (final z in _zones) _tile(z),
      ],
    );
  }

  Widget _tile(ZoneItem z) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: ValueKey('zone-${z.id}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(z.name, style: text.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Text('Consegna ${formatZoneMoney(z.feeCents)} · '
                      'ordine minimo ${formatZoneMoney(z.minOrderCents)}'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      if (z.isFallback)
                        Chip(label: const Text('Fuori zona'), backgroundColor: scheme.secondaryContainer),
                      if (!z.active)
                        Chip(label: const Text('Non attiva'), backgroundColor: scheme.tertiaryContainer),
                    ],
                  ),
                ],
              ),
            ),
            Switch(
              key: ValueKey('toggle-zone-${z.id}'),
              value: z.active,
              onChanged: _busy ? null : (v) => _run(() => _repo.save(z.copyWith(active: v))),
            ),
            IconButton(
              key: ValueKey('edit-zone-${z.id}'),
              tooltip: 'Modifica',
              onPressed: _busy ? null : () => _edit(z),
              icon: const Icon(Icons.edit),
            ),
            IconButton(
              key: ValueKey('delete-zone-${z.id}'),
              tooltip: 'Elimina',
              onPressed: _busy ? null : () => _delete(z),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
      ),
    );
  }
}
