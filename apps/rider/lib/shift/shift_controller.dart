import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/session.dart';
import '../core/errors.dart';
import '../core/refresh_feed.dart';
import '../core/visibility.dart';
import '../deliveries/delivery_guard.dart';
import '../push/push_open.dart';
import 'shift_errors.dart';
import 'shift_models.dart';
import 'shift_repository.dart';

enum ShiftStatus { loading, closed, open, error }

class ShiftState {
  const ShiftState({
    this.status = ShiftStatus.loading,
    this.shift,
    this.locationName,
    this.busy = false,
    this.message,
    this.closedBySystem = false,
    this.reportShiftId,
  });

  final ShiftStatus status;
  final Shift? shift;
  final String? locationName;

  /// Una chiamata di apertura o chiusura è in corso (i pulsanti si bloccano).
  final bool busy;

  /// Ultimo errore di un'azione del rider (già in italiano), da mostrare vicino al pulsante.
  final String? message;

  /// Il turno risultava aperto e ora è chiuso senza che il rider lo abbia chiuso: l'ha chiuso
  /// il locale o il sistema (turno dimenticato, decisions §31). Resta finché non lo si apre di nuovo.
  final bool closedBySystem;

  /// Turno appena chiuso dal rider: la pagina del turno apre il suo report e poi lo toglie
  /// (`consumeReportRequest`). Mai valorizzato quando a chiudere sono stati il locale o il sistema.
  final String? reportShiftId;

  bool get isOpen => status == ShiftStatus.open && shift != null;

  ShiftState copyWith({
    ShiftStatus? status,
    Shift? shift,
    bool clearShift = false,
    String? locationName,
    bool? busy,
    String? message,
    bool clearMessage = false,
    bool? closedBySystem,
    String? reportShiftId,
    bool clearReportShiftId = false,
  }) => ShiftState(
    status: status ?? this.status,
    shift: clearShift ? null : (shift ?? this.shift),
    locationName: clearShift ? null : (locationName ?? this.locationName),
    busy: busy ?? this.busy,
    message: clearMessage ? null : (message ?? this.message),
    closedBySystem: closedBySystem ?? this.closedBySystem,
    reportShiftId: clearReportShiftId ? null : (reportShiftId ?? this.reportShiftId),
  );
}

/// Turno del rider: apre, chiude e si accorge quando il turno è stato chiuso da altri.
/// Riletto: all'avvio, quando l'app torna in primo piano, a ogni avviso push, ogni 30 s a turno
/// aperto con l'app in primo piano, e quando l'elenco delle consegne risponde `not_in_shift`.
class ShiftController extends Notifier<ShiftState> {
  RefreshFeed<Shift?>? _feed;
  bool _closingByUser = false;

  @override
  ShiftState build() {
    final userId = ref.watch(authUserIdProvider).value;
    final feed = RefreshFeed<Shift?>(
      fetch: () => ref.read(shiftRepositoryProvider).current(),
      onData: _applyShift,
      onError: _loadFailed,
      interval: const Duration(seconds: 30),
    );
    _feed = feed;
    ref.onDispose(feed.dispose);
    if (userId == null) return const ShiftState();
    ref.listen<bool>(appForegroundProvider, (_, fg) {
      feed.active = fg && state.isOpen;
      if (fg) feed.trigger();
    });
    ref.listen<({RiderPush push, int seq})?>(riderPushSignalProvider, (_, next) {
      if (next != null) feed.trigger();
    });
    Future.microtask(feed.trigger);
    return const ShiftState();
  }

  /// Rilegge il turno adesso (per esempio dopo `not_in_shift`).
  void reload() => _feed?.trigger();

  Future<String?> _nameOf(Shift shift) async {
    try {
      return await ref.read(shiftRepositoryProvider).locationName(shift.locationId);
    } catch (_) {
      return null; // il nome della sede è solo un di più
    }
  }

  Future<void> _applyShift(Shift? shift) async {
    if (shift == null) {
      final wasOpen = state.isOpen;
      state = state.copyWith(
        status: ShiftStatus.closed,
        clearShift: true,
        busy: false,
        closedBySystem: state.closedBySystem || (wasOpen && !_closingByUser),
      );
      _feed?.active = false;
      return;
    }
    final name = state.shift?.id == shift.id ? state.locationName : await _nameOf(shift);
    state = state.copyWith(
      status: ShiftStatus.open,
      shift: shift,
      locationName: name,
      closedBySystem: false,
      clearMessage: true,
    );
    _feed?.active = ref.read(appForegroundProvider);
  }

  void _loadFailed(Object error) {
    // Un errore di rete a turno già noto non cambia nulla: si riprova al prossimo giro.
    if (state.status == ShiftStatus.loading) {
      state = state.copyWith(status: ShiftStatus.error, message: describeRiderError(error));
    }
  }

