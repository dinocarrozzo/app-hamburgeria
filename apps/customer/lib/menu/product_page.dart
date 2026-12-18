import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../cart/add_to_cart.dart';
import '../cart/cart_controller.dart';
import '../cart/cart_count.dart';
import '../core/load_errors.dart';
import '../core/money.dart';
import '../core/current_time.dart';
import '../widgets/price_text.dart';
import '../widgets/remote_image.dart';
import '../widgets/home_fallback.dart';
import '../widgets/states.dart';
import 'location_status.dart';
import 'menu_models.dart';
import 'product_choice.dart';
import 'product_lookup.dart';

const allergyNotice = 'Per allergie e intolleranze avvisa il personale';

/// Scheda prodotto (`/product/:id?location=<id>`, piano C2).
class ProductPage extends ConsumerWidget {
  const ProductPage({super.key, required this.productId, this.locationId});

  final String productId;
  final String? locationId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = (productId, locationId);
    final found = ref.watch(productLookupProvider(key));
    return HomeOnBack(
      child: found.when(
        loading: () => Scaffold(
          appBar: AppBar(leading: homeLeading(context), title: const Text('Prodotto')),
          body: const LoadingView(),
        ),
        error: (e, _) => Scaffold(
          appBar: AppBar(leading: homeLeading(context), title: const Text('Prodotto')),
          body: ErrorView(message: describeLoadError(e), onRetry: () => ref.invalidate(productLookupProvider(key))),
        ),
        data: (p) => p == null
            ? Scaffold(
                appBar: AppBar(leading: homeLeading(context), title: const Text('Prodotto')),
                body: const EmptyView(message: 'Questo prodotto non è più disponibile', icon: Icons.no_food_outlined),
              )
            : _ProductView(key: ValueKey('${p.location.id}/${p.product.id}'), found: p),
      ),
    );
  }
}

class _ProductView extends ConsumerStatefulWidget {
  const _ProductView({super.key, required this.found});

  final ProductInLocation found;

  @override
  ConsumerState<_ProductView> createState() => _ProductViewState();
}

class _ProductViewState extends ConsumerState<_ProductView> {
  ProductChoice _choice = const ProductChoice();
  bool _adding = false;

  MenuProduct get _product => widget.found.product;

