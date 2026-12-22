/// Modelli del menu per l'app clienti (nessun tipo Supabase). Gli importi sono centesimi.
/// Ogni modello ha `toJson`/`fromJson` per la copia salvata sul telefono ([MenuCache]).
library;

import '../core/money.dart';

Map<String, dynamic>? _hours(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : null;

/// Sede (`locations`). Una sola riga per Lequile anche con due indirizzi stagionali:
/// l'indirizzo in vigore è quello del database (decisions §21).
class Location {
  const Location({
    required this.id,
    required this.name,
    this.address,
    this.openingHours = const {},
    this.deliveryHours,
    this.ordersEnabled = true,
    this.ordersSupported = true,
    this.deliveryFeeCents = 0,
    this.minLeadMinutes = 30,
    this.phone,
  });

  final String id;
  final String name;
  final String? address;

  /// Telefono della sede (0028), per «Prenota un tavolo»; null = non indicato.
  final String? phone;
  final Map<String, dynamic> openingHours;

  /// Orario di arrivo delle consegne (0021); null = vale l'orario di apertura.
  final Map<String, dynamic>? deliveryHours;
  final bool ordersEnabled;

  /// false = menu solo da consultare (Lecce, D13).
  final bool ordersSupported;
  final int deliveryFeeCents;
  final int minLeadMinutes;

  factory Location.fromJson(Map<String, dynamic> json) => Location(
        id: json['id'] as String,
        name: json['name'] as String,
        address: json['address'] as String?,
        openingHours: _hours(json['opening_hours']) ?? const {},
        deliveryHours: _hours(json['delivery_hours']),
        ordersEnabled: json['orders_enabled'] as bool? ?? true,
        ordersSupported: json['orders_supported'] as bool? ?? true,
        deliveryFeeCents: parseOptionalCents(json['delivery_fee']) ?? 0,
        minLeadMinutes: (json['min_lead_minutes'] as num?)?.toInt() ?? 30,
        phone: _phone(json['phone']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'address': address,
        'opening_hours': openingHours,
        'delivery_hours': deliveryHours,
        'orders_enabled': ordersEnabled,
        'orders_supported': ordersSupported,
        'delivery_fee': deliveryFeeCents / 100,
        'min_lead_minutes': minLeadMinutes,
        'phone': phone,
      };
}

/// Telefono senza spazi ai bordi; vuoto o non testo = null.
String? _phone(Object? v) {
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

class MenuOption {
  const MenuOption({required this.id, required this.name, this.extraPriceCents = 0});

  final String id;
  final String name;
  final int extraPriceCents;

  factory MenuOption.fromJson(Map<String, dynamic> json) => MenuOption(
        id: json['id'] as String,
        name: json['name'] as String,
        extraPriceCents: parseOptionalCents(json['extra_price']) ?? 0,
      );

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'extra_price': extraPriceCents / 100};
}

/// Gruppo di aggiunte: si scelgono da [minSelect] a [maxSelect] opzioni.
/// Domanda ripulita: testo vuoto o di soli spazi = nessuna domanda.
String? cleanQuestion(Object? value) {
  if (value is! String) return null;
  final t = value.trim();
  return t.isEmpty ? null : t;
}

class OptionGroup {
  const OptionGroup({
    required this.id,
    required this.name,
    required this.minSelect,
    required this.maxSelect,
    required this.options,
    this.question,
    this.sortOrder = 0,
  });

  final String id;
  final String name;

  /// Domanda da fare al cliente («Vuoi aggiungere salse?», 0027); null = si usa [name].
  final String? question;

  /// Posizione del gruppo nella scheda prodotto (0027); a parità vale l'ordine di prima.
  final int sortOrder;
  final int minSelect;
  final int maxSelect;

  /// Solo le opzioni disponibili.
  final List<MenuOption> options;

  bool get required => minSelect > 0;

  /// «Formato» a scelta singola obbligatoria con un'opzione a prezzo 0 (Normale/Single): quella
  /// opzione è scelta di default e non si può togliere, quindi per il cliente non è un obbligo.
  MenuOption? get defaultOption {
    if (!(single && required) || name.trim().toLowerCase() != 'formato') return null;
    for (final o in options) {
      if (o.extraPriceCents == 0) return o;
    }
    return null;
  }

  /// Titolo mostrato al cliente: la domanda se c'è, altrimenti il nome.
  String get title => question ?? name;

  /// Una sola scelta (le altre si deselezionano).
  bool get single => maxSelect == 1;

  factory OptionGroup.fromJson(Map<String, dynamic> json) => OptionGroup(
        id: json['id'] as String,
        name: json['name'] as String,
        question: cleanQuestion(json['question']),
        sortOrder: (json['sort_order'] as num?)?.toInt() ?? 0,
        minSelect: (json['min_select'] as num?)?.toInt() ?? 0,
        maxSelect: (json['max_select'] as num?)?.toInt() ?? 1,
        options: [
          for (final o in (json['options'] as List? ?? const []))
            MenuOption.fromJson(Map<String, dynamic>.from(o as Map)),
        ],
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'question': question,
        'sort_order': sortOrder,
        'min_select': minSelect,
        'max_select': maxSelect,
        'options': [for (final o in options) o.toJson()],
      };
}

class Ingredient {
  const Ingredient({required this.id, required this.name, this.removable = true});

  final String id;
  final String name;
  final bool removable;

  factory Ingredient.fromJson(Map<String, dynamic> json) => Ingredient(
        id: json['id'] as String,
        name: json['name'] as String,
        removable: json['removable'] as bool? ?? true,
      );

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'removable': removable};
}

/// Prodotto come si vende in UNA sede: [priceCents] è già il prezzo effettivo
/// (`price_override ?? base_price`).
class MenuProduct {
  const MenuProduct({
    required this.id,
    required this.categoryId,
    required this.name,
    this.description,
    this.imageUrl,
    required this.priceCents,
    this.groups = const [],
    this.ingredients = const [],
  });

  final String id;
  final String categoryId;
  final String name;
  final String? description;
  final String? imageUrl;
  final int priceCents;
  final List<OptionGroup> groups;
  final List<Ingredient> ingredients;

  List<Ingredient> get removableIngredients => [for (final i in ingredients) if (i.removable) i];

  factory MenuProduct.fromJson(Map<String, dynamic> json) => MenuProduct(
        id: json['id'] as String,
        categoryId: json['category_id'] as String,
        name: json['name'] as String,
        description: json['description'] as String?,
        imageUrl: json['image_url'] as String?,
        priceCents: parseCents(json['price']),
        groups: [
          for (final g in (json['groups'] as List? ?? const []))
            OptionGroup.fromJson(Map<String, dynamic>.from(g as Map)),
        ],
        ingredients: [
          for (final i in (json['ingredients'] as List? ?? const []))
            Ingredient.fromJson(Map<String, dynamic>.from(i as Map)),
        ],
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'category_id': categoryId,
        'name': name,
        'description': description,
        'image_url': imageUrl,
        'price': priceCents / 100,
        'groups': [for (final g in groups) g.toJson()],
        'ingredients': [for (final i in ingredients) i.toJson()],
      };
}

class MenuCategory {
  const MenuCategory({required this.id, required this.name, this.sortOrder = 0, this.products = const []});

  final String id;
  final String name;
  final int sortOrder;
  final List<MenuProduct> products;

  factory MenuCategory.fromJson(Map<String, dynamic> json) => MenuCategory(
        id: json['id'] as String,
        name: json['name'] as String,
        sortOrder: (json['sort_order'] as num?)?.toInt() ?? 0,
        products: [
          for (final p in (json['products'] as List? ?? const []))
            MenuProduct.fromJson(Map<String, dynamic>.from(p as Map)),
        ],
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'sort_order': sortOrder,
        'products': [for (final p in products) p.toJson()],
      };
}

/// Menu di una sede: categorie (per `sort_order`, nome) con i prodotti (per nome).
class Menu {
  const Menu({required this.locationId, required this.categories});

  final String locationId;
  final List<MenuCategory> categories;

  bool get isEmpty => categories.every((c) => c.products.isEmpty);

  MenuProduct? product(String id) {
    for (final c in categories) {
      for (final p in c.products) {
        if (p.id == id) return p;
      }
    }
    return null;
  }

  factory Menu.fromJson(Map<String, dynamic> json) => Menu(
        locationId: json['location_id'] as String,
        categories: [
          for (final c in (json['categories'] as List? ?? const []))
            MenuCategory.fromJson(Map<String, dynamic>.from(c as Map)),
        ],
      );

  Map<String, dynamic> toJson() => {
        'location_id': locationId,
        'categories': [for (final c in categories) c.toJson()],
      };

  /// Menu da una lettura annidata di `location_products` (piano C1): righe con
  /// `price_override`, `available` e `products(..., categories(...), option_groups(...,
  /// options(...)), product_ingredients(...))`. Scarta i prodotti non disponibili nella
  /// sede o in generale e le opzioni non disponibili; un gruppo facoltativo rimasto senza
  /// opzioni sparisce (uno obbligatorio resta: il prodotto non si potrà aggiungere).
  /// Gruppi: prima gli obbligatori, poi per nome (la tabella non ha un ordine); opzioni
  /// per prezzo e nome; ingredienti per nome.
  factory Menu.fromLocationProductRows(String locationId, List<Map<String, dynamic>> rows) {
    final categories = <String, MenuCategory>{};
    final products = <String, List<MenuProduct>>{};
    for (final row in rows) {
      if (row['available'] != true) continue;
      final p = row['products'];
      if (p is! Map || p['available'] != true) continue;
      final c = p['categories'];
      if (c is! Map) continue;
      final categoryId = c['id'] as String;
      categories.putIfAbsent(
        categoryId,
        () => MenuCategory(
          id: categoryId,
          name: c['name'] as String,
          sortOrder: (c['sort_order'] as num?)?.toInt() ?? 0,
        ),
      );
      final groups = <OptionGroup>[];
      for (final g in (p['option_groups'] as List? ?? const [])) {
        final options = [
          for (final o in ((g as Map)['options'] as List? ?? const []))
            if ((o as Map)['available'] == true) MenuOption.fromJson(Map<String, dynamic>.from(o)),
        ]..sort((a, b) {
            final byPrice = a.extraPriceCents.compareTo(b.extraPriceCents);
            return byPrice != 0 ? byPrice : _byName(a.name, a.id, b.name, b.id);
          });
        final group = OptionGroup(
          id: g['id'] as String,
          name: g['name'] as String,
          question: cleanQuestion(g['question']),
          sortOrder: (g['sort_order'] as num?)?.toInt() ?? 0,
          minSelect: (g['min_select'] as num?)?.toInt() ?? 0,
          maxSelect: (g['max_select'] as num?)?.toInt() ?? 1,
          options: options,
        );
        if (options.isEmpty && !group.required) continue;
        groups.add(group);
      }
      groups.sort((a, b) {
        if (a.sortOrder != b.sortOrder) return a.sortOrder.compareTo(b.sortOrder);
        if (a.required != b.required) return a.required ? -1 : 1;
        return _byName(a.name, a.id, b.name, b.id);
      });
      final ingredients = [
        for (final i in (p['product_ingredients'] as List? ?? const []))
          Ingredient.fromJson(Map<String, dynamic>.from(i as Map)),
      ]..sort((a, b) => _byName(a.name, a.id, b.name, b.id));
      products.putIfAbsent(categoryId, () => []).add(MenuProduct(
            id: p['id'] as String,
            categoryId: categoryId,
            name: p['name'] as String,
            description: p['description'] as String?,
            imageUrl: p['image_url'] as String?,
            priceCents: parseOptionalCents(row['price_override']) ?? parseCents(p['base_price']),
            groups: groups,
            ingredients: ingredients,
          ));
    }
    final sorted = categories.values.toList()
      ..sort((a, b) {
        final byOrder = a.sortOrder.compareTo(b.sortOrder);
        return byOrder != 0 ? byOrder : _byName(a.name, a.id, b.name, b.id);
      });
    return Menu(locationId: locationId, categories: [
      for (final c in sorted)
        MenuCategory(
          id: c.id,
          name: c.name,
          sortOrder: c.sortOrder,
          products: products[c.id]!..sort((a, b) => _byName(a.name, a.id, b.name, b.id)),
        ),
    ]);
  }
}

int _byName(String a, String aId, String b, String bId) {
  final byName = a.toLowerCase().compareTo(b.toLowerCase());
  return byName != 0 ? byName : aId.compareTo(bId);
}