  /// «Riprova» dopo un errore di lettura.
  void retry() {
    state = state.copyWith(status: ShiftStatus.loading, clearMessage: true);
    _feed?.trigger();
  }

  /// «Inizia il turno». Un solo tocco = una sola chiamata; rete persa -> si rilegge il turno.
  Future<void> start() async {
    if (state.busy || state.isOpen) return;
    state = state.copyWith(busy: true, clearMessage: true);
    final repo = ref.read(shiftRepositoryProvider);
    try {
      await repo.start();
      await _settle(expectOpen: true);
    } catch (e) {
      final failure = describeStartShiftError(e);
      if (failure.reload || _isUncertain(e)) {
        final ok = await _settle(expectOpen: true);
        if (!ok && !failure.reload) state = state.copyWith(message: failure.message);
      } else {
        state = state.copyWith(busy: false, message: failure.message);
      }
    }
  }

  /// Prima di chiedere conferma: con una consegna in corso il turno non si chiude (il server lo
  /// rifiuterebbe comunque con `delivery_in_progress`). false = bloccato, con il motivo in
  /// [ShiftState.message]. Se non si riesce a controllare si lascia decidere al server.
  Future<bool> guardEnd() async {
    if (state.busy || !state.isOpen) return false;
    final check = await checkDeliveryInProgress(ref);
    if (check == InProgressCheck.yes) {
      state = state.copyWith(message: shiftEndBlockedByDeliveryMessage);
      return false;
    }
    return true;
  }

  /// «Chiudi il turno» (dopo la conferma del rider). Con [openReport] il report del turno si apre
  /// da solo a chiusura riuscita (non quando si chiude per uscire dall'app).
  Future<void> end({bool openReport = true}) async {
    if (state.busy || !state.isOpen) return;
    final closingId = state.shift!.id;
    _closingByUser = true;
    state = state.copyWith(busy: true, clearMessage: true);
    final repo = ref.read(shiftRepositoryProvider);
    try {
      if (await checkDeliveryInProgress(ref) == InProgressCheck.yes) {
        state = state.copyWith(busy: false, message: shiftEndBlockedByDeliveryMessage);
        return;
      }
      var closed = false;
      try {
        await repo.end();
        closed = await _settle(expectOpen: false);
      } catch (e) {
        final failure = describeEndShiftError(e);
        if (failure.reload || _isUncertain(e)) {
          closed = await _settle(expectOpen: false);
          if (!closed && !failure.reload) state = state.copyWith(message: failure.message);
        } else {
          state = state.copyWith(busy: false, message: failure.message);
        }
      }
      if (closed && openReport) state = state.copyWith(reportShiftId: closingId);
    } finally {
      _closingByUser = false;
    }
  }

  /// La pagina ha aperto il report: la richiesta è esaurita.
  void consumeReportRequest() => state = state.copyWith(clearReportShiftId: true);

  /// Codice sconosciuto o nessuna risposta: l'azione potrebbe essere riuscita.
  bool _isUncertain(Object e) {
    if (isNetworkError(e)) return true;
    const known = {'shift_already_open', 'forbidden', 'not_authenticated', 'delivery_in_progress', 'no_open_shift'};
    return !known.contains(rpcErrorCode(e));
  }

  /// Rilegge il turno per sapere come è finita. true se lo stato è quello atteso.
  Future<bool> _settle({required bool expectOpen}) async {
    // m-5: una lettura periodica partita prima dell'azione scarta la sua risposta (ancora «aperto»
    // o «chiuso» di prima) invece di sovrascrivere questo esito.
    _feed?.invalidate();
    try {
      final shift = await ref.read(shiftRepositoryProvider).current();
      await _applyShift(shift);
      state = state.copyWith(busy: false);
      return (shift != null) == expectOpen;
    } catch (_) {
      state = state.copyWith(busy: false);
      return false;
    }
  }

  /// Chiude l'avviso «turno chiuso dal sistema».
  void dismissSystemNotice() => state = state.copyWith(closedBySystem: false);
}

final shiftControllerProvider = NotifierProvider<ShiftController, ShiftState>(ShiftController.new);

/// Dopo 12 ore di turno compare l'avviso «vuoi chiuderlo?» (piano D16).
const forgottenShiftAfter = Duration(hours: 12);

/// Durata leggibile: `2 h 05 min`, `45 min`.
String formatDuration(Duration d) {
  final minutes = d.inMinutes < 0 ? 0 : d.inMinutes;
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h == 0) return '$m min';
  return '$h h ${m.toString().padLeft(2, '0')} min';
}
