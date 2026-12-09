import 'package:material_ui/material_ui.dart';

import '../menu/menu_models.dart' show Category;
import 'loyalty_models.dart';

/// Editor della regola di accredito. Tiene lo stato delle modifiche non salvate: la pagina
/// lo ricostruisce (cambiando la chiave) solo quando cambia l'identità della riga.
class LoyaltyRuleForm extends StatefulWidget {
  const LoyaltyRuleForm({
    super.key,
    required this.rule,
    required this.categories,
    required this.onSave,
    this.busy = false,
  });

  /// La regola salvata (null = ancora nessuna: il primo salvataggio inserisce).
  final LoyaltyRule? rule;
  final List<Category> categories;

  /// Salva la regola; `true` se riuscito.
  final Future<bool> Function(LoyaltyRule rule) onSave;

  /// Un'altra azione della pagina è in corso.
  final bool busy;

  @override
  State<LoyaltyRuleForm> createState() => _LoyaltyRuleFormState();
}

class _LoyaltyRuleFormState extends State<LoyaltyRuleForm> {
  late final TextEditingController _points;
  late LoyaltyMode _mode;
  late bool _active;
  late bool _allCategories;

  /// Categorie spuntate; può contenere id che non esistono più (regola salvata con
  /// categorie poi cancellate): contano come selezione ma non entrano nella lista inviata.
  late Set<String> _selected;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final r = widget.rule;
    _points = TextEditingController(text: r == null ? '1' : formatPoints(r.pointsPerUnit));
    _mode = r?.mode ?? LoyaltyMode.perEuro;
    _active = r?.active ?? true;
    _allCategories = r?.categoryIds == null;
    _selected = {...?r?.categoryIds};
  }

  @override
  void dispose() {
    _points.dispose();
    super.dispose();
  }

  double? get _pointsValue => parsePoints(_points.text);

  /// Id inviabili: selezionati E ancora esistenti, nell'ordine delle categorie.
  List<String> get _builtIds =>
      [for (final c in widget.categories) if (_selected.contains(c.id)) c.id];

  String? get _categoriesError =>
      !_allCategories && _builtIds.isEmpty ? 'Seleziona almeno una categoria' : null;

  bool get _valid => _pointsValue != null && _categoriesError == null;

  Future<void> _submit() async {
    if (_saving || widget.busy || !_valid) return;
    final value = _pointsValue!;
    setState(() => _saving = true);
    try {
      await widget.onSave(LoyaltyRule(
        id: widget.rule?.id,
        mode: _mode,
        pointsPerUnit: value,
        categoryIds: _allCategories ? null : _builtIds,
        active: _active,
      ));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final enabled = !_saving && !widget.busy;
    final value = _pointsValue;
    final entered = _points.text.trim().isNotEmpty;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Regola di accredito', style: text.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            SegmentedButton<LoyaltyMode>(
              key: const ValueKey('rule-mode'),
              segments: [
                for (final m in LoyaltyMode.values) ButtonSegment(value: m, label: Text(m.label)),
              ],
              selected: {_mode},
              onSelectionChanged: enabled ? (s) => setState(() => _mode = s.first) : null,
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: 260,
              child: TextField(
                key: const ValueKey('rule-points'),
                controller: _points,
                enabled: enabled,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: _mode == LoyaltyMode.perEuro ? 'Punti per ogni euro' : 'Punti per ogni panino',
                  errorText: entered && value == null
                      ? 'Da 0,01 a 1000 (al massimo 2 decimali)'
                      : (!entered ? 'Obbligatorio' : null),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(height: 8),
            if (value != null)
              Text(rulePreview(_mode, value),
                  key: const ValueKey('rule-preview'), style: text.titleMedium),
            const SizedBox(height: 12),
            Text('Categorie che fanno punti', style: text.titleMedium),
            CheckboxListTile(
              key: const ValueKey('cat-all'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Tutte le categorie'),
              value: _allCategories,
              onChanged: enabled ? (v) => setState(() => _allCategories = v ?? false) : null,
            ),
            if (!_allCategories) ...[
              for (final c in widget.categories)
                CheckboxListTile(
                  key: ValueKey('cat-${c.id}'),
                  contentPadding: const EdgeInsets.only(left: 24),
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(c.name),
                  value: _selected.contains(c.id),
                  onChanged: enabled
                      ? (v) => setState(() => v == true ? _selected.add(c.id) : _selected.remove(c.id))
                      : null,
                ),
              if (_categoriesError != null)
                Padding(
                  padding: const EdgeInsets.only(left: 24, top: 4),
                  child: Text(_categoriesError!,
                      key: const ValueKey('cat-error'),
                      style: text.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error)),
                ),
            ],
            SwitchListTile(
              key: const ValueKey('rule-active'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Regola attiva'),
              value: _active,
              onChanged: enabled ? (v) => setState(() => _active = v) : null,
            ),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                key: const ValueKey('save-rule'),
                onPressed: enabled && _valid ? _submit : null,
                child: const Text('Salva regola'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
