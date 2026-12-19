import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/session.dart';
import '../core/rome_time.dart';
import '../core/visibility.dart';
import '../deliveries/deliveries_controllers.dart';
import '../deliveries/my_delivery_models.dart';
import '../shift/shift_controller.dart';
import 'location_backend.dart';
import 'location_reporter.dart';
import 'position_source.dart';

/// Ogni quanto si rileggono le mie consegne mentre si condivide (anche con Google Maps davanti):
/// una consegna conclusa o annullata dal locale ferma la condivisione anche senza avvisi.
const trackingRefreshInterval = Duration(seconds: 60);

/// Lo stato della condivisione della posizione, per le schermate.
class TrackingState {
  const TrackingState({
    this.targetId,
    this.reporter = ReporterStatus.off,
    this.access,
    this.approximate = false,
    this.declined = false,
  });

  /// La consegna corrente (l'unica per cui si invia la posizione), o null.
  final String? targetId;
  final ReporterStatus reporter;

  /// Ultimo stato noto del permesso (null = non ancora controllato).
  final LocationAccess? access;

  /// Solo posizione approssimata (Android 12+).
  final bool approximate;

  /// Il rider ha scelto «Non ora» o ha rifiutato il permesso: può consegnare lo stesso.
  final bool declined;

  /// Il servizio in primo piano è acceso.
  bool get sharing => targetId != null && !reporter.stopped && reporter.phase != ReporterPhase.off;

  TrackingState copyWith({
    String? targetId,
    bool clearTarget = false,
    ReporterStatus? reporter,
    LocationAccess? access,
    bool? approximate,
    bool? declined,
  }) => TrackingState(
    targetId: clearTarget ? null : (targetId ?? this.targetId),
    reporter: reporter ?? this.reporter,
    access: access ?? this.access,
    approximate: approximate ?? this.approximate,
    declined: declined ?? this.declined,
  );
}

/// «Segna come prossima» (piano D9): la consegna scelta dal rider tra quelle in corso. Solo in
/// memoria; un altro utente riparte da capo.
class NextDeliveryChoice extends Notifier<String?> {
  @override
  String? build() {
    ref.watch(authUserIdProvider);
    return null;
  }

  void choose(String id) => state = id;
}

final nextDeliveryChoiceProvider = NotifierProvider<NextDeliveryChoice, String?>(NextDeliveryChoice.new);

/// La consegna corrente tra le [inProgress] (nell'ordine di presa): quella scelta, se è ancora
/// in corso, altrimenti la prima presa.
String? currentDeliveryId(List<MyDelivery> inProgress, String? chosen) {
  if (inProgress.isEmpty) return null;
  if (chosen != null && inProgress.any((d) => d.id == chosen)) return chosen;
  return inProgress.first.id;
}

/// Id della consegna corrente da mostrare («Prossima»), anche a condivisione spenta.
final currentDeliveryIdProvider = Provider<String?>((ref) {
  final mine = ref.watch(mineControllerProvider);
  return currentDeliveryId(mine.inProgress, ref.watch(nextDeliveryChoiceProvider));
});

/// Decide **se e per quale consegna** si condivide la posizione (piano D3, D6, D9):
/// - un obiettivo esiste solo con turno aperto **e** una consegna `in_consegna` mia;
/// - il servizio parte **solo** da [beginFromUserTap] (tocco del rider con l'app visibile);
/// - si sposta da solo sulla consegna successiva di un giro (il servizio è già acceso);
/// - si ferma da solo a consegna conclusa, rilasciata, annullata, turno chiuso, uscita, cambio di
///   utente, permesso tolto o fermo del server.
class TrackingController extends Notifier<TrackingState> {
  LocationReporter? _reporter;
  Timer? _refresh;
  final Set<String> _ended = {};

  @override
  TrackingState build() {
    // Un altro utente (o l'uscita) ricostruisce il controllore: la condivisione precedente si chiude.
    ref.watch(authUserIdProvider);
    _ended.clear();
    final reporter = LocationReporter(
      source: ref.read(positionSourceProvider),
      backend: ref.read(locationBackendProvider),
      clock: ref.read(clockProvider),
      onStatus: _onReporterStatus,
      onServerStop: (_) => _rereadAll(),
    );
    _reporter = reporter;
    ref.onDispose(() {
      _refresh?.cancel();
      _refresh = null;
      unawaited(reporter.stop());
    });
    ref.listen(mineControllerProvider, (_, _) => _sync());
    ref.listen(shiftControllerProvider, (prev, next) {
      if (prev?.isOpen != next.isOpen) _sync();
    });
    ref.listen(nextDeliveryChoiceProvider, (_, _) => _sync());
    Future.microtask(_sync);
    return const TrackingState();
  }

