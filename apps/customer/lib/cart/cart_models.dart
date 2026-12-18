/// Carrello locale (piano D2): una sede per carrello, righe con aggiunte, ingredienti
/// tolti e quantità. Gli importi sono centesimi e solo INDICATIVI: il totale vero lo
/// calcola `place_order` (decisions §2 «0003»). Funzioni pure, nessun tipo Supabase.
library;

import '../menu/menu_models.dart';
import '../menu/product_choice.dart';

class CartOption {
  const CartOption({required this.id, required this.name, this.priceCents = 0});

  final String id;
  final String name;
  final int priceCents;

  factory CartOption.fromJson(Map<String, dynamic> json) => CartOption(
        id: json['id'] as String,
        name: json['name'] as String,
        priceCents: (json['price_cents'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'price_cents': priceCents};
}

class CartIngredient {
  const CartIngredient({required this.id, required this.name});

  final String id;
  final String name;

  factory CartIngredient.fromJson(Map<String, dynamic> json) =>
      CartIngredient(id: json['id'] as String, name: json['name'] as String);

  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}

/// Una riga del carrello. [unitPriceCents] è il prezzo del prodotto nella sede SENZA
/// aggiunte (le aggiunte sono in [options]).
class CartLine {
  const CartLine({
    required this.productId,
    required this.name,
    required this.unitPriceCents,
    required this.quantity,
    this.options = const [],
    this.removedIngredients = const [],
  });

  static const maxQuantity = ProductChoice.maxQuantity;

  final String productId;
  final String name;
  final int unitPriceCents;
  final int quantity;
  final List<CartOption> options;
  final List<CartIngredient> removedIngredients;

  /// Stessa riga = stesso prodotto con le stesse aggiunte e gli stessi ingredienti tolti
  /// (in qualunque ordine): aggiungerla di nuovo ne aumenta la quantità.
  String get identity {
    final o = [for (final x in options) x.id]..sort();
    final r = [for (final x in removedIngredients) x.id]..sort();
    return '$productId|${o.join(',')}|${r.join(',')}';
  }

  int get eachCents => unitPriceCents + options.fold(0, (s, o) => s + o.priceCents);

  int get totalCents => eachCents * quantity;

  CartLine copyWith({int? quantity, int? unitPriceCents, String? name, List<CartOption>? options}) => CartLine(
        productId: productId,
        name: name ?? this.name,
        unitPriceCents: unitPriceCents ?? this.unitPriceCents,
        quantity: quantity ?? this.quantity,
        options: options ?? this.options,
        removedIngredients: removedIngredients,
      );

  factory CartLine.fromJson(Map<String, dynamic> json) => CartLine(
        productId: json['product_id'] as String,
        name: json['name'] as String,
        unitPriceCents: (json['unit_price_cents'] as num).toInt(),
        quantity: (json['quantity'] as num).toInt(),
        options: [
          for (final o in (json['options'] as List? ?? const []))
            CartOption.fromJson(Map<String, dynamic>.from(o as Map)),
        ],
        removedIngredients: [
          for (final i in (json['removed'] as List? ?? const []))
            CartIngredient.fromJson(Map<String, dynamic>.from(i as Map)),
        ],
      );

  Map<String, dynamic> toJson() => {
        'product_id': productId,
        'name': name,
        'unit_price_cents': unitPriceCents,
        'quantity': quantity,
        'options': [for (final o in options) o.toJson()],
        'removed': [for (final i in removedIngredients) i.toJson()],
      };

  /// Riga come la vuole `place_order` (`p_items`).
  Map<String, dynamic> toOrderItem() => {
        'product_id': productId,
        'quantity': quantity,
        'option_ids': [for (final o in options) o.id],
        'removed_ingredient_ids': [for (final i in removedIngredients) i.id],
      };
}

/// Carrello di UNA sede ([locationId] null = vuoto).
class Cart {
  const Cart({this.locationId, this.locationName, this.lines = const []});

  static const empty = Cart();

  /// Righe massime accettate da `place_order` (`too_many_items`).
  static const maxLines = 50;

  /// Formato della copia sul telefono.
  static const formatVersion = 1;

  final String? locationId;
  final String? locationName;
  final List<CartLine> lines;

  bool get isEmpty => lines.isEmpty;

  int get itemCount => lines.fold(0, (s, l) => s + l.quantity);

  int get subtotalCents => lines.fold(0, (s, l) => s + l.totalCents);

  factory Cart.fromJson(Map<String, dynamic> json) {
    if (json['version'] != formatVersion) return empty;
    final lines = [
      for (final l in (json['lines'] as List? ?? const [])) CartLine.fromJson(Map<String, dynamic>.from(l as Map)),
    ];
    if (lines.isEmpty) return empty;
    return Cart(
      locationId: json['location_id'] as String?,
      locationName: json['location_name'] as String?,
      lines: lines,
    );
  }

  Map<String, dynamic> toJson() => {
        'version': formatVersion,
        'location_id': locationId,
        'location_name': locationName,
        'lines': [for (final l in lines) l.toJson()],
      };
}

/// Esito della riconciliazione con il menu attuale.
class Reconciled {
  const Reconciled(this.cart, this.removedNames, {this.pricesChanged = false});

  final Cart cart;

  /// Nomi delle righe tolte perché il prodotto o le sue scelte non ci sono più.
  final List<String> removedNames;
  final bool pricesChanged;

  bool get changed => removedNames.isNotEmpty || pricesChanged;
}

/// Riconcilia [cart] con il menu attuale della sua sede (piano D2): si tolgono le righe
/// il cui prodotto non c'è più (o non è disponibile), con aggiunte o ingredienti tolti
/// spariti, o che non rispettano più i gruppi obbligatori; i prezzi si ricalcolano dal menu.
Reconciled reconcileCart(Cart cart, Menu menu) {
  if (cart.isEmpty || cart.locationId != menu.locationId) return Reconciled(cart, const []);
  final kept = <CartLine>[];
  final removed = <String>[];
  var pricesChanged = false;
  for (final line in cart.lines) {
    final p = menu.product(line.productId);
    if (p == null) {
      removed.add(line.name);
      continue;
    }
    final menuOptions = {
      for (final g in p.groups)
        for (final o in g.options) o.id: (g, o),
    };
    final removable = {for (final i in p.removableIngredients) i.id};
    final optionsOk = line.options.every((o) => menuOptions.containsKey(o.id));
    final ingredientsOk = line.removedIngredients.every((i) => removable.contains(i.id));
    if (!optionsOk || !ingredientsOk) {
      removed.add(line.name);
      continue;
    }
    final selected = <String, Set<String>>{};
    for (final o in line.options) {
      final g = menuOptions[o.id]!.$1;
      (selected[g.id] ??= {}).add(o.id);
    }
    final choice = ProductChoice(selected: selected);
    if (choice.validate(p).isNotEmpty) {
      removed.add(line.name);
      continue;
    }
    final newOptions = [
      for (final o in line.options)
        CartOption(id: o.id, name: menuOptions[o.id]!.$2.name, priceCents: menuOptions[o.id]!.$2.extraPriceCents),
    ];
    final updated = line.copyWith(unitPriceCents: p.priceCents, name: p.name, options: newOptions);
    if (updated.eachCents != line.eachCents) pricesChanged = true;
    kept.add(updated);
  }
  final next = kept.isEmpty
      ? Cart.empty
      : Cart(locationId: cart.locationId, locationName: cart.locationName, lines: kept);
  return Reconciled(next, removed, pricesChanged: pricesChanged);
}
