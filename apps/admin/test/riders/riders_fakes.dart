import 'dart:async';
import 'dart:typed_data';

import 'package:admin/auth/role_provider.dart';
import 'package:admin/core/external_actions.dart';
import 'package:admin/core/live_feed.dart';
import 'package:admin/orders/order_format.dart' show clockProvider;
import 'package:admin/orders/order_models.dart';
import 'package:admin/riders/rider_models.dart';
import 'package:admin/riders/riders_page.dart';
import 'package:admin/riders/riders_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';

const lequile = LocationInfo(id: 'loc-1', name: 'Lequile', ordersEnabled: true, ordersSupported: true);
const lecce = LocationInfo(id: 'loc-2', name: 'Lecce', ordersEnabled: true, ordersSupported: true);

/// Ora fissa dei test (ora locale del dispositivo).
final fixedNow = DateTime(2026, 12, 10, 20, 0);

RiderShift shift(String id, {String? rider = 'r1', String location = 'loc-1', DateTime? start, DateTime? end}) =>
    RiderShift(
      id: id,
      riderId: rider,
      locationId: location,
      startedAt: start ?? DateTime(2026, 12, 10, 17, 0),
      endedAt: end,
    );

ActiveDelivery delivery(String id,
        {String? rider = 'r1',
        String? shiftId = 's1',
        String location = 'loc-1',
        String? name = 'Mario Rossi',
        String? address = 'Via Roma 1, Lequile',
        double? lat,
        double? lng,
        RiderPosition? position,
        int total = 1250}) =>
    ActiveDelivery(
      orderId: id,
      locationId: location,
      totalCents: total,
      customerName: name,
      address: address,
      riderId: rider,
      riderShiftId: shiftId,
      claimedAt: DateTime(2026, 12, 10, 19, 30),
      destLat: lat,
      destLng: lng,
      position: position,
    );

ShiftReport sampleReport({bool partial = false, List<ShiftReportRow>? rows}) => ShiftReport(
      ShiftReportSummary(
        shiftId: 's1',
        startedAt: DateTime(2026, 12, 10, 17, 0),
        endedAt: partial ? null : DateTime(2026, 12, 10, 22, 0),
        partial: partial,
        deliveries: 2,
        avgDurationSeconds: 1500,
        cashCents: 1250,
        posCents: 900,
        unspecifiedCents: 300,
        cancelled: 1,
        inProgress: 0,
      ),
      rows ??
          [
            ShiftReportRow(
              orderId: 'o1',
              status: ReportRowStatus.delivered,
              totalCents: 1250,
              customerName: 'Mario Rossi',
              address: 'Via Roma 1',
              claimedAt: DateTime(2026, 12, 10, 18, 0),
              deliveredAt: DateTime(2026, 12, 10, 18, 25),
              durationSeconds: 1500,
              paidWith: PaidWith.cash,
            ),
            ShiftReportRow(
              orderId: 'o2',
              status: ReportRowStatus.cancelled,
              totalCents: 800,
              customerName: '=SOMMA(A1)',
              address: 'Via Lecce 2',
              claimedAt: DateTime(2026, 12, 10, 19, 0),
            ),
          ],
    );

class FakeRidersRepository implements RidersRepository {
  FakeRidersRepository({
    List<RiderShift>? shifts,
    List<ActiveDelivery>? deliveries,
    Map<String, String>? names,
    List<LocationInfo>? locations,
  })  : shifts = shifts ?? [],
        deliveries = deliveries ?? [],
        names = names ?? {},
        locations = locations ?? [lequile, lecce];

  List<RiderShift> shifts;
  List<ActiveDelivery> deliveries;
  Map<String, String> names;
  List<LocationInfo> locations;
  ShiftReport shiftReport = sampleReport();
  final List<String> calls = [];
  Object? loadError;
  Object? actionError;
  Object? reportError;
  Completer<void>? actionGate;
  int overviewCalls = 0;
  int deliveriesCalls = 0;
  final changesController = StreamController<FeedSignal>.broadcast();

  /// Canali aperti con `changes` (e se includevano le posizioni).
  final List<bool> channels = [];
  int positionsCalls = 0;

  @override
  Future<RidersOverview> overview() async {
    overviewCalls++;
    if (loadError != null) throw loadError!;
    return RidersOverview(shifts: shifts, deliveries: deliveries, riderNames: names, locations: locations);
  }

  @override
  Future<List<ActiveDelivery>> activeDeliveries() async {
    deliveriesCalls++;
    if (loadError != null) throw loadError!;
    return deliveries;
  }

  @override
  Stream<FeedSignal> changes({bool positions = true}) {
    channels.add(positions);
    return positions
        ? changesController.stream
        : changesController.stream.where((s) => s == FeedSignal.full);
  }

  @override
  Future<Map<String, RiderPosition>> positions() async {
    positionsCalls++;
    if (loadError != null) throw loadError!;
    return {for (final d in deliveries) if (d.position != null) d.orderId: d.position!};
  }

  @override
  Future<void> releaseDelivery(String orderId) async {
    calls.add('release:$orderId');
    await actionGate?.future;
    if (actionError != null) throw actionError!;
    deliveries = [for (final d in deliveries) if (d.orderId != orderId) d];
  }

  @override
  Future<void> closeShift(String shiftId) async {
    calls.add('close:$shiftId');
    await actionGate?.future;
    if (actionError != null) throw actionError!;
  }

  @override
  Future<ShiftReport> report(String shiftId) async {
    calls.add('report:$shiftId');
    if (reportError != null) throw reportError!;
    return shiftReport;
  }
}

class FakeFileSaver implements FileSaver {
  final List<({String fileName, Uint8List bytes, String mimeType})> saved = [];
  bool result = true;
  Object? error;

  @override
  Future<bool> save({required String fileName, required Uint8List bytes, required String mimeType}) async {
    saved.add((fileName: fileName, bytes: bytes, mimeType: mimeType));
    if (error != null) throw error!;
    return result;
  }
}

class FakeLinkOpener implements LinkOpener {
  final List<Uri> opened = [];
  bool result = true;

  @override
  Future<bool> open(Uri uri) async {
    opened.add(uri);
    return result;
  }
}

Finder key(String k) => find.byKey(ValueKey(k));

/// Con [visible] la pagina sta in un IndexedStack come nella shell (falso = sezione nascosta).
Future<FakeRidersRepository> pumpRiders(WidgetTester tester,
    {Profile profile = staffProfile, FakeRidersRepository? repo, FakeFileSaver? saver, ValueNotifier<bool>? visible}) async {
  final r = repo ?? FakeRidersRepository();
  tester.view.physicalSize = const Size(1280, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      ridersRepositoryProvider.overrideWithValue(r),
      currentProfileProvider.overrideWithValue(AsyncValue.data(profile)),
      clockProvider.overrideWithValue(() => fixedNow),
      fileSaverProvider.overrideWithValue(saver ?? FakeFileSaver()),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: visible == null
            ? const RidersPage()
            : ValueListenableBuilder<bool>(
                valueListenable: visible,
                builder: (_, v, _) => IndexedStack(index: v ? 0 : 1, children: const [RidersPage(), SizedBox()]),
              ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return r;
}
