import 'dart:async';

import 'package:admin/auth/role_provider.dart';
import 'package:admin/orders/order_models.dart';
import 'package:admin/zones/zone_models.dart';
import 'package:admin/zones/zone_page.dart';
import 'package:admin/zones/zone_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const lequile = LocationInfo(id: 'loc-1', name: 'Lequile', ordersEnabled: true, ordersSupported: true);
const lecce = LocationInfo(id: 'loc-2', name: 'Lecce', ordersEnabled: true, ordersSupported: true);

ZoneItem zone(String id,
        {String loc = 'loc-1',
        String? name,
        int fee = 200,
        int min = 0,
        int sort = 0,
        bool active = true,
        bool fallback = false}) =>
    ZoneItem(
        id: id,
        locationId: loc,
        name: name ?? 'Zona $id',
        feeCents: fee,
        minOrderCents: min,
        sortOrder: sort,
        active: active,
        isFallback: fallback);

class FakeZoneRepository implements ZoneRepository {
  FakeZoneRepository({List<ZoneItem>? zones, List<LocationInfo>? locationList})
      : zones = zones ?? [],
        locationList = locationList ?? [lequile, lecce];

  List<ZoneItem> zones;
  List<LocationInfo> locationList;
  final List<String> calls = [];
  final List<ZoneItem> saved = [];
  final List<String> listedFor = [];
  Object? saveError;
  Object? deleteError;
  Object? loadError;
  Completer<void>? saveGate;

  @override
  Future<List<ZoneItem>> list(String locationId) async {
    listedFor.add(locationId);
    if (loadError != null) throw loadError!;
    return [for (final z in zones) if (z.locationId == locationId) z];
  }

  @override
  Future<void> save(ZoneItem item) async {
    calls.add('save:${item.id}');
    saved.add(item);
    await saveGate?.future;
    if (saveError != null) throw saveError!;
    zones = item.id == null
        ? [...zones, ZoneItem(id: 'z-new', locationId: item.locationId, name: item.name, feeCents: item.feeCents, minOrderCents: item.minOrderCents, sortOrder: item.sortOrder, active: item.active, isFallback: item.isFallback)]
        : [for (final z in zones) z.id == item.id ? item : z];
  }

  @override
  Future<void> delete(String id) async {
    calls.add('delete:$id');
    if (deleteError != null) throw deleteError!;
    zones = [for (final z in zones) if (z.id != id) z];
  }

  @override
  Future<List<LocationInfo>> locations() async => locationList;
}

Future<FakeZoneRepository> pumpZones(WidgetTester tester,
    {Profile profile = const Profile(id: 'u-admin', role: AppRole.admin),
    FakeZoneRepository? repo}) async {
  final r = repo ?? FakeZoneRepository();
  tester.view.physicalSize = const Size(1280, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      zoneRepositoryProvider.overrideWithValue(r),
      currentProfileProvider.overrideWithValue(AsyncValue.data(profile)),
    ],
    child: const MaterialApp(home: Scaffold(body: ZonePage())),
  ));
  await tester.pumpAndSettle();
  return r;
}

Finder key(String k) => find.byKey(ValueKey(k));

Future<void> enterKey(WidgetTester tester, String k, String text) async {
  await tester.enterText(key(k), text);
  await tester.pump();
}
