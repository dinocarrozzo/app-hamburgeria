/// Modelli del menu letti da PostgREST e bozze inviate al database.
/// Gli importi sono in centesimi (`numeric(8,2)` lato server).
library;

import '../orders/order_models.dart' show parseCents;

int _parseInt(Object? value) => switch (value) {
      int v => v,
      num v when v == v.truncate() => v.toInt(),
      String v => int.tryParse(v.trim()) ?? (throw FormatException('Intero non valido: $v')),
      _ => throw FormatException('Intero non valido: $value'),
    };

int? _parseOptionalCents(Object? value) => value == null ? null : parseCents(value);

/// Testo facoltativo: null, vuoto o solo spazi diventano null.
String? _optionalText(Object? value) {
  if (value is! String) return null;
  final t = value.trim();
  return t.isEmpty ? null : t;
}

List<Map<String, dynamic>> _rows(Object? value) => [
      for (final r in (value as List? ?? const [])) Map<String, dynamic>.from(r as Map),
    ];

int _byName(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());

/// Importo come numero JSON con al massimo 2 decimali (intero se senza centesimi).
num centsToJson(int cents) => cents % 100 == 0 ? cents ~/ 100 : cents / 100;

/// Prezzo inserito a mano: "8", "8,5", "8.50" (virgola o punto, al massimo 2 decimali,
/// nessun separatore delle migliaia, non negativo, sotto 1.000.000). Centesimi o null.
int? parsePrice(String input) {
  final m = RegExp(r'^(\d{1,6})(?:[.,](\d{1,2}))?$').firstMatch(input.trim());
  if (m == null) return null;
  final cents = int.parse(m.group(1)!) * 100 + int.parse((m.group(2) ?? '0').padRight(2, '0'));
  return cents;
}

/// Centesimi nel formato dei campi di testo: "8,50".
String formatPriceInput(int cents) => '${cents ~/ 100},${(cents % 100).toString().padLeft(2, '0')}';

class Category {
  const Category({required this.id, required this.name, this.sortOrder = 0});

  final String id;
  final String name;
  final int sortOrder;

  factory Category.fromJson(Map<String, dynamic> json) => Category(
        id: json['id'] as String,
        name: json['name'] as String,
        sortOrder: json['sort_order'] == null ? 0 : _parseInt(json['sort_order']),
      );
}

class OptionItem {
  const OptionItem({
    required this.id,
    required this.name,
    required this.extraPriceCents,
    this.available = true,
  });

  final String id;
  final String name;
  final int extraPriceCents;
  final bool available;

  factory OptionItem.fromJson(Map<String, dynamic> json) => OptionItem(
        id: json['id'] as String,
        name: json['name'] as String,
        extraPriceCents: parseCents(json['extra_price']),
        available: json['available'] != false,
      );
}

String? _cleanQuestion(Object? value) {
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
    this.options = const [],
    this.question,
  });

  final String id;
  final String name;

  /// Domanda mostrata ai clienti («Vuoi aggiungere salse?», 0027); null = si usa il nome.
  final String? question;
  final int minSelect;
  final int maxSelect;
  final List<OptionItem> options;

  factory OptionGroup.fromJson(Map<String, dynamic> json) => OptionGroup(
        id: json['id'] as String,
        name: json['name'] as String,
        question: _cleanQuestion(json['question']),
        minSelect: _parseInt(json['min_select']),
        maxSelect: _parseInt(json['max_select']),
        options: List.unmodifiable(
            [for (final o in _rows(json['options'])) OptionItem.fromJson(o)]
              ..sort((a, b) => _byName(a.name, b.name))),
      );
}

class Ingredient {
  const Ingredient({required this.id, required this.name, this.removable = true});

  final String id;
  final String name;
  final bool removable;

  factory Ingredient.fromJson(Map<String, dynamic> json) => Ingredient(
        id: json['id'] as String,
        name: json['name'] as String,
        removable: json['removable'] != false,
      );
}

class Product {
  const Product({
    required this.id,
    required this.categoryId,
    required this.name,
    this.description,
    this.imageUrl,
    required this.basePriceCents,
    this.available = true,
    this.groups = const [],
    this.ingredients = const [],
  });

  final String id;
  final String categoryId;
  final String name;
  final String? description;
  final String? imageUrl;
  final int basePriceCents;

  /// Disponibilità generale (tutte le sedi); l'interruttore per sede è in [LocationProduct].
  final bool available;
  final List<OptionGroup> groups;
  final List<Ingredient> ingredients;

