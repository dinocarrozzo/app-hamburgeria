import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/errors.dart';
import 'location_backend.dart';
import 'position_source.dart';

/// Regole d'invio (piano D3, decisions §34). Il server ignora comunque gli invii a meno di 3 s.
class ReporterRules {
  const ReporterRules({
    this.minGap = const Duration(seconds: 5),
    this.heartbeat = const Duration(seconds: 30),
    this.minMoveMeters = 15,
    this.maxFixAge = const Duration(seconds: 60),
    this.maxAccuracyMeters = 500,
    this.failuresBeforeWarning = 5,
    this.slowGap = const Duration(seconds: 30),
    this.noFixWarning = const Duration(seconds: 60),
  });

  /// Mai due tentativi a meno di così.
  final Duration minGap;

  /// Anche da fermo, una posizione ogni tanto (il cliente vede «posizione non aggiornata» dopo 5 min).
  final Duration heartbeat;

  /// Sotto questo spostamento e prima del battito non si invia.
  final double minMoveMeters;

  /// Posizioni più vecchie di così si scartano (mai inviate in ritardo).
  final Duration maxFixAge;
  final double maxAccuracyMeters;

  /// Dopo tanti insuccessi di fila: avviso «posizione non inviata» e tentativi più radi (batteria).
  final int failuresBeforeWarning;
  final Duration slowGap;

  /// Nessuna posizione dal GPS da così: «Cerco il segnale GPS».
  final Duration noFixWarning;
}

enum ReporterPhase {
  /// Nessuna condivisione (nessun flusso di posizioni aperto).
  off,

  /// Flusso aperto, nessuna posizione inviata di recente.
  waitingFix,

  /// Ultimo invio riuscito ([ReporterStatus.lastSentAt]).
  sending,

  /// Invii falliti più volte di fila (rete): si continua a provare.
  failing,

  /// Il server ha detto di fermarsi (consegna finita, turno chiuso, …). Flusso chiuso.
  stoppedByServer,

  /// Permesso revocato mentre si condivideva. Flusso chiuso.
  permissionLost,

  /// Posizione del telefono spenta. Flusso chiuso.
  serviceOff,

  /// Il sistema ha chiuso il flusso o il GPS ha dato un errore. Flusso chiuso.
  systemStopped,
}

class ReporterStatus {
  const ReporterStatus(this.phase, {this.lastSentAt, this.message, this.stopCode});

  static const off = ReporterStatus(ReporterPhase.off);

  final ReporterPhase phase;
  final DateTime? lastSentAt;

  /// Testo in italiano semplice (mai coordinate, mai codici grezzi).
  final String? message;

  /// Codice del server per [ReporterPhase.stoppedByServer].
  final String? stopCode;

  bool get stopped => phase.index >= ReporterPhase.stoppedByServer.index;
}

/// Il cuore della privacy della posizione (piano D3). Macchina a stati senza interfaccia:
/// - un flusso di posizioni è aperto **solo** dopo [start] e fino a [stop] (o a un fermo del server,
///   del permesso o del sistema);
/// - si invia **solo** per l'ordine [target] (la consegna corrente);
/// - mai più di un tentativo ogni [ReporterRules.minGap]; poi solo se ci si è spostati di
///   [ReporterRules.minMoveMeters] o è passato [ReporterRules.heartbeat];
/// - posizioni vecchie (> 60 s), imprecise (> 500 m) o (0,0) si scartano; **nessuna coda**: con un
///   invio in volo le posizioni intermedie si saltano e un invio fallito non si ripete;
/// - in memoria resta al massimo l'ultima posizione inviata (per la distanza), cancellata a [stop].
class LocationReporter {
  LocationReporter({
    required this.source,
    required this.backend,
    required this.clock,
    required this.onStatus,
    this.onServerStop,
    this.rules = const ReporterRules(),
    void Function(String message)? log,
  }) : _log = log ?? debugPrint;

  final PositionSource source;
  final LocationBackend backend;
  final DateTime Function() clock;
  final void Function(ReporterStatus status) onStatus;

  /// Il server ha fermato l'invio (codice nudo): chi usa il reporter rilegge turno e consegne.
  final void Function(String code)? onServerStop;
  final ReporterRules rules;
  final void Function(String message) _log;

  StreamSubscription<Fix>? _sub;
  Timer? _watchdog;
  String? _target;
  int _generation = 0;
  bool _inFlight = false;
  DateTime? _lastAttemptAt;
  DateTime? _lastSentAt;
  Fix? _lastSent;
  DateTime? _lastFixAt;
  DateTime? _startedAt;
  int _failures = 0;
  ReporterStatus _status = ReporterStatus.off;

  /// Numero di tentativi d'invio (per i test).
  int attempts = 0;

  String? get target => _target;

  /// Flusso di posizioni aperto (servizio in primo piano attivo).
  bool get running => _sub != null;
  ReporterStatus get status => _status;

  /// Avvia la condivisione per [orderId], o la sposta su [orderId] se è già attiva (giro con più
  /// consegne: il servizio resta acceso, lo stato d'invio riparte da capo per il nuovo ordine).
  void start(String orderId) {
    if (_target == orderId && running) return;
    _generation++;
    _target = orderId;
    _resetSendState();
    if (_sub == null) {
      _startedAt = clock();
      _sub = source.positions(notice: trackingNotice).listen(_onFix, onError: _onStreamError, onDone: _onDone);
      _watchdog = Timer.periodic(const Duration(seconds: 10), (_) => _checkSilence());
    }
    _set(const ReporterStatus(ReporterPhase.waitingFix, message: 'Cerco la posizione…'));
  }

