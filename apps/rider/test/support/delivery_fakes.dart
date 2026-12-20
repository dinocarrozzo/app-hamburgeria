// Finti per turni e consegne (piano Fase 3, C4): nessuna rete, esiti decisi dal test.
import 'dart:async';

import 'package:rider/core/link_opener.dart';
import 'package:rider/deliveries/available_models.dart';
import 'package:rider/deliveries/deliveries_repository.dart';
import 'package:rider/deliveries/my_delivery_models.dart';
import 'package:rider/shift/shift_models.dart';
import 'package:rider/shift/shift_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

/// Errore come quello di una RPC del rider: codice nudo `P0001`.
PostgrestException rpcError(String code) => PostgrestException(message: code, code: 'P0001');

/// Errore di rete (nessuna risposta).
class FakeSocketException implements Exception {
  @override
  String toString() => 'SocketException: Failed host lookup';
}

final t0 = DateTime.utc(2026, 12, 19, 18, 0); // 19:00 a Roma

Shift shiftAt(DateTime start, {String id = 'sh-1'}) => Shift(id: id, locationId: 'loc-1', startedAt: start);

class FakeShiftRepository implements ShiftRepository {
  FakeShiftRepository({this.shift});

  Shift? shift;
  String? name = 'Lequile';
  int currentCalls = 0;
  int starts = 0;
  int ends = 0;
  Object? currentError;
  Object? startError;
  Object? endError;

  /// L'azione riesce sul server ma la risposta si perde (errore al chiamante).
  bool startAppliesOnError = false;
  bool endAppliesOnError = false;
  Completer<void>? startGate;
  Completer<void>? endGate;

  /// Trattiene UNA lettura del turno (la risposta resta quella di prima dell'attesa).
  Completer<void>? currentGate;
  DateTime nextStart = t0;

  @override
  Future<Shift?> current() async {
    currentCalls++;
    if (currentError != null) throw currentError!;
    final snapshot = shift; // la risposta fotografa il server PRIMA dell'attesa
    final gate = currentGate;
    if (gate != null) {
      currentGate = null; // trattiene solo la lettura successiva
      await gate.future;
    }
    return snapshot;
  }

  @override
  Future<void> start() async {
    starts++;
    await startGate?.future;
    if (startError != null) {
      if (startAppliesOnError) shift = shiftAt(nextStart);
      throw startError!;
    }
    shift = shiftAt(nextStart);
  }

  @override
  Future<void> end() async {
    ends++;
    await endGate?.future;
    if (endError != null) {
      if (endAppliesOnError) shift = null;
      throw endError!;
    }
    shift = null;
  }

  @override
  Future<String?> locationName(String locationId) async => name;
}

AvailableDelivery avail(
  String id, {
  String name = 'Mario Rossi',
  String address = 'Via Roma 12, Lequile',
  int items = 2,
  int cents = 2350,
  DateTime? promised,
  DateTime? requested,
  DateTime? ready,
}) => AvailableDelivery(
  id: id,
  customerName: name,
  address: address,
  itemsCount: items,
  totalCents: cents,
  promisedTime: promised,
  requestedTime: requested,
  readyAt: ready,
);

MyDelivery myDel(
  String id, {
  DeliveryStatus status = DeliveryStatus.inConsegna,
  String name = 'Mario Rossi',
  String address = 'Via Roma 12, Lequile',
  String? phone = '+39 333 1234567',
  String? notes = 'Citofono Rossi, scala B',
  double? lat = 40.3,
  double? lng = 18.1,
  int cents = 2350,
  String? paidWith,
  List<DeliveryItem>? items,
}) => MyDelivery(
  id: id,
  status: status,
  customerName: name,
  address: address,
  totalCents: cents,
  phone: phone,
  addressNotes: notes,
  destLat: lat,
  destLng: lng,
  paidWith: paidWith,
  claimedAt: t0,
  deliveredAt: status == DeliveryStatus.completato ? t0.add(const Duration(minutes: 20)) : null,
  items:
      items ??
      const [
        DeliveryItem(productName: 'Cheeseburger', quantity: 2, addons: ['Bacon'], removedIngredients: ['cipolla']),
      ],
);

