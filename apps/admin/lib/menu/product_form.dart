import 'package:material_ui/material_ui.dart';

import 'menu_models.dart';

/// Limiti di `save_product` (decisions §2): oltre, il server risponde invalid_payload.
const maxGroups = 20;
const maxOptionsPerGroup = 50;
const maxQuestionLength = 120;
const maxIngredients = 100;
const maxNameLength = 200;

final _intPattern = RegExp(r'^\d{1,4}$');

/// 'Obbligatorio' / 'Massimo N caratteri' / null.
String? nameError(String text, {int max = maxNameLength}) {
  final t = text.trim();
  if (t.isEmpty) return 'Obbligatorio';
  if (t.length > max) return 'Massimo $max caratteri';
  return null;
}

String? priceError(String text) => parsePrice(text) == null ? 'Prezzo non valido' : null;

int? _int(String text) => _intPattern.hasMatch(text.trim()) ? int.parse(text.trim()) : null;

/// Elimina i controller dopo il frame corrente: il campo può essere ancora montato.
void disposeAfterFrame(void Function() dispose) =>
    WidgetsBinding.instance.addPostFrameCallback((_) => dispose());

class OptionForm {
  OptionForm({this.id, String name = '', int extraPriceCents = 0, this.available = true})
      : name = TextEditingController(text: name),
        price = TextEditingController(text: formatPriceInput(extraPriceCents));

  factory OptionForm.from(OptionItem o) =>
      OptionForm(id: o.id, name: o.name, extraPriceCents: o.extraPriceCents, available: o.available);

  final String? id;
  final TextEditingController name;
  final TextEditingController price;
  bool available;

  bool get valid => nameError(name.text) == null && priceError(price.text) == null;

  OptionDraft toDraft() => OptionDraft(
      id: id, name: name.text.trim(), extraPriceCents: parsePrice(price.text)!, available: available);

  void dispose() {
    name.dispose();
    price.dispose();
  }
}

class GroupForm {
  GroupForm(
      {this.id, String name = '', String question = '', int minSelect = 0, int maxSelect = 1, List<OptionForm>? options})
      : name = TextEditingController(text: name),
        question = TextEditingController(text: question),
        min = TextEditingController(text: '$minSelect'),
        max = TextEditingController(text: '$maxSelect'),
        options = options ?? [];

  factory GroupForm.from(OptionGroup g) => GroupForm(
        id: g.id,
        name: g.name,
        question: g.question ?? '',
        minSelect: g.minSelect,
        maxSelect: g.maxSelect,
        options: [for (final o in g.options) OptionForm.from(o)],
      );

  final String? id;
  final TextEditingController name;
  final TextEditingController question;
  final TextEditingController min;
  final TextEditingController max;
  final List<OptionForm> options;

  String? get minError {
    final lo = _int(min.text);
    if (lo == null) return 'Numero intero ≥ 0';
    final hi = _int(max.text);
    if (hi != null && lo > hi) return 'Minimo oltre il massimo';
    // come save_product: un minimo oltre il numero di opzioni (tutte, anche non disponibili)
    // non è mai soddisfacibile; un massimo oltre il numero di opzioni resta ammesso.
    if (lo > options.length) return 'Minimo oltre il numero di opzioni';
    return null;
  }

  String? get questionError => question.text.trim().length > maxQuestionLength ? 'Massimo $maxQuestionLength caratteri' : null;

  String? get maxError => _int(max.text) == null ? 'Numero intero ≥ 0' : null;

  bool get valid =>
      nameError(name.text) == null &&
      questionError == null &&
      minError == null &&
      maxError == null &&
      options.every((o) => o.valid);

  GroupDraft toDraft() => GroupDraft(
        id: id,
        name: name.text.trim(),
        question: question.text.trim().isEmpty ? null : question.text.trim(),
        minSelect: _int(min.text)!,
        maxSelect: _int(max.text)!,
        options: [for (final o in options) o.toDraft()],
      );

  void dispose() {
    name.dispose();
    question.dispose();
    min.dispose();
    max.dispose();
    for (final o in options) {
      o.dispose();
    }
  }
}

class IngredientForm {
  IngredientForm({this.id, String name = '', this.removable = true})
      : name = TextEditingController(text: name);

  factory IngredientForm.from(Ingredient i) =>
      IngredientForm(id: i.id, name: i.name, removable: i.removable);

  final String? id;
  final TextEditingController name;
  bool removable;

  bool get valid => nameError(name.text) == null;

  IngredientDraft toDraft() => IngredientDraft(id: id, name: name.text.trim(), removable: removable);

  void dispose() => name.dispose();
}