  /// Ferma tutto: flusso chiuso (servizio spento), nessun invio in volo considerato, memoria vuota.
  /// L'ascolto si cancella **subito** (in modo sincrono): non si aspetta la conferma del plugin.
  Future<void> stop() async => _close(ReporterStatus.off);

  void _close(ReporterStatus status) {
    _generation++;
    _target = null;
    _resetSendState();
    _watchdog?.cancel();
    _watchdog = null;
    final sub = _sub;
    _sub = null;
    _set(status);
    // Non si attende: il futuro di `cancel` può appartenere a un'altra zona e non completarsi
    // mai nei test; l'ascolto è comunque già chiuso.
    if (sub != null) unawaited(sub.cancel().catchError((Object _) {}));
  }

  void _resetSendState() {
    _inFlight = false;
    _lastAttemptAt = null;
    _lastSentAt = null;
    _lastSent = null;
    _lastFixAt = null;
    _failures = 0;
  }

  void _set(ReporterStatus s) {
    _status = s;
    onStatus(s);
  }

  void _checkSilence() {
    if (_target == null) return;
    final since = _lastFixAt ?? _startedAt;
    if (since == null) return;
    if (clock().difference(since) >= rules.noFixWarning &&
        (_status.phase == ReporterPhase.sending || _status.phase == ReporterPhase.waitingFix)) {
      _set(ReporterStatus(
        ReporterPhase.waitingFix,
        lastSentAt: _lastSentAt,
        message: 'Non ricevo la posizione dal telefono: controlla che il GPS sia acceso',
      ));
    }
  }

  void _onFix(Fix fix) {
    final orderId = _target;
    if (orderId == null || _sub == null) return;
    final now = clock();
    if (!_acceptable(fix, now)) return;
    _lastFixAt = now;
    if (_inFlight) return; // nessuna coda: questa posizione si salta
    final gap = _failures >= rules.failuresBeforeWarning ? rules.slowGap : rules.minGap;
    final lastAttempt = _lastAttemptAt;
    if (lastAttempt != null && now.difference(lastAttempt) < gap) return;
    final lastSent = _lastSent;
    final lastSentAt = _lastSentAt;
    if (lastSent != null && lastSentAt != null) {
      final moved = distanceMeters(lastSent.lat, lastSent.lng, fix.lat, fix.lng) >= rules.minMoveMeters;
      if (!moved && now.difference(lastSentAt) < rules.heartbeat) return;
    }
    unawaited(_send(orderId, fix, now));
  }

  bool _acceptable(Fix f, DateTime now) {
    if (!f.lat.isFinite || !f.lng.isFinite) return false;
    if (f.lat < -90 || f.lat > 90 || f.lng < -180 || f.lng > 180) return false;
    if (f.lat == 0 && f.lng == 0) return false;
    if (now.difference(f.at) > rules.maxFixAge) return false;
    final acc = f.accuracyM;
    if (acc != null && (!acc.isFinite || acc > rules.maxAccuracyMeters)) return false;
    return true;
  }

  Future<void> _send(String orderId, Fix fix, DateTime now) async {
    final generation = _generation;
    _inFlight = true;
    _lastAttemptAt = now;
    attempts++;
    try {
      await backend.push(orderId, fix);
      if (generation != _generation) return; // fermato o spostato nel frattempo
      _inFlight = false;
      _failures = 0;
      _lastSent = fix;
      _lastSentAt = clock();
      _set(ReporterStatus(ReporterPhase.sending, lastSentAt: _lastSentAt));
    } catch (e) {
      if (generation != _generation) return;
      _inFlight = false;
      switch (classifyPushError(e)) {
        case PushFailureKind.stop:
          final code = rpcErrorCode(e) ?? '';
          _log('Posizione: il server ha fermato la condivisione ($code)');
          _close(ReporterStatus(ReporterPhase.stoppedByServer, message: stopReasonText(code), stopCode: code));
          onServerStop?.call(code);
        case PushFailureKind.drop:
          _log('Posizione scartata dal server');
        case PushFailureKind.transient:
          _failures++;
          _log('Posizione: invio non riuscito (${e.runtimeType})');
          if (_failures >= rules.failuresBeforeWarning) {
            _set(ReporterStatus(
              ReporterPhase.failing,
              lastSentAt: _lastSentAt,
              message: 'Posizione non inviata: controlla la connessione',
            ));
          }
      }
    }
  }

  void _onStreamError(Object error) {
    if (_sub == null) return;
    final access = error is PositionStreamError ? error.access : null;
    _log('Posizione: flusso interrotto (${access?.name ?? error.runtimeType})');
    _close(switch (access) {
      LocationAccess.denied || LocationAccess.deniedForever => const ReporterStatus(
        ReporterPhase.permissionLost,
        message: 'Permesso di posizione tolto: il locale non vede dove sei',
      ),
      LocationAccess.serviceOff => const ReporterStatus(
        ReporterPhase.serviceOff,
        message: 'La posizione del telefono è spenta: il locale non vede dove sei',
      ),
      _ => const ReporterStatus(ReporterPhase.systemStopped, message: 'Condivisione ferma: tocca per riprendere'),
    });
  }

  void _onDone() {
    if (_sub == null) return;
    _log('Posizione: flusso chiuso dal sistema');
    _close(const ReporterStatus(ReporterPhase.systemStopped, message: 'Condivisione ferma: tocca per riprendere'));
  }
}

/// Distanza in metri (formula dell'emisenoverso, come `haversine_m` di 0013).
double distanceMeters(double lat1, double lng1, double lat2, double lng2) {
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1);
  final dLng = rad(lng2 - lng1);
  final a = math.pow(math.sin(dLat / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLng / 2), 2);
  return 2 * 6371000 * math.asin(math.min(1, math.sqrt(a)));
}
