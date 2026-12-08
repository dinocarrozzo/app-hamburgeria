import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Riproduzione dell'avviso sonoro in-app. Le implementazioni non dovrebbero
/// lanciare; [NewOrderAlert] protegge comunque ogni chiamata.
abstract class AlertPlayer {
  Future<void> play();

  /// Sblocca l'audio dopo un tocco dell'utente (autoplay dei browser).
  Future<void> enable();
}

/// Suono `assets/alert.wav` con `audioplayers`. Su Android il suono forte delle
/// notifiche push viene dal canale di notifica (Task 14); questo è l'avviso
/// in-app quando il pannello è aperto.
class AudioplayersAlertPlayer implements AlertPlayer {
  AudioPlayer? _player;

  AudioPlayer get _p => _player ??= AudioPlayer()..setReleaseMode(ReleaseMode.stop);

  @override
  Future<void> play() async {
    try {
      await _p.stop();
      await _p.play(AssetSource('alert.wav'));
    } catch (e) {
      debugPrint('Avviso sonoro non riprodotto (${e.runtimeType})');
    }
  }

  @override
  Future<void> enable() async {
    try {
      await _p.setSource(AssetSource('alert.wav'));
    } catch (e) {
      debugPrint('Audio non abilitato (${e.runtimeType})');
    }
  }

  Future<void> dispose() async {
    try {
      await _player?.dispose();
    } catch (_) {}
  }
}

final alertPlayerProvider = Provider<AlertPlayer>((ref) {
  final player = AudioplayersAlertPlayer();
  ref.onDispose(player.dispose);
  return player;
});

const alertInterval = Duration(seconds: 10);

/// Avvolge il contenuto degli ordini: suona subito quando compare un nuovo
/// ordine `nuovo` e poi ogni [alertInterval] finché ne resta almeno uno.
/// Un solo timer; nulla dopo la rimozione dal widget tree.
class NewOrderAlert extends ConsumerStatefulWidget {
  const NewOrderAlert({super.key, required this.newOrderIds, required this.child});

  /// Id degli ordini in stato `nuovo` (tutti, indipendentemente dai filtri).
  final Set<String> newOrderIds;
  final Widget child;

  @override
  ConsumerState<NewOrderAlert> createState() => _NewOrderAlertState();
}

class _NewOrderAlertState extends ConsumerState<NewOrderAlert> {
  Timer? _timer;
  Set<String> _known = const {};
  bool _audioEnabled = false;

  @override
  void initState() {
    super.initState();
    _sync(widget.newOrderIds);
  }

  @override
  void didUpdateWidget(NewOrderAlert old) {
    super.didUpdateWidget(old);
    _sync(widget.newOrderIds);
  }

  void _sync(Set<String> ids) {
    if (ids.isEmpty) {
      _timer?.cancel();
      _timer = null;
      _known = const {};
      return;
    }
    final arrived = ids.any((id) => !_known.contains(id));
    _known = Set.of(ids);
    if (!arrived && _timer != null) return; // stessi ordini: il timer attuale basta
    _timer?.cancel();
    _timer = Timer.periodic(alertInterval, (_) => _play());
    _play();
  }

  void _play() {
    if (!mounted) return;
    final player = ref.read(alertPlayerProvider);
    try {
      unawaited(player.play().catchError((Object _) {}));
    } catch (_) {
      // Un lettore che fallisce non deve mai interrompere il pannello.
    }
  }

  void _enableAudio() {
    if (_audioEnabled) return;
    setState(() => _audioEnabled = true);
    final player = ref.read(alertPlayerProvider);
    try {
      unawaited(player.enable().catchError((Object _) {}));
    } catch (_) {}
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _enableAudio(),
      child: Column(
        children: [
          if (!_audioEnabled)
            Material(
              color: theme.colorScheme.tertiaryContainer,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    Icon(Icons.volume_up, color: theme.colorScheme.onTertiaryContainer),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text('Attiva l\'audio per ricevere gli avvisi sonori',
                          style: theme.textTheme.titleMedium
                              ?.copyWith(color: theme.colorScheme.onTertiaryContainer)),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(minimumSize: const Size(120, 48)),
                      onPressed: _enableAudio,
                      child: const Text('Attiva audio'),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(child: widget.child),
        ],
      ),
    );
  }
}
