import 'dart:async';
import 'dart:convert';

import 'package:customer/core/key_value_store.dart';
import 'package:customer/menu/menu_cache.dart';
import 'package:customer/menu/menu_models.dart';
import 'package:customer/menu/menu_providers.dart';
import 'package:flutter_test/flutter_test.dart';

const lecce = Location(id: 'lecce', name: 'Lecce', ordersSupported: false);
const lequile = Location(id: 'lequile', name: 'Lequile');
const menu = Menu(locationId: 'lequile', categories: [
  MenuCategory(id: 'c', name: 'Burger', products: [
    MenuProduct(id: 'p', categoryId: 'c', name: 'Classic', priceCents: 800),
  ]),
]);

class ClientException implements Exception {}

void main() {
  late MemoryKeyValueStore store;
  late MenuCache cache;
  setUp(() {
    store = MemoryKeyValueStore();
    cache = MenuCache(store, clock: () => DateTime.utc(2026, 12, 18, 10));
  });

  test('salva e rilegge il menu; lettura riuscita = non stale', () async {
    final fresh = await cache.menu('lequile', () async => menu);
    expect(fresh.stale, isFalse);
    expect(fresh.staleNotice, isNull);
    final old = await cache.menu('lequile', () async => throw ClientException());
    expect(old.stale, isTrue);
    expect(old.savedAt, DateTime.utc(2026, 12, 18, 10));
    expect(old.data.product('p')!.name, 'Classic');
    expect(old.staleNotice, 'Sei offline: il menu potrebbe non essere aggiornato (aggiornato al 18/12)');
  });

  test('errore non di rete con copia: avviso diverso', () async {
    await cache.menu('lequile', () async => menu);
    final old = await cache.menu('lequile', () async => throw StateError('x'));
    expect(old.staleNotice, 'Non riusciamo ad aggiornare il menu: potrebbe non essere aggiornato (aggiornato al 18/12)');
  });

  test('senza copia: l errore passa', () async {
    expect(() => cache.menu('lequile', () async => throw TimeoutException('x')), throwsA(isA<TimeoutException>()));
  });

  test('copia di una sede non vale per un altra', () async {
    await cache.menu('lequile', () async => menu);
    expect(cache.readMenu('lecce'), isNull);
    // voce manomessa con un id diverso
    store.values[MenuCache.menuKey('lecce')] = store.values[MenuCache.menuKey('lequile')]!;
    expect(cache.readMenu('lecce'), isNull);
  });

  test('sedi: salva, rilegge, copia vecchia', () async {
    await cache.locations(() async => [lecce, lequile]);
    final old = await cache.locations(() async => throw ClientException());
    expect(old.stale, isTrue);
    expect(old.data.map((l) => l.id), ['lecce', 'lequile']);
    expect(old.data.first.ordersSupported, isFalse);
  });

  test('formato sconosciuto o rovinato: ignorato', () async {
    store.values[MenuCache.menuKey('lequile')] =
        jsonEncode({'v': 99, 'saved_at': 'x', 'data': menu.toJson()});
    expect(cache.readMenu('lequile'), isNull);
    store.values[MenuCache.menuKey('lequile')] = '{rotto';
    expect(cache.readMenu('lequile'), isNull);
    store.values[MenuCache.locationsKey] = jsonEncode({'v': 1, 'data': [{'id': 1}]});
    expect(cache.readLocations(), isNull);
    expect(() => cache.locations(() async => throw ClientException()), throwsA(isA<ClientException>()));
  });

  test('copia scaduta (oltre 7 giorni) o senza data: ignorata', () async {
    var now = DateTime.utc(2026, 12, 18, 10);
    final c = MenuCache(store, clock: () => now);
    await c.menu('lequile', () async => menu);
    await c.locations(() async => [lequile]);
    now = DateTime.utc(2026, 12, 25, 10); // 7 giorni esatti: ancora valida
    expect(c.readMenu('lequile'), isNotNull);
    now = DateTime.utc(2026, 12, 25, 10, 1);
    expect(c.readMenu('lequile'), isNull);
    expect(c.readLocations(), isNull);
    expect(() => c.menu('lequile', () async => throw ClientException()), throwsA(isA<ClientException>()));
    store.values[MenuCache.menuKey('lequile')] = jsonEncode({'v': 1, 'data': menu.toJson()});
    now = DateTime.utc(2026, 12, 18, 10);
    expect(c.readMenu('lequile'), isNull);
  });

  test('pickLocation: preferita, poi quella dove si ordina, poi la prima', () {
    expect(pickLocation([lecce, lequile], null)!.id, 'lequile');
    expect(pickLocation([lecce, lequile], 'lecce')!.id, 'lecce');
    expect(pickLocation([lecce, lequile], 'sparita')!.id, 'lequile');
    expect(pickLocation([lecce], null)!.id, 'lecce');
    expect(pickLocation([], null), isNull);
  });
}
