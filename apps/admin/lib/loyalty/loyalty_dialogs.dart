import 'package:material_ui/material_ui.dart';

import 'loyalty_models.dart';

/// Finestra "Nuovo premio" / "Modifica premio": nome (1…100 dopo il trim) e costo in punti
/// (intero 1…1.000.000). Restituisce il premio o null se annullata.
class RewardDialog extends StatefulWidget {
  const RewardDialog({super.key, this.existing});

  final Reward? existing;

  static Future<Reward?> show(BuildContext context, {Reward? existing}) =>
      showDialog<Reward>(context: context, builder: (_) => RewardDialog(existing: existing));

  @override
  State<RewardDialog> createState() => _RewardDialogState();
}

class _RewardDialogState extends State<RewardDialog> {
  late final TextEditingController _name;
  late final TextEditingController _cost;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.existing?.name ?? '');
    _cost = TextEditingController(text: widget.existing == null ? '' : '${widget.existing!.pointsCost}');
  }

  @override
  void dispose() {
    _name.dispose();
    _cost.dispose();
    super.dispose();
  }

  String? get _nameError => _name.text.isEmpty ? null : rewardNameError(_name.text);
  bool get _valid => rewardNameError(_name.text) == null && parsePointsCost(_cost.text) != null;

  void _submit() {
    if (_done || !_valid) return;
    _done = true;
    final e = widget.existing;
    Navigator.of(context).pop(Reward(
      id: e?.id,
      name: _name.text.trim(),
      pointsCost: parsePointsCost(_cost.text)!,
      active: e?.active ?? true,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'Nuovo premio' : 'Modifica premio'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const ValueKey('reward-name'),
              controller: _name,
              autofocus: true,
              decoration: InputDecoration(labelText: 'Nome', errorText: _nameError),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('reward-cost'),
              controller: _cost,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Costo in punti',
                errorText: _cost.text.isEmpty || parsePointsCost(_cost.text) != null
                    ? null
                    : 'Intero da 1 a 1.000.000',
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annulla')),
        FilledButton(
          key: const ValueKey('save-reward'),
          onPressed: _valid ? _submit : null,
          child: const Text('Salva'),
        ),
      ],
    );
  }
}
