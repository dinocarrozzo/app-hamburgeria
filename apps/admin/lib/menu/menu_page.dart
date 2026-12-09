import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/role_provider.dart';
import '../orders/order_models.dart' show LocationInfo;
import 'menu_dialogs.dart';
import 'menu_models.dart';
import 'menu_product_tile.dart';
import 'menu_repository.dart';
import 'product_editor.dart';

/// Sezione "Menu" (registrata in `main.dart`).
class MenuPage extends ConsumerWidget {
  const MenuPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider).value;
    if (profile == null) return const Center(child: CircularProgressIndicator());
    return MenuView(key: ValueKey(profile.id), profile: profile);
  }
}

/// Admin: modifica completa e scelta della sede. Staff: sola lettura del menu della
/// propria sede con il solo interruttore Disponibile/Esaurito.
class MenuView extends ConsumerStatefulWidget {
  const MenuView({super.key, required this.profile});

  final Profile profile;

  @override
  ConsumerState<MenuView> createState() => _MenuViewState();
}

typedef _Key = ({String locationId, String productId});

class _MenuViewState extends ConsumerState<MenuView> {
  late final MenuRepository _repo;
  bool _loading = true;
  bool _loadError = false;
  int _loadSeq = 0;
  List<Category> _categories = const [];
  List<Product> _products = const [];
  List<LocationInfo> _locations = const [];
  Map<_Key, LocationProduct> _entries = const {};
  String? _selectedLocation;

  /// Interruttori in corso, per (sede, prodotto), con il valore ottimistico.
  final Map<_Key, bool> _pendingAvailability = {};
  bool _busy = false;

