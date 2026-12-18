import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'rome_time.dart';

/// Ora corrente per l'interfaccia (stato aperto/chiuso): si aggiorna al cambio di minuto
/// (timer allineato all'inizio del minuto successivo) e al ritorno dell'app in primo piano.
/// Legge [clockProvider], quindi nei test resta fissa.
class CurrentTime extends Notifier<DateTime> {
  Timer? _timer;

  @override
  DateTime build() {
    final observer = _ResumeObserver(refresh);
    WidgetsBinding.instance.addObserver(observer);
    ref.onDispose(() {
      _timer?.cancel();
      WidgetsBinding.instance.removeObserver(observer);
    });
    final now = ref.watch(clockProvider)();
    _schedule(now);
    return now;
  }

  void _schedule(DateTime now) {
    _timer?.cancel();
    final intoMinute = Duration(seconds: now.second, milliseconds: now.millisecond, microseconds: now.microsecond);
    _timer = Timer(const Duration(minutes: 1) - intoMinute, refresh);
  }

  /// Rilegge l'orologio (cambio di minuto, ritorno in primo piano).
  void refresh() {
    final now = ref.read(clockProvider)();
    _schedule(now);
    state = now;
  }
}

/// Osservatore semplice (non `AppLifecycleListener`, che verifica la sequenza degli stati e
/// non serve qui): rilegge l'ora quando l'app torna in primo piano.
class _ResumeObserver with WidgetsBindingObserver {
  _ResumeObserver(this.onResume);

  final void Function() onResume;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) onResume();
  }
}

final currentTimeProvider = NotifierProvider<CurrentTime, DateTime>(CurrentTime.new);
