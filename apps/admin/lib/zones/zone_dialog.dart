import 'package:material_ui/material_ui.dart';

import 'zone_models.dart';

/// Finestra «Nuova zona» / «Modifica zona». Restituisce la zona o null se annullata.
/// «Fuori zona» si sceglie solo alla creazione e solo se la sede non ne ha già una.
class ZoneDialog extends StatefulWidget {
  const ZoneDialog({super.key, this.existing, required this.locationId, required this.canBeFallback});

  final ZoneItem? existing;
  final String locationId;
  final bool canBeFallback;

  static Future<ZoneItem?> show(BuildContext context,
          {ZoneItem? existing, required String locationId, required bool canBeFallback}) =>
      showDialog<ZoneItem>(
          context: context,
          builder: (_) =>
              ZoneDialog(existing: existing, locationId: locationId, canBeFallback: canBeFallback));

  @override
  State<ZoneDialog> createState() => _ZoneDialogState();
}

class _ZoneDialogState extends State<ZoneDialog> {
  late final TextEditingController _name;
  late final TextEditingController _fee;
  late final TextEditingController _min;
  late final TextEditingController _order;
  late bool _active;
  bool _fallback = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.name ?? '');
    _fee = TextEditingController(text: e == null ? '' : zoneMoneyInput(e.feeCents));
    _min = TextEditingController(text: e == null ? '' : zoneMoneyInput(e.minOrderCents));
    _order = TextEditingController(text: '${e?.sortOrder ?? 0}');
    _active = e?.active ?? true;
  }

  @override
  void dispose() {
    _name.dispose();
    _fee.dispose();
    _min.dispose();
    _order.dispose();
    super.dispose();
  }

  bool get _isValid =>
      zoneNameError(_name.text) == null &&
      zoneMoneyError(_fee.text) == null &&
      zoneMoneyError(_min.text) == null &&
      zoneOrderError(_order.text) == null;

  void _submit() {
    if (_done || !_isValid) return;
    _done = true;
    final e = widget.existing;
    Navigator.of(context).pop(ZoneItem(
      id: e?.id,
      locationId: e?.locationId ?? widget.locationId,
      name: _name.text.trim(),
      feeCents: parseZoneCents(_fee.text),
      minOrderCents: parseZoneCents(_min.text),
      sortOrder: int.parse(_order.text.trim()),
      active: _active,
      isFallback: e?.isFallback ?? _fallback,
    ));
  }

  Widget _field(String k, String label, TextEditingController c, String? Function(String) check,
      {TextInputType? type, bool autofocus = false, String? helper}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        key: ValueKey(k),
        controller: c,
        autofocus: autofocus,
        keyboardType: type,
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          errorText: c.text.isEmpty ? null : check(c.text),
        ),
        onChanged: (_) => setState(() {}),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'Nuova zona' : 'Modifica zona'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _field('zone-name', 'Nome (ad esempio il comune)', _name, zoneNameError, autofocus: true),
              _field('zone-fee', 'Costo di consegna (€)', _fee, zoneMoneyError,
                  type: const TextInputType.numberWithOptions(decimal: true)),
              _field('zone-min', 'Ordine minimo (€)', _min, zoneMoneyError,
                  type: const TextInputType.numberWithOptions(decimal: true),
                  helper: '0 se non c\'è un minimo'),
              _field('zone-order', 'Posizione nell\'elenco', _order, zoneOrderError,
                  type: TextInputType.number),
              SwitchListTile(
                key: const ValueKey('zone-active'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Attiva'),
                value: _active,
                onChanged: (v) => setState(() => _active = v),
              ),
              if (widget.existing == null && widget.canBeFallback)
                SwitchListTile(
                  key: const ValueKey('zone-fallback'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Fuori zona'),
                  subtitle: const Text('Vale per gli indirizzi che non sono in nessun\'altra zona'),
                  value: _fallback,
                  onChanged: (v) => setState(() => _fallback = v),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annulla')),
        FilledButton(
          key: const ValueKey('save-zone'),
          onPressed: _isValid ? _submit : null,
          child: const Text('Salva'),
        ),
      ],
    );
  }
}
