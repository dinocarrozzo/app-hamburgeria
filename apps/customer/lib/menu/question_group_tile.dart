/// Gruppo di opzioni come «domanda» a tendina (decisions §42): riga con la domanda, il badge
/// «obbligatorio» e il riepilogo di ciò che è scelto; al tocco si apre l'elenco delle opzioni
/// con i prezzi. Tutte le domande stanno nella stessa schermata, una sotto l'altra. Non
/// scegliere nulla = no. I colori vengono solo da `Theme.of(context).colorScheme`.
library;

import 'package:material_ui/material_ui.dart';

import '../core/money.dart';
import 'menu_models.dart';
import 'product_choice.dart';

/// Testo della regola del gruppo: «Obbligatorio · scegli 1», «Facoltativo · fino a 3»,
/// «Facoltativo · quanti vuoi», «Obbligatorio · da 2 a 3».
String groupRuleText(OptionGroup g) {
  final kind = g.required ? 'Obbligatorio' : 'Facoltativo';
  final unlimited = g.maxSelect >= g.options.length && g.maxSelect > 1;
  final String rule;
  if (g.minSelect == g.maxSelect) {
    rule = 'scegli ${g.minSelect}';
  } else if (unlimited && g.minSelect == 0) {
    rule = 'quanti vuoi';
  } else if (g.minSelect == 0) {
    rule = g.maxSelect == 1 ? 'al massimo 1' : 'fino a ${g.maxSelect}';
  } else if (unlimited) {
    rule = 'almeno ${g.minSelect}';
  } else {
    rule = 'da ${g.minSelect} a ${g.maxSelect}';
  }
  return '$kind · $rule';
}

/// Riepilogo della riga chiusa: «Nessuna scelta», «Burger», «2 scelte, +1,00 €»,
/// «Da scegliere» (obbligatorio ancora vuoto). Il prezzo c'è solo se le scelte costano.
String groupSummary(OptionGroup g, ProductChoice choice) {
  final chosen = [
    for (final o in g.options)
      if (choice.isSelected(g.id, o.id)) o,
  ];
  if (chosen.isEmpty) return g.required ? 'Da scegliere' : 'Nessuna scelta';
  final extra = chosen.fold<int>(0, (sum, o) => sum + o.extraPriceCents);
  final what = chosen.length == 1 ? chosen.first.name : '${chosen.length} scelte';
  return extra > 0 ? '$what, ${formatExtra(extra)}' : what;
}

/// Messaggio sui limiti del gruppo (null = niente da dire): minimo non ancora raggiunto o
/// massimo raggiunto. Il controllo vero lo fa `place_order` sul server.
String? groupLimitHint(OptionGroup g, int selected) {
  if (g.single) {
    return null;
  }
  if (g.required && selected < g.minSelect) {
    return selected == 0
        ? 'Scegline almeno ${g.minSelect}'
        : 'Scegline ancora ${g.minSelect - selected} (minimo ${g.minSelect})';
  }
  if (selected >= g.maxSelect) {
    return 'Hai raggiunto il massimo: ${g.maxSelect} ${g.maxSelect == 1 ? 'scelta' : 'scelte'}';
  }
  return null;
}

/// «Hai fame esagerata?»: Formato a scelta singola con due opzioni (la prima senza costo).
bool isDoubleChoice(OptionGroup g) =>
    g.single &&
    g.required &&
    g.name.trim().toLowerCase() == 'formato' &&
    g.options.length == 2 &&
    g.options[0].extraPriceCents == 0 &&
    g.options[1].extraPriceCents > 0;

class QuestionGroupTile extends StatefulWidget {
  const QuestionGroupTile({
    super.key,
    required this.group,
    required this.choice,
    required this.onToggle,
    this.readOnly = false,
  });

  final OptionGroup group;
  final ProductChoice choice;
  final ValueChanged<String> onToggle;

  /// Sede di sola consultazione: si vedono le aggiunte e i prezzi, senza controlli di scelta.
  final bool readOnly;

  @override
  State<QuestionGroupTile> createState() => _QuestionGroupTileState();
}

class _QuestionGroupTileState extends State<QuestionGroupTile> {
  late bool _open = widget.group.required;

