import 'package:material_ui/material_ui.dart';

import 'menu_models.dart';

/// Conferma per azioni distruttive; `true` solo se si preme [yes].
Future<bool> confirmMenuAction(BuildContext context,
    {required String title, String? message, required String yes}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: message == null ? null : Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Annulla')),
        FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(yes)),
      ],
    ),
  );
  return ok == true;
}

/// Finestra "Nuova categoria" / "Modifica categoria": nome obbligatorio (max 100) e
/// ordine (intero, facoltativo). Restituisce la bozza o null se annullata.
class CategoryDialog extends StatefulWidget {
  const CategoryDialog({super.key, this.existing});

  final Category? existing;

  static Future<CategoryDraft?> show(BuildContext context, {Category? existing}) =>
      showDialog<CategoryDraft>(context: context, builder: (_) => CategoryDialog(existing: existing));

  @override
  State<CategoryDialog> createState() => _CategoryDialogState();
}

class _CategoryDialogState extends State<CategoryDialog> {
  late final TextEditingController _name;
  late final TextEditingController _order;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.existing?.name ?? '');
    _order = TextEditingController(text: '${widget.existing?.sortOrder ?? 0}');
  }

  @override
  void dispose() {
    _name.dispose();
    _order.dispose();
    super.dispose();
  }

  String? get _nameError {
    final n = _name.text.trim();
    if (n.isEmpty) return 'Obbligatorio';
    if (n.length > 100) return 'Massimo 100 caratteri';
    return null;
  }

  int? get _orderValue {
    final t = _order.text.trim();
    if (t.isEmpty) return 0;
    return RegExp(r'^-?\d{1,6}$').hasMatch(t) ? int.parse(t) : null;
  }

  @override
  Widget build(BuildContext context) {
    final valid = _nameError == null && _orderValue != null;
    return AlertDialog(
      title: Text(widget.existing == null ? 'Nuova categoria' : 'Modifica categoria'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const ValueKey('category-name'),
              controller: _name,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Nome',
                errorText: _name.text.isEmpty ? null : _nameError,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('category-order'),
              controller: _order,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Ordine nel menu',
                errorText: _orderValue == null ? 'Numero intero' : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annulla')),
        FilledButton(
          onPressed: valid
              ? () => Navigator.of(context).pop(CategoryDraft(
                    id: widget.existing?.id,
                    name: _name.text.trim(),
                    sortOrder: _orderValue!,
                  ))
              : null,
          child: const Text('Salva'),
        ),
      ],
    );
  }
}
