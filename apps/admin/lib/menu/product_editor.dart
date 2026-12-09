import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'menu_models.dart';
import 'menu_repository.dart';
import 'product_form.dart';

final _httpUrl = RegExp(r'^https?://\S+$', caseSensitive: false);

/// Editor di un prodotto (solo admin), aperto come pagina: nuovo se [product] è null.
/// Salva con l'RPC `save_product` e chiude restituendo l'id salvato. "Salva" è
/// disabilitato finché qualcosa non è valido e mentre il salvataggio è in corso.
class ProductEditor extends ConsumerStatefulWidget {
  const ProductEditor({super.key, this.product, required this.categories, this.initialCategoryId});

  final Product? product;
  final List<Category> categories;
  final String? initialCategoryId;

  @override
  ConsumerState<ProductEditor> createState() => _ProductEditorState();
}

class _ProductEditorState extends ConsumerState<ProductEditor> {
  late final TextEditingController _name;
  late final TextEditingController _description;
  late final TextEditingController _image;
  late final TextEditingController _price;
  String? _categoryId;
  late bool _available;
  late final List<GroupForm> _groups;
  late final List<IngredientForm> _ingredients;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    _name = TextEditingController(text: p?.name ?? '');
    _description = TextEditingController(text: p?.description ?? '');
    _image = TextEditingController(text: p?.imageUrl ?? '');
    _price = TextEditingController(text: p == null ? '' : formatPriceInput(p.basePriceCents));
    _categoryId = p?.categoryId ??
        widget.initialCategoryId ??
        (widget.categories.isEmpty ? null : widget.categories.first.id);
    _available = p?.available ?? true;
    _groups = [for (final g in p?.groups ?? const <OptionGroup>[]) GroupForm.from(g)];
    _ingredients = [for (final i in p?.ingredients ?? const <Ingredient>[]) IngredientForm.from(i)];
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _image.dispose();
    _price.dispose();
    for (final g in _groups) {
      g.dispose();
    }
    for (final i in _ingredients) {
      i.dispose();
    }
    super.dispose();
  }

  String? get _descriptionError =>
      _description.text.trim().length > 2000 ? 'Massimo 2000 caratteri' : null;

  String? get _imageError {
    final t = _image.text.trim();
    if (t.isEmpty) return null;
    return t.length > 2000 || !_httpUrl.hasMatch(t) ? 'Indirizzo http(s) non valido' : null;
  }

  String? get _categoryError =>
      widget.categories.any((c) => c.id == _categoryId) ? null : 'Scegli una categoria';

  bool get _valid =>
      nameError(_name.text) == null &&
      _descriptionError == null &&
      _imageError == null &&
      priceError(_price.text) == null &&
      _categoryError == null &&
      _groups.every((g) => g.valid) &&
      _ingredients.every((i) => i.valid);

  ProductDraft _draft() => ProductDraft(
        id: widget.product?.id,
        categoryId: _categoryId!,
        name: _name.text.trim(),
        description: _description.text.trim(),
        imageUrl: _image.text.trim(),
        basePriceCents: parsePrice(_price.text)!,
        available: _available,
        groups: [for (final g in _groups) g.toDraft()],
        ingredients: [for (final i in _ingredients) i.toDraft()],
      );

  Future<void> _save() async {
    if (_saving || !_valid) return;
    final draft = _draft();
    setState(() => _saving = true);
    try {
      final id = await ref.read(menuRepositoryProvider).saveProduct(draft);
      if (!mounted) return;
      Navigator.of(context).pop(id);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeMenuError(e))));
    }
  }

  void _changed() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final enabled = !_saving;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.product == null ? 'Nuovo prodotto' : 'Modifica prodotto'),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: FilledButton.icon(
              key: const ValueKey('save-product'),
              onPressed: _valid && !_saving ? _save : null,
              icon: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.save),
              label: const Text('Salva'),
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              TextField(
                key: const ValueKey('product-name'),
                controller: _name,
                enabled: enabled,
                decoration: InputDecoration(labelText: 'Nome', errorText: nameError(_name.text)),
                onChanged: (_) => _changed(),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('product-description'),
                controller: _description,
                enabled: enabled,
                minLines: 1,
                maxLines: 4,
                decoration: InputDecoration(labelText: 'Descrizione', errorText: _descriptionError),
                onChanged: (_) => _changed(),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('product-image'),
                controller: _image,
                enabled: enabled,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                    labelText: 'URL immagine (facoltativo)', errorText: _imageError),
                onChanged: (_) => _changed(),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 24,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 320,
                    child: InputDecorator(
                      decoration: InputDecoration(labelText: 'Categoria', errorText: _categoryError),
                      child: DropdownButton<String>(
                        key: const ValueKey('product-category'),
                        value: _categoryError == null ? _categoryId : null,
                        isExpanded: true,
                        isDense: true,
                        underline: const SizedBox.shrink(),
                        onChanged: enabled ? (id) => setState(() => _categoryId = id) : null,
                        items: [
                          for (final c in widget.categories)
                            DropdownMenuItem<String>(value: c.id, child: Text(c.name)),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 200,
                    child: TextField(
                      key: const ValueKey('product-price'),
                      controller: _price,
                      enabled: enabled,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                          labelText: 'Prezzo base €', errorText: priceError(_price.text)),
                      onChanged: (_) => _changed(),
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Disponibile', style: text.titleMedium),
                      Switch(
                        key: const ValueKey('product-available'),
                        value: _available,
                        onChanged: enabled ? (v) => setState(() => _available = v) : null,
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 24),
              Text('Aggiunte', style: text.titleLarge),
              for (var i = 0; i < _groups.length; i++)
                GroupEditor(
                  key: ObjectKey(_groups[i]),
                  group: _groups[i],
                  index: i,
                  enabled: enabled,
                  onChanged: _changed,
                  onRemove: () => setState(() {
                    final g = _groups.removeAt(i);
                    disposeAfterFrame(g.dispose);
                  }),
                  onAddOption: () => setState(() => _groups[i].options.add(OptionForm())),
                  onRemoveOption: (j) => setState(() {
                    final o = _groups[i].options.removeAt(j);
                    disposeAfterFrame(o.dispose);
                  }),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('add-group'),
                  onPressed: enabled && _groups.length < maxGroups
                      ? () => setState(() => _groups.add(GroupForm()))
                      : null,
                  icon: const Icon(Icons.add),
                  label: const Text('Aggiungi gruppo'),
                ),
              ),
              const SizedBox(height: 24),
              Text('Ingredienti', style: text.titleLarge),
              for (var k = 0; k < _ingredients.length; k++)
                IngredientRow(
                  key: ObjectKey(_ingredients[k]),
                  ingredient: _ingredients[k],
                  index: k,
                  enabled: enabled,
                  onChanged: _changed,
                  onRemove: () => setState(() {
                    final ing = _ingredients.removeAt(k);
                    disposeAfterFrame(ing.dispose);
                  }),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('add-ingredient'),
                  onPressed: enabled && _ingredients.length < maxIngredients
                      ? () => setState(() => _ingredients.add(IngredientForm()))
                      : null,
                  icon: const Icon(Icons.add),
                  label: const Text('Aggiungi ingrediente'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