  Widget _optionTitle(MenuOption o) => Row(
    children: [
      Expanded(child: Text(o.name)),
      if (o.extraPriceCents > 0)
        Text(formatExtra(o.extraPriceCents), semanticsLabel: 'più ${euroSpeech(o.extraPriceCents)}'),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final g = widget.group;
    if (widget.readOnly) return _readOnly(theme, g);
    final selected = widget.choice.selectedIn(g.id).where((id) => g.options.any((o) => o.id == id)).length;
    final unmet = g.required && selected < g.minSelect;
    // Formato con «Normale» di default: sembra una scelta come le altre, non un obbligo.
    final badge = g.required && g.defaultOption == null;
    final summary = groupSummary(g, widget.choice);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: unmet ? scheme.error : scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            key: Key('group-header-${g.id}'),
            container: true,
            button: true,
            expanded: _open,
            label: '${g.title}${badge ? ', obbligatorio' : ''}, $summary',
            hint: _open ? 'Tocca per chiudere' : 'Tocca per aprire',
            excludeSemantics: true,
            onTap: () => setState(() => _open = !_open),
            child: InkWell(
              onTap: () => setState(() => _open = !_open),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 64),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(g.title, style: theme.textTheme.titleMedium),
                            const SizedBox(height: 2),
                            Wrap(
                              spacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (badge)
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: unmet ? scheme.errorContainer : scheme.primaryContainer,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                      child: Text(
                                        'obbligatorio',
                                        style: theme.textTheme.labelSmall?.copyWith(
                                          color: unmet ? scheme.onErrorContainer : scheme.onPrimaryContainer,
                                        ),
                                      ),
                                    ),
                                  ),
                                Text(
                                  summary,
                                  key: Key('group-summary-${g.id}'),
                                  style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      Icon(_open ? Icons.expand_less : Icons.expand_more),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_open) _body(theme, g, selected, unmet),
        ],
      ),
    );
  }

  Widget _body(ThemeData theme, OptionGroup g, int selected, bool unmet) {
    final hint = groupLimitHint(g, selected);
    final rule = g.defaultOption != null
        ? null
        : Text(
            groupRuleText(g),
            key: Key('group-rule-${g.id}'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: unmet ? theme.colorScheme.error : null,
              fontWeight: g.required ? FontWeight.w600 : null,
            ),
          );
    final Widget options;
    if (g.options.isEmpty) {
      options = const Padding(padding: EdgeInsets.only(top: 6), child: Text('Al momento non disponibile'));
    } else if (isDoubleChoice(g)) {
      options = _doubleChoice(theme, g);
    } else if (g.single && g.required) {
      options = RadioGroup<String>(
        groupValue: widget.choice.selectedIn(g.id).firstOrNull,
        onChanged: (v) {
          if (v != null) widget.onToggle(v);
        },
        child: Column(
          children: [
            for (final o in g.options)
              RadioListTile<String>(
                key: Key('option-${o.id}'),
                contentPadding: EdgeInsets.zero,
                value: o.id,
                title: _optionTitle(o),
              ),
          ],
        ),
      );
    } else {
      final atMax = !g.single && selected >= g.maxSelect;
      options = Column(
        children: [
          for (final o in g.options)
            CheckboxListTile(
              key: Key('option-${o.id}'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: widget.choice.isSelected(g.id, o.id),
              title: _optionTitle(o),
              onChanged: atMax && !widget.choice.isSelected(g.id, o.id) ? null : (_) => widget.onToggle(o.id),
            ),
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?rule,
          if (hint != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                hint,
                key: Key('group-hint-${g.id}'),
                style: theme.textTheme.bodySmall?.copyWith(color: unmet ? theme.colorScheme.error : null),
              ),
            ),
          const SizedBox(height: 4),
          options,
        ],
      ),
    );
  }

  /// Due grandi pulsanti «Normale» / «Doppia carne +X €» (area ≥ 64 dp).
  Widget _doubleChoice(ThemeData theme, OptionGroup g) {
    final normal = g.options[0];
    final double_ = g.options[1];
    Widget button(MenuOption o, String label, String spoken) {
      final on = widget.choice.isSelected(g.id, o.id);
      final scheme = theme.colorScheme;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          label: spoken,
          excludeSemantics: true,
          onTap: () => widget.onToggle(o.id),
          child: Material(
            color: on ? scheme.primaryContainer : scheme.surfaceContainerHighest,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: on ? scheme.primary : scheme.outline, width: on ? 2 : 1),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: Key('option-${o.id}'),
              onTap: () => widget.onToggle(o.id),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 64),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: on ? scheme.onPrimaryContainer : scheme.onSurface,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          button(normal, 'Normale', 'Normale'),
          const SizedBox(width: 12),
          button(
            double_,
            '${double_.name} ${formatExtra(double_.extraPriceCents)}',
            '${double_.name}, più ${euroSpeech(double_.extraPriceCents)}',
          ),
        ],
      ),
    );
  }

  Widget _readOnly(ThemeData theme, OptionGroup g) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(g.title, style: theme.textTheme.titleMedium),
      for (final o in g.options) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: _optionTitle(o)),
    ],
  );
}