  Future<void> _add() async {
    if (_adding || !_choice.isValid(_product)) return;
    setState(() => _adding = true);
    final p = _product;
    final selection = ProductSelection(
      locationId: widget.found.location.id,
      locationName: widget.found.location.name,
      productId: p.id,
      name: p.name,
      unitPriceCents: _choice.unitPriceCents(p),
      quantity: _choice.quantity,
      options: [for (final o in _choice.selectedOptions(p)) (id: o.id, name: o.name, priceCents: o.extraPriceCents)],
      removedIngredients: [for (final i in _choice.removedIngredients(p)) (id: i.id, name: i.name)],
    );
    final add = ref.read(addToCartProvider);
    Future<AddToCartResult> attempt({bool replace = false}) async {
      try {
        return await add(selection, replaceCart: replace);
      } catch (_) {
        return AddToCartResult.unavailable;
      }
    }

    var result = await attempt();
    if (result == AddToCartResult.otherLocation && mounted) {
      final other = ref.read(cartProvider).locationName;
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(other == null ? 'Svuotare il carrello?' : 'Svuotare il carrello di $other?'),
          content: Text('Un carrello contiene prodotti di una sola sede. '
              'Per aggiungere questo prodotto di ${widget.found.location.name} '
              'il carrello attuale verrà svuotato.'),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('No, tienilo')),
            FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Svuota e aggiungi')),
          ],
        ),
      );
      result = ok == true ? await attempt(replace: true) : AddToCartResult.otherLocation;
    }
    if (!mounted) return;
    setState(() => _adding = false);
    final messenger = ScaffoldMessenger.of(context);
    switch (result) {
      case AddToCartResult.added:
        messenger.showSnackBar(const SnackBar(content: Text('Aggiunto al carrello')));
        if (context.canPop()) context.pop();
      case AddToCartResult.otherLocation:
        messenger.showSnackBar(const SnackBar(content: Text('Carrello lasciato com\'era')));
      case AddToCartResult.full:
        messenger.showSnackBar(const SnackBar(
          content: Text('Il carrello è pieno: al massimo 50 righe e 20 pezzi per riga'),
        ));
      case AddToCartResult.unavailable:
        messenger.showSnackBar(
          const SnackBar(content: Text('Non siamo riusciti ad aggiungerlo al carrello. Riprova.')),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _product;
    final location = widget.found.location;
    final status = locationStatus(location, ref.watch(currentTimeProvider));
    final theme = Theme.of(context);
    final problems = _choice.validate(p);
    // Un gruppo obbligatorio rimasto senza opzioni non si può soddisfare: non si chiede di
    // scegliere, si dice che il prodotto ora non è disponibile.
    final blocked = p.groups.any((g) => g.required && g.options.isEmpty);
    final missing = [
      for (final g in p.groups)
        if (problems.any((x) => x.groupId == g.id)) g.name,
    ];
    final removable = p.removableIngredients;
    return Scaffold(
      appBar: AppBar(leading: homeLeading(context), title: Text(p.name), actions: const [CartButton()]),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          RemoteImage(url: p.imageUrl, semanticLabel: 'Foto di ${p.name}', height: 200, width: double.infinity),
          const SizedBox(height: 16),
          Text(p.name, style: theme.textTheme.headlineSmall),
          const SizedBox(height: 4),
          Text(location.name, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 4),
          PriceText(p.priceCents, style: theme.textTheme.titleMedium),
          if (p.description != null && p.description!.trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(p.description!),
          ],
          const SizedBox(height: 12),
          const NoticeCard(key: Key('allergy-notice'), text: allergyNotice, icon: Icons.health_and_safety_outlined),
          if (status.orderingNotice != null) ...[
            const SizedBox(height: 8),
            NoticeCard(key: Key('product-notice-${status.ordering.name}'), text: status.orderingNotice!),
          ],
          if (widget.found.staleNotice != null) ...[
            const SizedBox(height: 8),
            NoticeCard(key: const Key('product-stale'), text: widget.found.staleNotice!, icon: Icons.cloud_off),
          ],
          for (final g in p.groups) ...[
            const SizedBox(height: 16),
            _GroupSection(
              group: g,
              choice: _choice,
              problem: problems.where((x) => x.groupId == g.id).firstOrNull,
              readOnly: status.ordering == OrderingState.readOnly,
              onToggle: (id) => setState(() => _choice = _choice.toggle(g, id)),
            ),
          ],
          if (removable.isNotEmpty && status.ordering != OrderingState.readOnly) ...[
            const SizedBox(height: 16),
            Text('Togli ingredienti', style: theme.textTheme.titleMedium),
            for (final i in removable)
              CheckboxListTile(
                key: Key('ingredient-${i.id}'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _choice.removed.contains(i.id),
                title: Text('Senza ${ingredientPhrase(i.name)}'),
                onChanged: (_) => setState(() => _choice = _choice.toggleIngredient(i.id)),
              ),
          ] else if (p.ingredients.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('Ingredienti', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(p.ingredients.map((i) => i.name).join(', ')),
          ],
          const SizedBox(height: 24),
        ],
      ),
      // Sede di sola consultazione: nessun pulsante d'ordine, nemmeno disattivato.
      bottomNavigationBar: status.ordering == OrderingState.readOnly
          ? null
          : _AddBar(
              choice: _choice,
              product: p,
              missing: missing,
              blocked: blocked,
              enabled: status.canOrder && !_adding && problems.isEmpty,
              onQuantity: (q) => setState(() => _choice = _choice.withQuantity(q)),
              onAdd: _add,
            ),
    );
  }
}

/// Nome dell'ingrediente dopo «Senza»: abbassa solo l'iniziale di una parola normale
/// («Cipolla rossa» -> «cipolla rossa») e lascia le sigle («BBQ», «Salsa BBQ» -> «salsa BBQ»).
String ingredientPhrase(String name) {
  final n = name.trim();
  if (n.length < 2) return n;
  final second = n[1];
  if (second.toUpperCase() == second && second.toLowerCase() != second) return n;
  return n[0].toLowerCase() + n.substring(1);
}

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