  void _onReporterStatus(ReporterStatus s) {
    if (s.phase == ReporterPhase.off || s.stopped) {
      _refresh?.cancel();
      _refresh = null;
    }
    try {
      state = state.copyWith(
        reporter: s,
        access: switch (s.phase) {
          ReporterPhase.permissionLost => LocationAccess.denied,
          ReporterPhase.serviceOff => LocationAccess.serviceOff,
          _ => null,
        },
      );
    } catch (_) {
      // controllore già smontato (uscita, cambio di utente)
    }
  }

  void _rereadAll() {
    ref.read(mineControllerProvider.notifier).refresh();
    ref.read(shiftControllerProvider.notifier).reload();
  }

  /// L'obiettivo secondo turno e consegne (null = nessuna condivisione possibile).
  String? _computeTarget() {
    if (!ref.read(shiftControllerProvider).isOpen) return null;
    final inProgress = [
      for (final d in ref.read(mineControllerProvider).inProgress)
        if (!_ended.contains(d.id)) d,
    ];
    return currentDeliveryId(inProgress, ref.read(nextDeliveryChoiceProvider));
  }

  void _sync() {
    final reporter = _reporter;
    if (reporter == null) return;
    final target = _computeTarget();
    if (target == null) {
      if (reporter.running) unawaited(reporter.stop());
      if (state.targetId != null) state = state.copyWith(clearTarget: true, declined: false);
      return;
    }
    if (reporter.running && reporter.target != target) reporter.start(target); // giro: si sposta
    if (state.targetId != target) state = state.copyWith(targetId: target);
  }

  /// C'è una consegna per cui si può condividere la posizione.
  bool get hasTarget => _computeTarget() != null;

  /// Dopo «Consegnata» o «Rilascia» riusciti: si ferma (o si sposta) subito, senza aspettare la
  /// rilettura delle consegne.
  void markEnded(String orderId) {
    _ended.add(orderId);
    _sync();
  }

  /// Stato del permesso senza chiedere nulla.
  Future<LocationAccess> checkAccess() async {
    final access = await ref.read(positionSourceProvider).check();
    state = state.copyWith(access: access);
    return access;
  }

  /// Richiesta del permesso di Android (dopo la spiegazione).
  Future<LocationAccess> requestAccess() async {
    final access = await ref.read(positionSourceProvider).request();
    state = state.copyWith(access: access, declined: access != LocationAccess.granted);
    return access;
  }

  /// Il rider ha scelto «Non ora»: consegna senza posizione (con l'avviso fisso).
  void decline() => state = state.copyWith(declined: true);

  /// Avvia la condivisione. Deve venire **da un tocco del rider con l'app visibile** (Android 14:
  /// un servizio di tipo `location` non può partire dal secondo piano). Restituisce false se non
  /// è partita (app non visibile, nessuna consegna, permesso mancante).
  Future<bool> beginFromUserTap() async {
    if (!ref.read(appForegroundProvider)) return false;
    final target = _computeTarget();
    final reporter = _reporter;
    if (target == null || reporter == null) return false;
    final source = ref.read(positionSourceProvider);
    final access = await source.check();
    state = state.copyWith(access: access);
    if (access != LocationAccess.granted) return false;
    // Ricontrollo dopo l'attesa: la consegna potrebbe essere finita nel frattempo.
    final again = _computeTarget();
    if (again == null || !ref.read(appForegroundProvider)) return false;
    reporter.start(again);
    state = state.copyWith(targetId: again, declined: false);
    _refresh?.cancel();
    _refresh = Timer.periodic(trackingRefreshInterval, (_) => ref.read(mineControllerProvider.notifier).refresh());
    try {
      final precise = await source.isPrecise();
      state = state.copyWith(approximate: !precise);
    } catch (_) {
      // non essenziale
    }
    return true;
  }

  Future<void> openAppSettings() => ref.read(positionSourceProvider).openAppSettings();
  Future<void> openLocationSettings() => ref.read(positionSourceProvider).openLocationSettings();

  /// Uscita dall'account: ferma tutto subito (prima di `signOut`).
  Future<void> stopAll() async {
    _refresh?.cancel();
    _refresh = null;
    await _reporter?.stop();
    state = const TrackingState();
  }
}

final trackingControllerProvider = NotifierProvider<TrackingController, TrackingState>(TrackingController.new);
