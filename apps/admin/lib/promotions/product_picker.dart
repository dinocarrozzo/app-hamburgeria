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
class ProductPicker extends StatefulWidget {
  const ProductPicker({super.key, required this.products, required this.selectedId, required this.onChanged});

  final List<ProductOption> products;
  final String? selectedId;
  final ValueChanged<String?> onChanged;

  @override
  State<ProductPicker> createState() => _ProductPickerState();
}

class _ProductPickerState extends State<ProductPicker> {
  final _fieldKey = GlobalKey();

  List<ProductOption> get products => widget.products;
  String? get selectedId => widget.selectedId;
  ValueChanged<String?> get onChanged => widget.onChanged;

  /// Quando il campo prende il focus (si apre la tastiera) lo porta in alto nella finestra, così
  /// la tastiera non lo copre e sotto resta posto per l'elenco.
  void _bringToTop() {
    // la tastiera arriva dopo qualche istante: si riprova quando ha finito di aprirsi
    for (final delay in const [Duration(milliseconds: 150), Duration(milliseconds: 450)]) {
      Future<void>.delayed(delay, () {
        if (!mounted) return;
        final ctx = _fieldKey.currentContext;
        if (ctx == null || !ctx.mounted) return;
        Scrollable.ensureVisible(ctx,
            alignment: 0.05, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      });
    }
  }

  /// Spazio libero sotto il campo, sopra la tastiera.
  double _spaceBelow(BuildContext context) {
    final box = _fieldKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached) return 400;
    final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
    // Scaffold e finestre di dialogo «consumano» la tastiera nel MediaQuery: si legge dalla vista
    final view = View.of(context);
    final keyboard = view.viewInsets.bottom / view.devicePixelRatio;
    final screen = view.physicalSize.height / view.devicePixelRatio;
    return screen - keyboard - bottom - 8;
  }

  @override
  Widget build(BuildContext context) {
    final selected = products.where((p) => p.id == selectedId).firstOrNull;
    final missing = selectedId != null && selected == null;
    if (_fieldKey.currentContext == null) {
      // prima costruzione: la posizione del campo si conosce solo dopo il primo disegno
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
    MediaQuery.of(context); // si ricostruisce quando cambia la tastiera
    final space = _spaceBelow(context);
    // poco posto sotto il campo (tastiera aperta): l'elenco si apre verso l'alto
    final up = space < 160;
    return SizedBox(
      key: _fieldKey,
      width: 420,
      child: Autocomplete<ProductOption>(
        optionsViewOpenDirection: up ? OptionsViewOpenDirection.up : OptionsViewOpenDirection.down,
        optionsViewBuilder: (context, onSelected, options) {
          final maxHeight = (up ? 260.0 : space.clamp(160.0, 260.0)).toDouble();
          return Align(
            alignment: up ? Alignment.bottomLeft : Alignment.topLeft,
            child: Material(
              elevation: 4,
              borderRadius: BorderRadius.circular(8),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxHeight, maxWidth: 420),
                child: ListView.builder(
                  padding: EdgeInsets.zero,
                  shrinkWrap: true,
                  itemCount: options.length,
                  itemBuilder: (context, i) {
                    final o = options.elementAt(i);
                    return ListTile(
                      dense: true,
                      title: Text(o.label),
                      onTap: () => onSelected(o),
                    );
                  },
                ),
              ),
            ),
          );
        },
        initialValue: TextEditingValue(text: missing ? 'Elemento non più disponibile' : selected?.label ?? ''),
        displayStringForOption: (p) => p.label,
        optionsBuilder: (v) => searchProducts(products, v.text),
        onSelected: (p) => onChanged(p.id),
        fieldViewBuilder: (context, controller, focus, onSubmitted) => TextField(
          key: const ValueKey('link-target'),
          controller: controller,
          focusNode: focus,
          onTap: _bringToTop,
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