  bool get _isAdmin => widget.profile.role == AppRole.admin;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(menuRepositoryProvider);
    if (!_isAdmin) _selectedLocation = widget.profile.locationId;
    unawaited(_load());
  }

  Future<void> _load() async {
    final seq = ++_loadSeq;
    try {
      final results = await Future.wait<Object>([
        _repo.categories(),
        _repo.products(),
        _repo.locations(),
        _repo.locationProducts(),
      ]);
      if (!mounted || seq != _loadSeq) return;
      final entries = <_Key, LocationProduct>{
        for (final lp in results[3] as List<LocationProduct>)
          (locationId: lp.locationId, productId: lp.productId): lp,
      };
      setState(() {
        _categories = results[0] as List<Category>;
        _products = results[1] as List<Product>;
        _locations = results[2] as List<LocationInfo>;
        _entries = entries;
        _loading = false;
        _loadError = false;
        if (_isAdmin && !_locations.any((l) => l.id == _selectedLocation)) {
          _selectedLocation = _locations.isEmpty ? null : _locations.first.id;
        }
      });
    } catch (_) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _loading = false;
        _loadError = true;
      });
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Esegue un'azione dell'admin (una per volta), poi ricarica; errori via SnackBar.
  Future<bool> _run(Future<void> Function() action, {bool categoryDeletion = false}) async {
    if (_busy) return false;
    setState(() => _busy = true);
    try {
      await action();
      return true;
    } catch (e) {
      if (mounted) _snack(describeMenuError(e, categoryDeletion: categoryDeletion));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
      await _load();
    }
  }

  // ---- interruttore di disponibilità (staff e admin) ----

  Future<void> _setAvailability(String locationId, Product product, bool value) async {
    final key = (locationId: locationId, productId: product.id);
    if (_pendingAvailability.containsKey(key)) return;
    setState(() => _pendingAvailability[key] = value);
    try {
      await _repo.setAvailability(locationId: locationId, productId: product.id, available: value);
      if (!mounted) return;
      setState(() {
        _pendingAvailability.remove(key);
        final current = _entries[key];
        if (current != null) _entries = {..._entries, key: current.copyWith(available: value)};
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _pendingAvailability.remove(key)); // rollback
      _snack(describeMenuError(e));
    }
  }

  // ---- azioni dell'admin ----

  Future<void> _editCategory([Category? existing]) async {
    final draft = await CategoryDialog.show(context, existing: existing);
    if (draft == null || !mounted) return;
    await _run(() => _repo.saveCategory(draft));
  }

  Future<void> _deleteCategory(Category category) async {
    final ok = await confirmMenuAction(context,
        title: 'Eliminare la categoria "${category.name}"?', yes: 'Elimina');
    if (!ok || !mounted) return;
    await _run(() => _repo.deleteCategory(category.id), categoryDeletion: true);
  }

  Future<void> _openEditor({Product? product, String? categoryId}) async {
    final saved = await Navigator.of(context).push<String>(MaterialPageRoute(
      builder: (_) => ProductEditor(
        product: product,
        categories: _categories,
        initialCategoryId: categoryId,
      ),
    ));
    if (saved != null && mounted) await _load();
  }

  Future<void> _deleteProduct(Product product) async {
    final ok = await confirmMenuAction(context,
        title: 'Eliminare "${product.name}"?',
        message: 'Il prodotto sparisce dal menu di tutte le sedi. Gli ordini già fatti restano.',
        yes: 'Elimina');
    if (!ok || !mounted) return;
    await _run(() => _repo.deleteProduct(product.id));
  }

  Future<void> _assign(String locationId, Product product) =>
      _run(() => _repo.assignToLocation(locationId: locationId, productId: product.id));

  Future<void> _remove(String locationId, Product product) async {
    final ok = await confirmMenuAction(context,
        title: 'Togliere "${product.name}" da ${_locationName(locationId)}?', yes: 'Togli');
    if (!ok || !mounted) return;
    await _run(() => _repo.removeFromLocation(locationId: locationId, productId: product.id));
  }

  Future<bool> _savePrice(String locationId, Product product, int? cents) => _run(() =>
      _repo.setLocationPrice(locationId: locationId, productId: product.id, priceOverrideCents: cents));

  // ---- vista ----

  String _locationName(String? id) =>
      _locations.where((l) => l.id == id).map((l) => l.name).firstOrNull ?? 'Sede';

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_loadError) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Impossibile caricare il menu', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () {
                setState(() => _loading = true);
                unawaited(_load());
              },
              child: const Text('Riprova'),
            ),
          ],
        ),
      );
    }
    final locationId = _selectedLocation;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        _header(context),
        const SizedBox(height: 12),
        if (locationId == null)
          const Text('Nessuna sede configurata')
        else
          for (final category in _categories) ..._categorySection(context, category, locationId),
      ],
    );
  }

  Widget _header(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final title = text.headlineMedium?.copyWith(fontWeight: FontWeight.bold);
    if (!_isAdmin) return Text('Menu — ${_locationName(_selectedLocation)}', style: title);
    return Wrap(
      spacing: 24,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('Menu', style: title),
        DropdownButton<String>(
          key: const ValueKey('menu-location'),
          value: _selectedLocation,
          style: text.titleMedium,
          itemHeight: 56,
          onChanged: (id) => setState(() => _selectedLocation = id),
          items: [
            for (final l in _locations) DropdownMenuItem<String>(value: l.id, child: Text(l.name)),
          ],
        ),
        FilledButton.tonalIcon(
          onPressed: _busy ? null : () => _editCategory(),
          icon: const Icon(Icons.create_new_folder),
          label: const Text('Nuova categoria'),
        ),
        FilledButton.icon(
          onPressed: _busy || _categories.isEmpty ? null : () => _openEditor(),
          icon: const Icon(Icons.add),
          label: const Text('Nuovo prodotto'),
        ),
      ],
    );
  }

  List<Widget> _categorySection(BuildContext context, Category category, String locationId) {
    final all = _products.where((p) => p.categoryId == category.id);
    // Lo staff vede solo i prodotti della propria sede; l'admin anche quelli da aggiungere.
    final products = _isAdmin
        ? all.toList()
        : all.where((p) => _entries.containsKey((locationId: locationId, productId: p.id))).toList();
    if (!_isAdmin && products.isEmpty) return const [];
    final text = Theme.of(context).textTheme;
    return [
      Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(category.name,
                  style: text.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
            ),
            if (_isAdmin) ...[
              IconButton(
                key: ValueKey('edit-category-${category.id}'),
                tooltip: 'Modifica categoria',
                onPressed: _busy ? null : () => _editCategory(category),
                icon: const Icon(Icons.edit),
              ),
              IconButton(
                key: ValueKey('delete-category-${category.id}'),
                tooltip: 'Elimina categoria',
                onPressed: _busy ? null : () => _deleteCategory(category),
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ],
        ),
      ),
      if (products.isEmpty) const Text('Nessun prodotto'),
      for (final p in products) _tile(p, locationId),
    ];
  }

  Widget _tile(Product p, String locationId) {
    final key = (locationId: locationId, productId: p.id);
    final entry = _entries[key];
    final pending = _pendingAvailability.containsKey(key);
    return MenuProductTile(
      product: p,
      locationId: locationId,
      entry: entry,
      isAdmin: _isAdmin,
      available: _pendingAvailability[key] ?? entry?.available ?? false,
      pending: pending,
      onAvailabilityChanged: (v) => _setAvailability(locationId, p, v),
      onEdit: !_isAdmin || _busy ? null : () => _openEditor(product: p),
      onDelete: !_isAdmin || _busy ? null : () => _deleteProduct(p),
      onAssign: !_isAdmin || _busy ? null : () => _assign(locationId, p),
      onRemove: !_isAdmin || _busy ? null : () => _remove(locationId, p),
      onSavePrice: _isAdmin ? (cents) => _savePrice(locationId, p, cents) : null,
      busy: _busy,
    );
  }
}