class _GroupSection extends StatelessWidget {
  const _GroupSection({
    required this.group,
    required this.choice,
    required this.problem,
    required this.readOnly,
    required this.onToggle,
  });

  final OptionGroup group;
  final ProductChoice choice;
  final GroupProblem? problem;
  final bool readOnly;
  final ValueChanged<String> onToggle;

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
    final g = group;
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(g.name, style: theme.textTheme.titleMedium),
        if (!readOnly)
          Text(
            groupRuleText(g),
            key: Key('group-rule-${g.id}'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: problem != null && g.required ? theme.colorScheme.error : null,
              fontWeight: g.required ? FontWeight.w600 : null,
            ),
          ),
      ],
    );
    if (readOnly) {
      // Solo consultazione: si vedono le aggiunte e i prezzi, senza controlli di scelta.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          for (final o in g.options) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: _optionTitle(o)),
        ],
      );
    }
    if (g.options.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const Padding(padding: EdgeInsets.only(top: 6), child: Text('Al momento non disponibile')),
        ],
      );
    }
    if (g.single && g.required) {
      final value = choice.selectedIn(g.id).firstOrNull;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          RadioGroup<String>(
            groupValue: value,
            onChanged: (v) {
              if (v != null) onToggle(v);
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
          ),
        ],
      );
    }
    final atMax = !g.single && choice.selectedIn(g.id).length >= g.maxSelect;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        for (final o in g.options)
          CheckboxListTile(
            key: Key('option-${o.id}'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: choice.isSelected(g.id, o.id),
            title: _optionTitle(o),
            onChanged: atMax && !choice.isSelected(g.id, o.id) ? null : (_) => onToggle(o.id),
          ),
      ],
    );
  }
}

class _AddBar extends StatelessWidget {
  const _AddBar({
    required this.choice,
    required this.product,
    required this.missing,
    required this.blocked,
    required this.enabled,
    required this.onQuantity,
    required this.onAdd,
  });

  final ProductChoice choice;
  final MenuProduct product;
  final List<String> missing;
  final bool blocked;
  final bool enabled;
  final ValueChanged<int> onQuantity;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final q = choice.quantity;
    return SafeArea(
      child: Material(
        elevation: 8,
        color: theme.colorScheme.surface,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        key: const Key('qty-minus'),
                        tooltip: 'Diminuisci quantità',
                        onPressed: q > ProductChoice.minQuantity ? () => onQuantity(q - 1) : null,
                        icon: const Icon(Icons.remove_circle_outline),
                      ),
                      Text(
                        '$q',
                        key: const Key('qty-value'),
                        semanticsLabel: 'Quantità $q',
                        style: theme.textTheme.titleMedium,
                      ),
                      IconButton(
                        key: const Key('qty-plus'),
                        tooltip: 'Aumenta quantità',
                        onPressed: q < ProductChoice.maxQuantity ? () => onQuantity(q + 1) : null,
                        icon: const Icon(Icons.add_circle_outline),
                      ),
                    ],
                  ),
                  PriceText(
                    choice.linePriceCents(product),
                    key: const Key('line-price'),
                    prefix: 'Totale indicativo ',
                    style: theme.textTheme.titleMedium,
                  ),
                ],
              ),
              if (blocked)
                const Padding(
                  padding: EdgeInsets.only(bottom: 4),
                  child: Text('Prodotto non disponibile al momento', key: Key('product-blocked')),
                )
              else if (missing.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('Scegli: ${missing.join(', ')}', key: const Key('missing-groups')),
                ),
              Text('Il totale definitivo te lo conferma il locale all’invio.', style: theme.textTheme.bodySmall),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const Key('add-to-cart'),
                onPressed: enabled ? onAdd : null,
                icon: const Icon(Icons.add_shopping_cart),
                label: const Text('Aggiungi al carrello'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