class FakeDeliveriesRepository implements DeliveriesRepository {
  List<AvailableDelivery> availableList = [];
  List<MyDelivery> mineList = [];
  int availableCalls = 0;
  int mineCalls = 0;
  final claimCalls = <String>[];
  final releaseCalls = <String>[];

  /// `(orderId, paidWith)` di ogni chiamata a `complete_delivery`.
  final completeCalls = <(String, String)>[];
  Object? completeError;
  bool completeAppliesOnError = false;
  Completer<void>? completeGate;
  Object? availableError;
  Object? mineError;
  Object? claimError;
  Object? releaseError;

  /// L'azione riesce sul server ma la risposta si perde (errore al chiamante).
  bool claimAppliesOnError = false;
  bool releaseAppliesOnError = false;
  Completer<void>? claimGate;
  Completer<void>? releaseGate;
  Completer<void>? availableGate;

  /// Dopo un errore di `mine()` che si risolve (nessun errore alla chiamata successiva).
  int mineFailures = 0;

  @override
  Future<List<AvailableDelivery>> available() async {
    availableCalls++;
    await availableGate?.future;
    if (availableError != null) throw availableError!;
    return List.of(availableList);
  }

  @override
  Future<List<MyDelivery>> mine() async {
    mineCalls++;
    if (mineFailures > 0) {
      mineFailures--;
      throw FakeSocketException();
    }
    if (mineError != null) throw mineError!;
    return List.of(mineList);
  }

  void _serverClaim(String id) {
    final d = availableList.where((e) => e.id == id).firstOrNull;
    availableList.removeWhere((e) => e.id == id);
    mineList.add(myDel(id, name: d?.customerName ?? 'Cliente', address: d?.address ?? ''));
  }

  @override
  Future<void> claim(String orderId) async {
    claimCalls.add(orderId);
    await claimGate?.future;
    if (claimError != null) {
      if (claimAppliesOnError) _serverClaim(orderId);
      throw claimError!;
    }
    _serverClaim(orderId);
  }

  @override
  Future<void> release(String orderId) async {
    releaseCalls.add(orderId);
    await releaseGate?.future;
    void apply() => mineList.removeWhere((e) => e.id == orderId);
    if (releaseError != null) {
      if (releaseAppliesOnError) apply();
      throw releaseError!;
    }
    apply();
  }

  @override
  Future<void> complete(String orderId, String paidWith) async {
    completeCalls.add((orderId, paidWith));
    await completeGate?.future;
    if (completeError != null) {
      if (completeAppliesOnError) _serverComplete(orderId, paidWith);
      throw completeError!;
    }
    _serverComplete(orderId, paidWith);
  }
}

extension on FakeDeliveriesRepository {
  void _serverComplete(String id, String paidWith) {
    final i = mineList.indexWhere((e) => e.id == id);
    if (i < 0) return;
    final d = mineList[i];
    mineList[i] = myDel(id, status: DeliveryStatus.completato, name: d.customerName, address: d.address, paidWith: paidWith);
  }
}

/// Canale Realtime finto: il test spinge i segnali.
class FakeSignal implements DeliveriesSignal {
  final controller = StreamController<void>.broadcast();
  int listens = 0;
  int cancels = 0;

  @override
  Stream<void> changes() => Stream<void>.multi((c) {
    listens++;
    final sub = controller.stream.listen(c.add);
    c.onCancel = () {
      cancels++;
      return sub.cancel();
    };
  });

  void fire() => controller.add(null);
}

class FakeLinkOpener implements LinkOpener {
  final opened = <Uri>[];
  final copied = <String>[];
  bool result = true;

  @override
  Future<bool> open(Uri uri) async {
    opened.add(uri);
    return result;
  }

  @override
  Future<void> copy(String text) async => copied.add(text);
}
