import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/rome_time.dart';
import 'location_reporter.dart';
import 'position_source.dart';
import 'sharing_flow.dart';
import 'tracking_controller.dart';

/// Che cosa dire al rider sulla condivisione, e quale azione offrire. **Mai coordinate.**
class TrackingView {
  const TrackingView(this.text, {this.ok = false, this.action, this.detail});

  final String text;

  /// La posizione sta arrivando al locale.
  final bool ok;
  final TrackingAction? action;
  final String? detail;
}

enum TrackingAction { resume, openAppSettings, openLocationSettings }

/// Funzione pura (testata): stato → testo e azione.
TrackingView describeTracking(TrackingState s) {
  final r = s.reporter;
  if (s.targetId == null) return const TrackingView('Posizione non condivisa: nessuna consegna in corso');
  if (s.sharing) {
    return switch (r.phase) {
      ReporterPhase.sending => TrackingView(
        'Posizione condivisa con il locale',
        ok: true,
        detail: r.lastSentAt == null ? null : 'Ultimo invio alle ${formatRomeHms(r.lastSentAt!)}',
        ),
      ReporterPhase.failing => TrackingView(
        r.message ?? 'Posizione non inviata: controlla la connessione',
        detail: r.lastSentAt == null ? null : 'Ultimo invio riuscito alle ${formatRomeHms(r.lastSentAt!)}',
      ),
      _ => TrackingView(r.message ?? 'Cerco la posizione…'),
    };
  }
  if (s.access == LocationAccess.deniedForever) {
    return const TrackingView(
      'Posizione non condivisa: il locale non vede dove sei. Il permesso è bloccato: aprilo dalle impostazioni.',
      action: TrackingAction.openAppSettings,
    );
  }
  if (s.access == LocationAccess.serviceOff) {
    return const TrackingView(
      'La posizione del telefono è spenta: il locale non vede dove sei.',
      action: TrackingAction.openLocationSettings,
    );
  }
  if (r.phase == ReporterPhase.stoppedByServer) {
    return TrackingView(r.message ?? 'Condivisione fermata', action: TrackingAction.resume);
  }
  if (s.declined || s.access == LocationAccess.denied || r.phase == ReporterPhase.permissionLost) {
    return const TrackingView(
      'Posizione non condivisa: il locale non vede dove sei. Puoi consegnare lo stesso.',
      action: TrackingAction.resume,
    );
  }
  return const TrackingView('Condivisione ferma: tocca per riprendere', action: TrackingAction.resume);
}

/// Riquadro di stato in cima alle consegne e al dettaglio della consegna corrente.
class TrackingStatusCard extends ConsumerWidget {
  const TrackingStatusCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(trackingControllerProvider);
    if (s.targetId == null) return const SizedBox.shrink();
    final v = describeTracking(s);
    final scheme = Theme.of(context).colorScheme;
    final bg = v.ok ? scheme.secondaryContainer : scheme.errorContainer;
    final fg = v.ok ? scheme.onSecondaryContainer : scheme.onErrorContainer;
    final controller = ref.read(trackingControllerProvider.notifier);
    return Card(
      key: const Key('tracking-card'),
      color: bg,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              liveRegion: true,
              child: Row(
                children: [
                  Icon(v.ok ? Icons.share_location : Icons.location_off, color: fg),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      v.text,
                      key: const Key('tracking-text'),
                      style: TextStyle(color: fg, fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
            if (v.detail != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(v.detail!, key: const Key('tracking-detail'), style: TextStyle(color: fg)),
              ),
            if (s.sharing && s.approximate)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Hai dato solo la posizione approssimata: il cliente potrebbe non ricevere «Il rider è vicino». '
                  'Puoi attivare quella precisa dalle impostazioni.',
                  key: const Key('tracking-approximate'),
                  style: TextStyle(color: fg),
                ),
              ),
            if (v.action != null) ...[
              const SizedBox(height: 10),
              SizedBox(
                height: 56,
                child: FilledButton.tonal(
                  key: Key('tracking-${v.action!.name}'),
                  onPressed: () => switch (v.action!) {
                    TrackingAction.resume => startSharingFlow(context, ref),
                    TrackingAction.openAppSettings => controller.openAppSettings(),
                    TrackingAction.openLocationSettings => controller.openLocationSettings(),
                  },
                  child: Text(switch (v.action!) {
                    TrackingAction.resume => 'Condividi la posizione',
                    TrackingAction.openAppSettings => 'Apri le impostazioni',
                    TrackingAction.openLocationSettings => 'Accendi la posizione',
                  }),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
