import 'package:material_ui/material_ui.dart';

import '../orders/order_format.dart' show formatEuro;
import 'menu_models.dart';

/// Riga di un prodotto nel menu della sede selezionata.
///
/// Mostra il prezzo EFFETTIVO della sede (override ?? base) con "Prezzo base …" quando
/// c'è un override, e l'interruttore Disponibile/Esaurito. Solo per l'admin ([isAdmin])
/// esistono nell'albero i controlli di modifica: modifica/elimina, prezzo in sede,
/// aggiungi/togli dalla sede.
class MenuProductTile extends StatelessWidget {
  const MenuProductTile({
    super.key,
    required this.product,
    required this.locationId,
    required this.entry,
    required this.isAdmin,
    required this.available,
    required this.pending,
    required this.onAvailabilityChanged,
    this.onEdit,
    this.onDelete,
    this.onAssign,
    this.onRemove,
    this.onSavePrice,
    this.busy = false,
  });

  final Product product;
  final String locationId;

  /// Riga `location_products` della sede; null se il prodotto non è nella sede.
  final LocationProduct? entry;
  final bool isAdmin;

  /// Valore mostrato dall'interruttore (ottimistico durante la chiamata).
  final bool available;
  final bool pending;
  final ValueChanged<bool> onAvailabilityChanged;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final VoidCallback? onAssign;
  final VoidCallback? onRemove;

  /// Salva il prezzo in sede (null = nessun override); `true` se riuscito.
  final Future<bool> Function(int? cents)? onSavePrice;

  /// Un'altra azione dell'admin è in corso: il salvataggio del prezzo resta disabilitato
  /// (il campo non viene azzerato in silenzio).
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final entry = this.entry;
    final override = entry?.priceOverrideCents;
    final price = entry?.effectivePriceCents(product) ?? product.basePriceCents;

    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(product.name, style: text.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
        if (product.description != null)
          Text(product.description!, style: text.bodyMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 4),
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(formatEuro(price), style: text.titleMedium),
            if (override != null)
              Text('Prezzo base ${formatEuro(product.basePriceCents)}', style: text.bodyMedium),
            if (!product.available)
              Text('Non disponibile in nessuna sede',
                  style: text.bodyMedium?.copyWith(color: theme.colorScheme.error)),
            if (entry == null)
              Text('Non in questa sede', style: text.bodyMedium?.copyWith(fontStyle: FontStyle.italic)),
          ],
        ),
      ],
    );

    final controls = <Widget>[
      if (entry != null)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(available ? 'Disponibile' : 'Esaurito', style: text.titleMedium),
            const SizedBox(width: 8),
            Semantics(
              label: '${product.name}: ${available ? 'disponibile' : 'esaurito'}',
              child: Switch(
                key: ValueKey('available-${product.id}'),
                value: available,
                onChanged: pending ? null : onAvailabilityChanged,
              ),
            ),
          ],
        ),
      if (isAdmin && entry != null && onSavePrice != null)
        LocationPriceField(
          key: ValueKey('price-field-$locationId-${product.id}'),
          productId: product.id,
          savedCents: override,
          basePriceCents: product.basePriceCents,
          onSave: onSavePrice!,
          busy: busy,
        ),
      if (isAdmin && entry == null)
        OutlinedButton.icon(
          key: ValueKey('assign-${product.id}'),
          onPressed: onAssign,
          icon: const Icon(Icons.add_location_alt),
          label: const Text('Aggiungi alla sede'),
        ),
      if (isAdmin && entry != null)
        TextButton(
          key: ValueKey('remove-from-location-${product.id}'),
          onPressed: onRemove,
          child: const Text('Togli dalla sede'),
        ),
      if (isAdmin) ...[
        IconButton(
          key: ValueKey('edit-product-${product.id}'),
          tooltip: 'Modifica',
          iconSize: 28,
          onPressed: onEdit,
          icon: const Icon(Icons.edit),
        ),
        IconButton(
          key: ValueKey('delete-product-${product.id}'),
          tooltip: 'Elimina',
          iconSize: 28,
          onPressed: onDelete,
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    ];

    return Card(
      key: ValueKey('product-${product.id}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(builder: (context, constraints) {
          final wrap = Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: controls,
          );
          if (constraints.maxWidth < 700) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [info, const SizedBox(height: 8), wrap],
            );
          }
          return Row(children: [Expanded(child: info), const SizedBox(width: 12), Flexible(child: wrap)]);
        }),
      ),
    );
  }
}

/// Prezzo del prodotto nella sede (vuoto = prezzo base). Un valore non valido non
/// viene inviato; un salvataggio fallito ripristina il valore salvato, così il campo
/// non mostra mai un prezzo non salvato come se lo fosse.
class LocationPriceField extends StatefulWidget {
  const LocationPriceField({
    super.key,
    required this.productId,
    required this.savedCents,
    required this.basePriceCents,
    required this.onSave,
    this.busy = false,
  });

  final String productId;
  final bool busy;
  final int? savedCents;
  final int basePriceCents;
  final Future<bool> Function(int? cents) onSave;

  @override
  State<LocationPriceField> createState() => _LocationPriceFieldState();
}

class _LocationPriceFieldState extends State<LocationPriceField> {
  late final TextEditingController _controller;
  bool _saving = false;
  bool _invalid = false;

  String _savedText() => widget.savedCents == null ? '' : formatPriceInput(widget.savedCents!);

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: _savedText());
  }

  @override
  void didUpdateWidget(LocationPriceField old) {
    super.didUpdateWidget(old);
    if (old.savedCents != widget.savedCents) {
      _controller.text = _savedText();
      _invalid = false;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || widget.busy) return;
    final text = _controller.text.trim();
    final int? cents;
    if (text.isEmpty) {
      cents = null;
    } else {
      cents = parsePrice(text);
      if (cents == null) {
        setState(() => _invalid = true);
        return;
      }
    }
    setState(() {
      _invalid = false;
      _saving = true;
    });
    final ok = await widget.onSave(cents);
    if (!mounted) return;
    setState(() {
      _saving = false;
      // riuscito: il valore canonico arriva col ricaricamento (didUpdateWidget);
      // fallito: si torna al valore salvato.
      if (!ok || cents == widget.savedCents) _controller.text = _savedText();
    });
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 230,
      child: TextField(
        key: ValueKey('price-override-${widget.productId}'),
        controller: _controller,
        enabled: !_saving,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        onChanged: (_) {
          if (_invalid) setState(() => _invalid = false);
        },
        decoration: InputDecoration(
          labelText: 'Prezzo in sede',
          hintText: 'Base ${formatEuro(widget.basePriceCents)}',
          errorText: _invalid ? 'Prezzo non valido' : null,
          suffixIcon: IconButton(
            key: ValueKey('save-price-${widget.productId}'),
            tooltip: 'Salva prezzo',
            onPressed: _saving || widget.busy ? null : _submit,
            icon: const Icon(Icons.check),
          ),
        ),
      ),
    );
  }
}
