import 'dart:async';

import 'package:admin/auth/role_provider.dart';
import 'package:admin/customers/customer_models.dart';
import 'package:admin/customers/customers_page.dart';
import 'package:admin/customers/customers_repository.dart';
import 'package:admin/news/news_dialogs.dart' show newsPickersProvider;
import 'package:admin/orders/order_format.dart' show clockProvider;
import 'package:admin/orders/order_models.dart';
import 'package:admin/promotions/campaign_models.dart' show SegmentPreset;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../news/news_fakes.dart' show FakePickers;
import '../support/fakes.dart';

const lequile = LocationInfo(id: 'loc-1', name: 'Lequile', ordersEnabled: true, ordersSupported: true);
const lecce = LocationInfo(id: 'loc-2', name: 'Lecce', ordersEnabled: true, ordersSupported: true);

final fixedNow = DateTime(2026, 12, 22, 9, 30);

const fullDashboard = CustomerDashboard(
    registered: 210,
    newCustomers: 12,
    consented: 80,
    ordering: 60,
    recurring: 20,
    repeatRate: 0.3333,
    orders: 95,
    revenueCents: 180550,
    avgTicketCents: 1901,
    ordersPerCustomer: 1.58,
    pointsEarned: 1700,
    pointsRedeemed: 300);

const emptyDashboard = CustomerDashboard(
    registered: 0,
    newCustomers: 0,
    consented: 0,
    ordering: 0,
    recurring: 0,
    repeatRate: null,
    orders: 0,
    revenueCents: 0,
    avgTicketCents: null,
    ordersPerCustomer: null,
    pointsEarned: 0,
    pointsRedeemed: 0);

const anna = CustomerRow(
    id: 'c1',
    fullName: 'Anna Abituale',
    email: 'anna@x.it',
    phone: '3331112222',
    ordersCount: 3,
    totalSpentCents: 6200,
    daysSinceLastOrder: 5,
    favoriteLocation: 'Lequile',
    points: 40,
    consent: true,
    segments: [SegmentPreset.abituali, SegmentPreset.grandiClienti]);
const senzaNome = CustomerRow(id: 'c2', email: 'bruno@x.it', segments: [SegmentPreset.maiOrdinato]);

class FakeCustomersRepository implements CustomersRepository {
  CustomerDashboard dashboardResult = fullDashboard;
  CustomerPage page = const CustomerPage(total: 2, rows: [anna, senzaNome]);
  CustomerDetail detailResult = const CustomerDetail(id: 'c1', fullName: 'Anna Abituale');
  List<SegmentCount> segmentsResult = const [
    SegmentCount(
        preset: SegmentPreset.dormienti, rule: 'Ultimo ordine tra 45 e 120 giorni fa', total: 7, consented: 3),
    SegmentCount(preset: SegmentPreset.persi, rule: 'Ultimo ordine più di 120 giorni fa', total: 1, consented: 0),
  ];
  Object? error;
  Object? locationsError;

  /// Attese da consumare una per chiamata di [list].
  final List<Completer<CustomerPage>> listGates = [];

  final List<(DateTime, DateTime, String?)> dashboardCalls = [];
  final List<(CustomerFilter, int, int)> listCalls = [];
  final List<String> detailCalls = [];
  int segmentCalls = 0;

  int get reads => dashboardCalls.length + listCalls.length + detailCalls.length + segmentCalls;

  @override
  Future<CustomerDashboard> dashboard(DateTime from, DateTime to, {String? locationId}) async {
    dashboardCalls.add((from, to, locationId));
    if (error != null) throw error!;
    return dashboardResult;
  }

  @override
  Future<CustomerPage> list(CustomerFilter filter, {required int limit, required int offset}) async {
    listCalls.add((filter, limit, offset));
    if (error != null) throw error!;
    if (listGates.isNotEmpty) return listGates.removeAt(0).future;
    return page;
  }

  @override
  Future<CustomerDetail> detail(String id) async {
    detailCalls.add(id);
    if (error != null) throw error!;
    return detailResult;
  }

  @override
  Future<List<SegmentCount>> segments() async {
    segmentCalls++;
    if (error != null) throw error!;
    return segmentsResult;
  }

  @override
  Future<List<LocationInfo>> locations() async {
    if (locationsError != null) throw locationsError!;
    return const [lecce, lequile];
  }
}

Finder key(String k) => find.byKey(ValueKey(k));
Finder inKey(String k, String text) => find.descendant(of: key(k), matching: find.text(text));

Future<FakeCustomersRepository> pumpCustomers(WidgetTester tester,
    {Profile profile = adminProfile,
    FakeCustomersRepository? repo,
    FakePickers? pickers,
    Size size = const Size(1280, 1600)}) async {
  final r = repo ?? FakeCustomersRepository();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      customersRepositoryProvider.overrideWithValue(r),
      currentProfileProvider.overrideWithValue(AsyncValue.data(profile)),
      clockProvider.overrideWithValue(() => fixedNow),
      if (pickers != null) newsPickersProvider.overrideWithValue(pickers),
    ],
    child: const MaterialApp(home: Scaffold(body: CustomersPage())),
  ));
  await tester.pumpAndSettle();
  return r;
}

Future<void> tapAndSettle(WidgetTester tester, Finder f) async {
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<void> choose(WidgetTester tester, String dropdown, String item) async {
  await tapAndSettle(tester, key(dropdown));
  await tapAndSettle(tester, find.text(item).last);
}
