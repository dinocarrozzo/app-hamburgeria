import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Funzioni del tablet usate dall'app, dietro un'interfaccia (i test non toccano la piattaforma).
abstract class DeviceControls {
  /// Schermo sempre acceso (solo con l'app in primo piano).
  Future<void> setKeepScreenOn(bool on);

  /// Apre le impostazioni di notifica dell'app; false se non è stato possibile.
  Future<bool> openNotificationSettings();
}

/// Web e test: nessuna funzione del dispositivo.
class NoopDeviceControls implements DeviceControls {
  const NoopDeviceControls();

  @override
  Future<void> setKeepScreenOn(bool on) async {}

  @override
  Future<bool> openNotificationSettings() async => false;
}

/// Android: canale verso MainActivity.kt (nessun plugin esterno). Gli errori del canale
/// non arrivano mai all'interfaccia.
class MethodChannelDeviceControls implements DeviceControls {
  MethodChannelDeviceControls([MethodChannel? channel])
      : _channel = channel ?? const MethodChannel('it.hamburgeria.staff/device');

  final MethodChannel _channel;

  @override
  Future<void> setKeepScreenOn(bool on) async {
    try {
      await _channel.invokeMethod<void>('setKeepScreenOn', on);
    } catch (e) {
      debugPrint('Schermo acceso: non disponibile (${e.runtimeType})');
    }
  }

  @override
  Future<bool> openNotificationSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openNotificationSettings') ?? false;
    } catch (e) {
      debugPrint('Impostazioni notifiche: non disponibili (${e.runtimeType})');
      return false;
    }
  }
}

/// Sovrascritto in main.dart su Android.
final deviceControlsProvider = Provider<DeviceControls>((ref) => const NoopDeviceControls());

/// Conteggio dei [KeepScreenOn] montati: lo schermo si spegne solo quando se ne va l'ultimo
/// (alla sostituzione di un widget il nuovo si monta prima che il vecchio sia eliminato).
class _KeepScreenOnCounter {
  _KeepScreenOnCounter(this._controls);

  final DeviceControls _controls;
  int _count = 0;

  void acquire() {
    if (_count++ == 0) _controls.setKeepScreenOn(true);
  }

  void release() {
    if (_count > 0 && --_count == 0) _controls.setKeepScreenOn(false);
  }
}

final _keepScreenOnCounterProvider =
    Provider<_KeepScreenOnCounter>((ref) => _KeepScreenOnCounter(ref.watch(deviceControlsProvider)));

/// Tiene acceso lo schermo del tablet finché è montato (la sezione Ordini).
class KeepScreenOn extends ConsumerStatefulWidget {
  const KeepScreenOn({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<KeepScreenOn> createState() => _KeepScreenOnState();
}

class _KeepScreenOnState extends ConsumerState<KeepScreenOn> {
  late final _KeepScreenOnCounter _counter;

  @override
  void initState() {
    super.initState();
    _counter = ref.read(_keepScreenOnCounterProvider)..acquire();
  }

  @override
  void dispose() {
    _counter.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
