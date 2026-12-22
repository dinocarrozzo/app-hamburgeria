import 'package:material_ui/material_ui.dart';

import 'campaigns_repository.dart';

/// Prodotti che contengono tutte le parole cercate (senza maiuscole/minuscole) nell'etichetta
/// «Nome — Categoria (Sede)»; ricerca vuota = tutti, già in ordine sede/categoria/nome.
List<ProductOption> searchProducts(List<ProductOption> all, String query) {
  final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return all;
  return [
    for (final p in all)
      if (words.every(p.label.toLowerCase().contains)) p,
  ];
}

/// Selettore di prodotto con ricerca: scrivi una parte del nome, della categoria o della sede.
/// Se si modifica il testo dopo una scelta la scelta decade ([onChanged] con null): il pulsante
/// di salvataggio resta spento finché non si sceglie di nuovo dall'elenco.
class ProductPicker extends StatelessWidget {
  const ProductPicker({super.key, required this.products, required this.selectedId, required this.onChanged});

  final List<ProductOption> products;
  final String? selectedId;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final selected = products.where((p) => p.id == selectedId).firstOrNull;
    final missing = selectedId != null && selected == null;
    return SizedBox(
      width: 420,
      child: Autocomplete<ProductOption>(
        initialValue: TextEditingValue(text: missing ? 'Elemento non più disponibile' : selected?.label ?? ''),
        displayStringForOption: (p) => p.label,
        optionsBuilder: (v) => searchProducts(products, v.text),
        onSelected: (p) => onChanged(p.id),
        fieldViewBuilder: (context, controller, focus, onSubmitted) => TextField(
          key: const ValueKey('link-target'),
          controller: controller,
          focusNode: focus,
          decoration: InputDecoration(
            labelText: 'Cerca il prodotto',
            hintText: 'Nome, categoria o sede',
            suffixIcon: const Icon(Icons.search),
            helperText: products.isEmpty ? 'Nessun prodotto trovato' : '${products.length} prodotti',
          ),
          onChanged: (text) {
            final current = products.where((p) => p.id == selectedId).firstOrNull;
            if (selectedId != null && current?.label != text) onChanged(null);
          },
        ),
      ),
    );
  }
}
