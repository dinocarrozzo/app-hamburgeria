import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../orders/order_models.dart' show LocationInfo;
import 'menu_models.dart';

/// Accesso al menu. Categorie, cancellazioni, prezzo per sede e assegnazioni passano
/// dalle tabelle (RLS: scrittura solo admin); il prodotto completo da `save_product`,
/// la disponibilità per sede da `set_product_availability` (admin o staff della sede).
abstract class MenuRepository {
  Future<List<Category>> categories();
  Future<List<Product>> products();
  Future<List<LocationInfo>> locations();
  Future<List<LocationProduct>> locationProducts();
  Future<void> saveCategory(CategoryDraft draft);
  Future<void> deleteCategory(String id);

  /// Restituisce l'id del prodotto salvato (RPC `save_product`).
  Future<String> saveProduct(ProductDraft draft);
  Future<void> deleteProduct(String id);
  Future<void> setAvailability(
      {required String locationId, required String productId, required bool available});

  /// `null` toglie l'override (vale il prezzo base).
  Future<void> setLocationPrice(
      {required String locationId, required String productId, int? priceOverrideCents});
  Future<void> assignToLocation({required String locationId, required String productId});
  Future<void> removeFromLocation({required String locationId, required String productId});
}

/// Sovrascritto in `main.dart` (e nei test).
final menuRepositoryProvider = Provider<MenuRepository>(
  (ref) => throw UnimplementedError('menuRepositoryProvider non sovrascritto'),
);

const _genericError = 'Operazione non riuscita. Riprova.';

const _errorMessages = {
  'invalid_payload': 'Dati del prodotto non validi',
  'invalid_price': 'Prezzo non valido',
  'invalid_group': 'Gruppo di aggiunte non valido: controlla minimo e massimo',
  'category_not_found': 'Categoria non trovata',
  'forbidden': 'Operazione non consentita',
  'product_not_in_location': 'Prodotto non presente in questa sede',
  'not_authenticated': 'Sessione scaduta: accedi di nuovo',
  'invalid_request': 'Richiesta non valida',
};

/// Messaggi italiani brevi per gli errori del menu; mai testo grezzo. Il codice 23503
/// (vincolo di chiave esterna) vale "La categoria contiene prodotti" solo per la
/// cancellazione di una categoria ([categoryDeletion]); altrove è un errore generico.
String describeMenuError(Object error, {bool categoryDeletion = false}) {
  if (error is! PostgrestException) return _genericError;
  if (categoryDeletion && error.code == '23503') return 'La categoria contiene prodotti';
  return _errorMessages[error.message.trim()] ?? _genericError;
}

class SupabaseMenuRepository implements MenuRepository {
  SupabaseMenuRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<List<Category>> categories() async {
    final rows = await _client
        .from('categories')
        .select('id, name, sort_order')
        .order('sort_order')
        .order('name');
    return [for (final r in rows) Category.fromJson(r)];
  }

  @override
  Future<List<Product>> products() async {
    final rows = await _client
        .from('products')
        .select('id, category_id, name, description, image_url, base_price, available, '
            'option_groups(id, name, min_select, max_select, options(id, name, extra_price, available)), '
            'product_ingredients(id, name, removable)')
        .order('name');
    return [for (final r in rows) Product.fromJson(r)];
  }

  @override
  Future<List<LocationInfo>> locations() async {
    final rows = await _client
        .from('locations')
        .select('id, name, orders_enabled, orders_supported')
        .order('name');
    return [for (final r in rows) LocationInfo.fromJson(r)];
  }

  @override
  Future<List<LocationProduct>> locationProducts() async {
    final rows = await _client
        .from('location_products')
        .select('location_id, product_id, price_override, available');
    return [for (final r in rows) LocationProduct.fromJson(r)];
  }

  @override
  Future<void> saveCategory(CategoryDraft draft) async {
    final id = draft.id;
    if (id == null) {
      await _client.from('categories').insert(draft.toRow());
    } else {
      await _expectRow(_client.from('categories').update(draft.toRow()).eq('id', id).select('id'));
    }
  }

  @override
  Future<void> deleteCategory(String id) =>
      _expectRow(_client.from('categories').delete().eq('id', id).select('id'));

  @override
  Future<String> saveProduct(ProductDraft draft) async {
    final id = await _client.rpc('save_product', params: {'p_product': draft.toJson()});
    return id as String;
  }

  @override
  Future<void> deleteProduct(String id) =>
      _expectRow(_client.from('products').delete().eq('id', id).select('id'));

  @override
  Future<void> setAvailability(
      {required String locationId, required String productId, required bool available}) async {
    await _client.rpc('set_product_availability', params: {
      'p_location_id': locationId,
      'p_product_id': productId,
      'p_available': available,
    });
  }

  @override
  Future<void> setLocationPrice(
      {required String locationId, required String productId, int? priceOverrideCents}) async {
    final rows = await _client
        .from('location_products')
        .update({
          'price_override': priceOverrideCents == null ? null : centsToJson(priceOverrideCents),
        })
        .eq('location_id', locationId)
        .eq('product_id', productId)
        .select('product_id');
    if (rows.isEmpty) {
      throw const PostgrestException(message: 'product_not_in_location', code: 'P0001');
    }
  }

  @override
  Future<void> assignToLocation({required String locationId, required String productId}) async {
    await _client.from('location_products').upsert(
      {'location_id': locationId, 'product_id': productId},
      onConflict: 'location_id,product_id',
      ignoreDuplicates: true,
    );
  }

  @override
  Future<void> removeFromLocation({required String locationId, required String productId}) async {
    await _expectRow(_client
        .from('location_products')
        .delete()
        .eq('location_id', locationId)
        .eq('product_id', productId)
        .select('product_id'));
  }

  /// Con RLS un UPDATE/DELETE senza permesso (o su una riga già sparita) tocca 0 righe
  /// senza errore: diventa un errore (messaggio generico) invece di un finto successo.
  Future<void> _expectRow(Future<List<Map<String, dynamic>>> request) async {
    final rows = await request;
    if (rows.isEmpty) throw StateError('nessuna riga modificata');
  }
}
