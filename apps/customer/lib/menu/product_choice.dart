/// Scelte del cliente su un prodotto (piano C2): aggiunte per gruppo, ingredienti tolti,
/// quantità. Funzioni pure: la validazione e il prezzo della riga sono SOLO un'anteprima
/// (il totale vero lo calcola `place_order` sul server, decisions §2 «0003»).
library;

import 'menu_models.dart';

enum GroupProblemKind { tooFew, tooMany }

/// Regola di un gruppo non rispettata.
class GroupProblem {
  const GroupProblem(this.groupId, this.kind, this.limit);

  final String groupId;
  final GroupProblemKind kind;

  /// Il minimo (tooFew) o il massimo (tooMany) del gruppo.
  final int limit;

  @override
  bool operator ==(Object other) =>
      other is GroupProblem && other.groupId == groupId && other.kind == kind && other.limit == limit;

  @override
  int get hashCode => Object.hash(groupId, kind, limit);

  @override
  String toString() => 'GroupProblem($groupId, ${kind.name}, $limit)';
}

class ProductChoice {
  const ProductChoice({this.selected = const {}, this.removed = const {}, this.quantity = 1});

  /// Scelte iniziali di un prodotto: per ogni gruppo con un'opzione di default (Formato →
  /// «Normale»/«Single») quella opzione è già scelta.
  factory ProductChoice.initial(MenuProduct product) => ProductChoice(selected: {
        for (final g in product.groups)
          if (g.defaultOption != null) g.id: {g.defaultOption!.id},
      });

  static const minQuantity = 1;
  static const maxQuantity = 20;

  /// Id delle opzioni scelte per id di gruppo.
  final Map<String, Set<String>> selected;

  /// Id degli ingredienti tolti.
  final Set<String> removed;
  final int quantity;

  Set<String> selectedIn(String groupId) => selected[groupId] ?? const {};

  bool isSelected(String groupId, String optionId) => selectedIn(groupId).contains(optionId);

  ProductChoice _copy({Map<String, Set<String>>? selected, Set<String>? removed, int? quantity}) =>
      ProductChoice(
        selected: selected ?? this.selected,
        removed: removed ?? this.removed,
        quantity: quantity ?? this.quantity,
      );

  /// Tocco su un'opzione. Gruppo a scelta singola: sostituisce la scelta (e, se il gruppo è
  /// facoltativo, un secondo tocco la toglie). Gruppo multiplo: aggiunge solo sotto il
  /// massimo, un secondo tocco toglie.
  ProductChoice toggle(OptionGroup group, String optionId) {
    final current = selectedIn(group.id);
    Set<String> next;
    if (current.contains(optionId)) {
      if (group.single && group.required) return this;
      next = {...current}..remove(optionId);
    } else if (group.single) {
      next = {optionId};
    } else if (current.length >= group.maxSelect) {
      return this;
    } else {
      next = {...current, optionId};
    }
    return _copy(selected: {...selected, group.id: next});
  }

  /// Tocco su un ingrediente rimovibile («Senza cipolla»).
  ProductChoice toggleIngredient(String ingredientId) {
    final next = {...removed};
    if (!next.remove(ingredientId)) next.add(ingredientId);
    return _copy(removed: next);
  }

  ProductChoice withQuantity(int value) =>
      _copy(quantity: value.clamp(minQuantity, maxQuantity));

  /// Regole non rispettate (vuoto = si può aggiungere). Conta solo opzioni che esistono
  /// ancora nel gruppo.
  List<GroupProblem> validate(MenuProduct product) => [
        for (final g in product.groups)
          if (_count(g) < g.minSelect)
            GroupProblem(g.id, GroupProblemKind.tooFew, g.minSelect)
          else if (_count(g) > g.maxSelect)
            GroupProblem(g.id, GroupProblemKind.tooMany, g.maxSelect),
      ];

  bool isValid(MenuProduct product) =>
      quantity >= minQuantity && quantity <= maxQuantity && validate(product).isEmpty;

  int _count(OptionGroup g) => g.options.where((o) => isSelected(g.id, o.id)).length;

  /// Opzioni scelte, nell'ordine dei gruppi.
  List<MenuOption> selectedOptions(MenuProduct product) => [
        for (final g in product.groups)
          for (final o in g.options)
            if (isSelected(g.id, o.id)) o,
      ];

  /// Ingredienti tolti (solo quelli rimovibili del prodotto).
  List<Ingredient> removedIngredients(MenuProduct product) => [
        for (final i in product.ingredients)
          if (i.removable && removed.contains(i.id)) i,
      ];

  /// Prezzo di un pezzo: prezzo della sede + somma delle aggiunte scelte.
  int unitPriceCents(MenuProduct product) =>
      product.priceCents + selectedOptions(product).fold(0, (sum, o) => sum + o.extraPriceCents);

  /// `(prezzo + somma aggiunte) × quantità` (esempio canonico 8,00 + 1,50 + 1,00 + 2,00 =
  /// 12,50 per un pezzo).
  int linePriceCents(MenuProduct product) => unitPriceCents(product) * quantity;
}
