import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'menu_models.dart';

/// Lettura delle sedi e del menu per sede (tabelle pubbliche, RLS di 0001: anche gli
/// ospiti). Nessun tipo Supabase fuori da qui.
abstract class MenuRepository {
  /// Sedi per nome.
  Future<List<Location>> locations();

  /// Menu della sede, già filtrato e ordinato ([Menu.fromLocationProductRows]).
  Future<Menu> menu(String locationId);
}

class SupabaseMenuRepository implements MenuRepository {
  SupabaseMenuRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<List<Location>> locations() async {
    final rows = await _client
        .from('locations')
        .select('id, name, address, opening_hours, delivery_hours, orders_enabled, '
            'orders_supported, delivery_fee, min_lead_minutes, phone')
        .order('name', ascending: true);
    return [for (final r in rows) Location.fromJson(r)];
  }

  @override
  Future<Menu> menu(String locationId) async {
    // Una sola lettura annidata (piano C1); i filtri di disponibilità si applicano in
    // [Menu.fromLocationProductRows], così valgono uguali per la copia salvata.
    final rows = await _client
        .from('location_products')
        .select('price_override, available, '
            'products(id, name, description, image_url, base_price, available, '
            'categories(id, name, sort_order), '
            'option_groups(id, name, question, sort_order, min_select, max_select, options(id, name, extra_price, available)), '
            'product_ingredients(id, name, removable))')
        .eq('location_id', locationId);
    return Menu.fromLocationProductRows(locationId, rows);
  }
}

/// Sovrascritto in `main.dart` (e nei test).
final menuRepositoryProvider = Provider<MenuRepository>(
  (ref) => throw UnimplementedError('menuRepositoryProvider non sovrascritto'),
);
