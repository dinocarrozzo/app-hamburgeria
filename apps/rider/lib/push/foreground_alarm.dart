import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Suono breve in ciclo dell'allarme con l'app aperta (requisito 7 dell'allarme rider,
/// decisions §32): dietro un'interfaccia perché i test non suonano.
abstract class AlertPlayer {
  /// Avvia il suono in ciclo. Non lancia mai.
  Future<void> startLoop();

  /// Ferma il suono. Non lancia mai.
  Future<void> stop();
}

/// `audioplayers`: `assets/delivery_alert_inapp.wav` (≈1,2 s, periodico, senza click) in ciclo.
/// `AndroidUsageType.alarm` come il canale delle notifiche (segue il volume della sveglia).
class AudioplayersAlertPlayer implements AlertPlayer {
  AudioplayersAlertPlayer([AudioPlayer? player]) : _player = player;

  AudioPlayer? _player;
  static const assetName = 'delivery_alert_inapp.wav';

  @override
  Future<void> startLoop() async {
    try {
      final player = _player ??= AudioPlayer();
      await player.setAudioContext(AudioContext(
        android: const AudioContextAndroid(
          usageType: AndroidUsageType.alarm,
          contentType: AndroidContentType.sonification,
          audioFocus: AndroidAudioFocus.gainTransientMayDuck,
        ),
      ));
      await player.setReleaseMode(ReleaseMode.loop);
      await player.play(AssetSource(assetName));
    } catch (e) {
      debugPrint('Allarme interno: suono non avviato (${e.runtimeType})');
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _player?.stop();
    } catch (e) {
      debugPrint('Allarme interno: suono non fermato (${e.runtimeType})');
    }
  }
}

final alertPlayerProvider = Provider<AlertPlayer>((ref) => AudioplayersAlertPlayer());

/// Durata massima dell'allarme interno (quella della sirena di sistema, ~45 s). Sovrascrivibile nei test.
const foregroundAlarmMaxDuration = Duration(seconds: 45);
final foregroundAlarmMaxDurationProvider = Provider<Duration>((ref) => foregroundAlarmMaxDuration);

/// Stato dell'allarme interno: le consegne libere che lo tengono acceso.
class AlarmState {
  const AlarmState({this.orderIds = const {}});

  /// Consegne per cui l'allarme suona adesso. Vuoto = nessun allarme, nessun banner.
  final Set<String> orderIds;

  bool get active => orderIds.isNotEmpty;
}

/// Allarme con l'app aperta (piano B3). Con l'app in primo piano Android non mostra la
/// notifica di sistema (e quindi non suona): per un avviso `delivery_available` o
/// `delivery_waiting` — o per un id NUOVO comparso nell'elenco delle consegne libere (Blocco C) —
/// parte un suono in ciclo con un banner a tutto schermo («Vedi», «Silenzia»).
///
/// Si ferma: a un tocco su «Silenzia» o «Vedi»; quando la consegna sparisce dall'elenco o viene
/// annullata, rilasciata o presa ([orderGone]); alla durata massima ([foregroundAlarmMaxDuration],
/// 45 s). Dopo «Silenzia» la stessa consegna non riaccende l'allarme (nemmeno con un rinvio) finché
/// non sparisce dall'elenco: chi l'ha silenziata la sta già guardando, e fuori dall'app resta
/// l'allarme di sistema. Nessun suono in nessun'altra circostanza.
class ForegroundAlarm extends Notifier<AlarmState> {
  Timer? _cap;
  final Set<String> _silenced = {};
  Set<String> _seen = {};

  @override
  AlarmState build() {
    // Letto qui: dentro onDispose Riverpod vieta `ref.read`.
    final player = ref.read(alertPlayerProvider);
    ref.onDispose(() {
      _cap?.cancel();
      unawaited(player.stop());
    });
    return const AlarmState();
  }

  /// Un avviso push per la consegna [orderId] (con l'app aperta).
  void trigger(String orderId) {
    if (_silenced.contains(orderId)) return;
    _seen = {..._seen, orderId};
    _start({...state.orderIds, orderId});
  }

  /// L'elenco delle consegne libere appena caricato (Blocco C): suona per gli id che non
  /// aveva ancora visto. [quiet] aggiorna la memoria senza suonare (primo caricamento).
  /// Le consegne scomparse dall'elenco si tolgono (e tornano «nuove» se ricompaiono).
  void listLoaded(Set<String> ids, {bool quiet = false}) {
    final fresh = ids.difference(_seen);
    final gone = _seen.difference(ids);
    _seen = {...ids};
    for (final id in gone) {
      _silenced.remove(id);
    }
    final remaining = state.orderIds.difference(gone);
    if (remaining.length != state.orderIds.length) _apply(remaining);
    if (quiet) return;
    final toRing = fresh.where((id) => !_silenced.contains(id)).toSet();
    if (toRing.isNotEmpty) _start({...state.orderIds, ...toRing});
  }

  /// La consegna non è più libera (presa, annullata, rilasciata): si toglie.
  void orderGone(String orderId) {
    _silenced.remove(orderId);
    _seen = {..._seen}..remove(orderId);
    if (state.orderIds.contains(orderId)) _apply({...state.orderIds}..remove(orderId));
  }

  /// «Silenzia» (e «Vedi»): ferma suono e banner.
  void silence() {
    _silenced.addAll(state.orderIds);
    _apply(const {});
  }

  /// Uscita dall'account: niente suono né memoria per il prossimo rider.
  void reset() {
    _silenced.clear();
    _seen = {};
    _apply(const {});
  }

  void _start(Set<String> ids) {
    final wasActive = state.active;
    state = AlarmState(orderIds: ids);
    // Ogni avviso riavvia il tetto (come il rinvio di sistema riavvia la sirena).
    _cap?.cancel();
    _cap = Timer(ref.read(foregroundAlarmMaxDurationProvider), _expire);
    if (!wasActive) unawaited(ref.read(alertPlayerProvider).startLoop());
  }

  void _expire() {
    _cap = null;
    _apply(const {});
  }

  void _apply(Set<String> ids) {
    state = AlarmState(orderIds: ids);
    if (ids.isEmpty) {
      _cap?.cancel();
      _cap = null;
      unawaited(ref.read(alertPlayerProvider).stop());
    }
  }
}

final foregroundAlarmProvider = NotifierProvider<ForegroundAlarm, AlarmState>(ForegroundAlarm.new);

/// Banner a tutto schermo sopra tutta l'app mentre l'allarme interno è acceso.
class AlarmBanner extends ConsumerWidget {
  const AlarmBanner({super.key, required this.router, required this.child});

  final GoRouter router;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alarm = ref.watch(foregroundAlarmProvider);
    return Stack(
      children: [
        // Con il banner acceso i lettori di schermo leggono solo il banner.
        ExcludeSemantics(excluding: alarm.active, child: child),
        if (alarm.active)
          Positioned.fill(
            child: Material(
              key: const Key('alarm-banner'),
              color: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.85),
              child: SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: Semantics(
                        liveRegion: true,
                        child: Card(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const ExcludeSemantics(child: Icon(Icons.notifications_active, size: 56)),
                                const SizedBox(height: 12),
                                Text(
                                  alarm.orderIds.length > 1
                                      ? 'Nuove consegne disponibili'
                                      : 'Nuova consegna disponibile',
                                  style: Theme.of(context).textTheme.headlineSmall,
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 24),
                                SizedBox(
                                  height: 56,
                                  child: FilledButton(
                                    key: const Key('alarm-see'),
                                    onPressed: () {
                                      ref.read(foregroundAlarmProvider.notifier).silence();
                                      router.go('/deliveries');
                                    },
                                    child: const Text('Vedi'),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                SizedBox(
                                  height: 56,
                                  child: OutlinedButton(
                                    key: const Key('alarm-silence'),
                                    onPressed: () => ref.read(foregroundAlarmProvider.notifier).silence(),
                                    child: const Text('Silenzia'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
