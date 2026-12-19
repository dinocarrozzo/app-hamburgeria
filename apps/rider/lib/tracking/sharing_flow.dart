import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/session.dart';
import '../core/key_value_store.dart';
import '../deliveries/deliveries_controllers.dart';
import 'location_notice.dart';
import 'position_source.dart';
import 'tracking_controller.dart';

/// Avvio della condivisione **da un tocco del rider** (presa di una consegna o «Riprendi la
/// condivisione»), con l'app visibile. In ordine: informativa breve (la prima volta e a ogni
/// versione nuova, per utente) → spiegazione e richiesta del permesso «mentre usi l'app» (solo se
/// manca) → avvio. «Non ora» o rifiuto: il rider consegna lo stesso, con l'avviso fisso.
/// Restituisce true se la condivisione è partita.
Future<bool> startSharingFlow(BuildContext context, WidgetRef ref) async {
  // Navigatore principale, preso subito: la pagina che ha chiamato può cambiare durante il flusso
  // (dopo la presa si apre il dettaglio), il navigatore principale resta.
  final nav = Navigator.of(context, rootNavigator: true);
  final controller = ref.read(trackingControllerProvider.notifier);
  if (!controller.hasTarget) {
    // Subito dopo una presa la consegna potrebbe non essere ancora tra le mie: si rilegge.
    await ref.read(mineControllerProvider.notifier).reloadAndWait();
    if (!nav.mounted || !controller.hasTarget) return false;
  }
  final userId = ref.read(authUserIdProvider).value;
  if (userId == null) return false;
  final store = ref.read(keyValueStoreProvider);
  if (!locationNoticeAcked(store, userId)) {
    // Un avviso in basso («Consegna presa») coprirebbe i pulsanti dell'informativa.
    ScaffoldMessenger.maybeOf(nav.context)?.hideCurrentSnackBar();
    final ok = await nav.push<bool>(
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => const LocationNoticePage()),
    );
    if (ok != true) {
      controller.decline();
      return false;
    }
    await ackLocationNotice(store, userId);
    if (!nav.mounted) return false;
  }
  var access = await controller.checkAccess();
  if (!nav.mounted) return false;
  if (access == LocationAccess.denied) {
    final go = await showDialog<bool>(context: nav.context, builder: (_) => const LocationPermissionExplainer());
    if (go != true) {
      controller.decline();
      return false;
    }
    access = await controller.requestAccess();
  }
  if (access != LocationAccess.granted) {
    controller.decline();
    return false;
  }
  return controller.beginFromUserTap();
}