/// Un gruppo di aggiunte: nome, minimo, massimo e opzioni (nome, sovrapprezzo, disponibile).
class GroupEditor extends StatelessWidget {
  const GroupEditor({
    super.key,
    required this.group,
    required this.index,
    required this.enabled,
    required this.onChanged,
    required this.onRemove,
    required this.onAddOption,
    required this.onRemoveOption,
  });

  final GroupForm group;
  final int index;
  final bool enabled;
  final VoidCallback onChanged;
  final VoidCallback onRemove;
  final VoidCallback onAddOption;
  final ValueChanged<int> onRemoveOption;

  @override
  Widget build(BuildContext context) {
    final i = index;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    key: ValueKey('group-$i-name'),
                    controller: group.name,
                    enabled: enabled,
                    decoration: InputDecoration(labelText: 'Nome del gruppo', errorText: nameError(group.name.text)),
                    onChanged: (_) => onChanged(),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    key: ValueKey('group-$i-min'),
                    controller: group.min,
                    enabled: enabled,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: 'Minimo', errorText: group.minError),
                    onChanged: (_) => onChanged(),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    key: ValueKey('group-$i-max'),
                    controller: group.max,
                    enabled: enabled,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: 'Massimo', errorText: group.maxError),
                    onChanged: (_) => onChanged(),
                  ),
                ),
                IconButton(
                  key: ValueKey('remove-group-$i'),
                  tooltip: 'Rimuovi gruppo',
                  onPressed: enabled ? onRemove : null,
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: ValueKey('group-$i-question'),
              controller: group.question,
              enabled: enabled,
              decoration: InputDecoration(
                labelText: 'Domanda (facoltativa)',
                helperText: 'Es. «Vuoi aggiungere salse?». Se vuota l\'app clienti usa il nome del gruppo.',
                errorText: group.questionError,
              ),
              onChanged: (_) => onChanged(),
            ),
            const SizedBox(height: 8),
            for (var j = 0; j < group.options.length; j++)
              _optionRow(group.options[j], i, j),
            TextButton.icon(
              key: ValueKey('add-option-$i'),
              onPressed: enabled && group.options.length < maxOptionsPerGroup ? onAddOption : null,
              icon: const Icon(Icons.add),
              label: const Text('Aggiungi opzione'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _optionRow(OptionForm o, int i, int j) => Padding(
        key: ObjectKey(o),
        padding: const EdgeInsets.only(left: 24, bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 3,
              child: TextField(
                key: ValueKey('option-$i-$j-name'),
                controller: o.name,
                enabled: enabled,
                decoration: InputDecoration(labelText: 'Opzione', errorText: nameError(o.name.text)),
                onChanged: (_) => onChanged(),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                key: ValueKey('option-$i-$j-price'),
                controller: o.price,
                enabled: enabled,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                    labelText: 'Sovrapprezzo €', errorText: priceError(o.price.text)),
                onChanged: (_) => onChanged(),
              ),
            ),
            const SizedBox(width: 12),
            Column(
              children: [
                const Text('Disponibile'),
                Switch(
                  key: ValueKey('option-$i-$j-available'),
                  value: o.available,
                  onChanged: enabled
                      ? (v) {
                          o.available = v;
                          onChanged();
                        }
                      : null,
                ),
              ],
            ),
            IconButton(
              key: ValueKey('remove-option-$i-$j'),
              tooltip: 'Rimuovi opzione',
              onPressed: enabled ? () => onRemoveOption(j) : null,
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      );
}

/// Un ingrediente: nome e "rimovibile" (il cliente può chiederlo senza).
class IngredientRow extends StatelessWidget {
  const IngredientRow({
    super.key,
    required this.ingredient,
    required this.index,
    required this.enabled,
    required this.onChanged,
    required this.onRemove,
  });

  final IngredientForm ingredient;
  final int index;
  final bool enabled;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final k = index;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TextField(
              key: ValueKey('ingredient-$k-name'),
              controller: ingredient.name,
              enabled: enabled,
              decoration: InputDecoration(labelText: 'Ingrediente', errorText: nameError(ingredient.name.text)),
              onChanged: (_) => onChanged(),
            ),
          ),
          const SizedBox(width: 12),
          Column(
            children: [
              const Text('rimovibile'),
              Switch(
                key: ValueKey('ingredient-$k-removable'),
                value: ingredient.removable,
                onChanged: enabled
                    ? (v) {
                        ingredient.removable = v;
                        onChanged();
                      }
                    : null,
              ),
            ],
          ),
          IconButton(
            key: ValueKey('remove-ingredient-$k'),
            tooltip: 'Rimuovi ingrediente',
            onPressed: enabled ? onRemove : null,
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }
}