  /// Gruppi, opzioni e ingredienti non hanno un ordine nel database: ordinati per nome.
  factory Product.fromJson(Map<String, dynamic> json) => Product(
        id: json['id'] as String,
        categoryId: json['category_id'] as String,
        name: json['name'] as String,
        description: _optionalText(json['description']),
        imageUrl: _optionalText(json['image_url']),
        basePriceCents: parseCents(json['base_price']),
        available: json['available'] != false,
        groups: List.unmodifiable(
            [for (final g in _rows(json['option_groups'])) OptionGroup.fromJson(g)]
              ..sort((a, b) => _byName(a.name, b.name))),
        ingredients: List.unmodifiable(
            [for (final i in _rows(json['product_ingredients'])) Ingredient.fromJson(i)]
              ..sort((a, b) => _byName(a.name, b.name))),
      );
}

/// Riga di `location_products`: il prodotto è nel menu della sede.
class LocationProduct {
  const LocationProduct({
    required this.locationId,
    required this.productId,
    this.priceOverrideCents,
    this.available = true,
  });

  final String locationId;
  final String productId;
  final int? priceOverrideCents;
  final bool available;

  factory LocationProduct.fromJson(Map<String, dynamic> json) => LocationProduct(
        locationId: json['location_id'] as String,
        productId: json['product_id'] as String,
        priceOverrideCents: _parseOptionalCents(json['price_override']),
        available: json['available'] != false,
      );

  LocationProduct copyWith({bool? available}) => LocationProduct(
        locationId: locationId,
        productId: productId,
        priceOverrideCents: priceOverrideCents,
        available: available ?? this.available,
      );

  /// Prezzo effettivo nella sede: override se presente, altrimenti il prezzo base.
  int effectivePriceCents(Product product) => priceOverrideCents ?? product.basePriceCents;
}

class CategoryDraft {
  const CategoryDraft({this.id, required this.name, this.sortOrder = 0});

  final String? id;
  final String name;
  final int sortOrder;

  Map<String, dynamic> toRow() => {'name': name.trim(), 'sort_order': sortOrder};
}

class OptionDraft {
  const OptionDraft({this.id, required this.name, required this.extraPriceCents, this.available = true});

  final String? id;
  final String name;
  final int extraPriceCents;
  final bool available;

  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        'name': name.trim(),
        'extra_price': centsToJson(extraPriceCents),
        'available': available,
      };
}

class GroupDraft {
  const GroupDraft({
    this.id,
    required this.name,
    required this.minSelect,
    required this.maxSelect,
    this.options = const [],
    this.question,
  });

  final String? id;
  final String name;

  /// Domanda facoltativa; vuota = `null` (sempre inviata, così il pannello può anche cancellarla).
  final String? question;
  final int minSelect;
  final int maxSelect;
  final List<OptionDraft> options;

  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        'name': name.trim(),
        'question': (question?.trim().isEmpty ?? true) ? null : question!.trim(),
        'min_select': minSelect,
        'max_select': maxSelect,
        'options': [for (final o in options) o.toJson()],
      };
}

class IngredientDraft {
  const IngredientDraft({this.id, required this.name, this.removable = true});

  final String? id;
  final String name;
  final bool removable;

  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        'name': name.trim(),
        'removable': removable,
      };
}

/// Bozza per l'RPC `save_product`: ids presenti in modifica, assenti in creazione.
class ProductDraft {
  const ProductDraft({
    this.id,
    required this.categoryId,
    required this.name,
    this.description,
    this.imageUrl,
    required this.basePriceCents,
    this.available = true,
    this.groups = const [],
    this.ingredients = const [],
  });

  final String? id;
  final String categoryId;
  final String name;
  final String? description;
  final String? imageUrl;
  final int basePriceCents;
  final bool available;
  final List<GroupDraft> groups;
  final List<IngredientDraft> ingredients;

  /// Forma esatta di `p_product` (decisions §2 "Admin SQL aggiuntivo (menu)").
  Map<String, dynamic> toJson() {
    final description = _optionalText(this.description);
    final imageUrl = _optionalText(this.imageUrl);
    return {
      if (id != null) 'id': id,
      'category_id': categoryId,
      'name': name.trim(),
      'description': ?description,
      'image_url': ?imageUrl,
      'base_price': centsToJson(basePriceCents),
      'available': available,
      'groups': [for (final g in groups) g.toJson()],
      'ingredients': [for (final i in ingredients) i.toJson()],
    };
  }
}
