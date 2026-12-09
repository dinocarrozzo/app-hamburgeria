import 'dart:async';

import 'package:admin/auth/role_provider.dart';
import 'package:admin/menu/menu_models.dart';
import 'package:admin/menu/menu_page.dart';
import 'package:admin/menu/menu_repository.dart';
import 'package:admin/orders/order_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

PostgrestException pgCode(String message, {String code = 'P0001'}) =>
    PostgrestException(message: message, code: code);

const lequile = LocationInfo(id: 'loc-1', name: 'Lequile', ordersEnabled: true, ordersSupported: true);
const lecce = LocationInfo(id: 'loc-2', name: 'Lecce', ordersEnabled: false, ordersSupported: false);

final panini = Category.fromJson({'id': 'cat-1', 'name': 'Panini', 'sort_order': 1});
final bevande = Category.fromJson({'id': 'cat-2', 'name': 'Bevande', 'sort_order': '2'});

/// p-1 Classic (Lequile senza override, Lecce 9,00 esaurito), p-2 Cola (Lequile 3,00),
/// p-3 Speciale (solo Lecce).
final classic = Product.fromJson({
  'id': 'p-1',
  'category_id': 'cat-1',
  'name': 'Classic',
  'description': 'Il nostro classico',
  'base_price': '8.00',
  'available': true,
  'option_groups': [
    {
      'id': 'g-1',
      'name': 'Extra',
      'min_select': 0,
      'max_select': 2,
      'options': [
        {'id': 'o-1', 'name': 'bacon', 'extra_price': '1.50', 'available': true},
        {'id': 'o-2', 'name': 'uovo', 'extra_price': 1, 'available': false},
      ],
    },
  ],
  'product_ingredients': [
    {'id': 'i-1', 'name': 'cipolla', 'removable': true},
    {'id': 'i-2', 'name': 'pane', 'removable': false},
  ],
});
final cola = Product.fromJson(
    {'id': 'p-2', 'category_id': 'cat-2', 'name': 'Cola', 'base_price': 2.5, 'available': true});
final speciale = Product.fromJson(
    {'id': 'p-3', 'category_id': 'cat-1', 'name': 'Speciale', 'base_price': '10', 'available': true});

List<LocationProduct> defaultLocationProducts() => [
      LocationProduct.fromJson(
          {'location_id': 'loc-1', 'product_id': 'p-1', 'price_override': null, 'available': true}),
      LocationProduct.fromJson(
          {'location_id': 'loc-1', 'product_id': 'p-2', 'price_override': '3.00', 'available': true}),
      LocationProduct.fromJson(
          {'location_id': 'loc-2', 'product_id': 'p-1', 'price_override': 9, 'available': false}),
      LocationProduct.fromJson(
          {'location_id': 'loc-2', 'product_id': 'p-3', 'price_override': null, 'available': true}),
    ];

class FakeMenuRepository implements MenuRepository {
  List<Category> categoryList = [panini, bevande];
  List<Product> productList = [classic, cola, speciale];
  List<LocationInfo> locationList = [lequile, lecce];
  List<LocationProduct> locationProductList = defaultLocationProducts();

  final List<String> calls = [];
  final List<ProductDraft> savedProducts = [];
  final List<CategoryDraft> savedCategories = [];
  final List<({String locationId, String productId, bool available})> availabilityCalls = [];
  final List<({String locationId, String productId, int? cents})> priceCalls = [];
  int loads = 0;

  Object? loadError;
  Object? saveProductError;
  Completer<void>? saveProductGate;
  String savedId = 'p-new';
  Object? availabilityError;
  Completer<void>? availabilityGate;
  Object? priceError;
  Object? deleteCategoryError;
  Object? deleteProductError;
  Completer<void>? removeGate;

  @override
  Future<List<Category>> categories() async {
    loads++;
    if (loadError != null) throw loadError!;
    return categoryList;
  }

  @override
  Future<List<Product>> products() async => productList;

  @override
  Future<List<LocationInfo>> locations() async => locationList;

  @override
  Future<List<LocationProduct>> locationProducts() async => locationProductList;

  @override
  Future<void> saveCategory(CategoryDraft draft) async {
    calls.add('saveCategory:${draft.id}:${draft.name}');
    savedCategories.add(draft);
  }

  @override
  Future<void> deleteCategory(String id) async {
    calls.add('deleteCategory:$id');
    if (deleteCategoryError != null) throw deleteCategoryError!;
    categoryList = [for (final c in categoryList) if (c.id != id) c];
  }

  @override
  Future<String> saveProduct(ProductDraft draft) async {
    calls.add('saveProduct:${draft.id}');
    savedProducts.add(draft);
    await saveProductGate?.future;
    if (saveProductError != null) throw saveProductError!;
    return draft.id ?? savedId;
  }

  @override
  Future<void> deleteProduct(String id) async {
    calls.add('deleteProduct:$id');
    if (deleteProductError != null) throw deleteProductError!;
    productList = [for (final p in productList) if (p.id != id) p];
  }

  @override
  Future<void> setAvailability(
      {required String locationId, required String productId, required bool available}) async {
    calls.add('setAvailability:$locationId:$productId:$available');
    availabilityCalls.add((locationId: locationId, productId: productId, available: available));
    await availabilityGate?.future;
    if (availabilityError != null) throw availabilityError!;
    locationProductList = [
      for (final lp in locationProductList)
        lp.locationId == locationId && lp.productId == productId
            ? lp.copyWith(available: available)
            : lp,
    ];
  }

  @override
  Future<void> setLocationPrice(
      {required String locationId, required String productId, int? priceOverrideCents}) async {
    calls.add('setLocationPrice:$locationId:$productId:$priceOverrideCents');
    priceCalls.add((locationId: locationId, productId: productId, cents: priceOverrideCents));
    if (priceError != null) throw priceError!;
    locationProductList = [
      for (final lp in locationProductList)
        lp.locationId == locationId && lp.productId == productId
            ? LocationProduct(
                locationId: locationId,
                productId: productId,
                priceOverrideCents: priceOverrideCents,
                available: lp.available)
            : lp,
    ];
  }

  @override
  Future<void> assignToLocation({required String locationId, required String productId}) async {
    calls.add('assign:$locationId:$productId');
    locationProductList = [
      ...locationProductList,
      LocationProduct(locationId: locationId, productId: productId),
    ];
  }

  @override
  Future<void> removeFromLocation({required String locationId, required String productId}) async {
    calls.add('remove:$locationId:$productId');
    await removeGate?.future;
    locationProductList = [
      for (final lp in locationProductList)
        if (!(lp.locationId == locationId && lp.productId == productId)) lp,
    ];
  }
}

/// Monta la pagina del menu con un profilo e un repository finto.
Future<FakeMenuRepository> pumpMenuPage(WidgetTester tester,
    {required Profile profile, FakeMenuRepository? repo, Size size = const Size(1280, 2400)}) async {
  final r = repo ?? FakeMenuRepository();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      menuRepositoryProvider.overrideWithValue(r),
      currentProfileProvider.overrideWithValue(AsyncValue.data(profile)),
    ],
    child: const MaterialApp(home: Scaffold(body: MenuPage())),
  ));
  await tester.pumpAndSettle();
  return r;
}

Finder productTile(String id) => find.byKey(ValueKey('product-$id'));

Finder inTile(String id, Finder f) => find.descendant(of: productTile(id), matching: f);
