import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'messaging_facade.dart';
import 'notification_router.dart';

/// Tipi di notifica per lo staff (supabase/functions/_shared/push_templates.ts).
const staffPushKinds = {'new_order', 'order_unseen'};

/// `data` di una notifica toccata -> id dell'ordine da aprire, oppure null.
/// Accetta solo i tipi dello staff con `order_id` stringa non vuota (restituito senza spazi
/// attorno); non lancia mai,
/// qualunque cosa contenga la mappa.
String? parseStaffPushOpen(Map<String, dynamic> data) {
  final kind = data['kind'];
  final orderId = data['order_id'];
  if (kind is! String || !staffPushKinds.contains(kind)) return null;
  if (orderId is! String) return null;
  final id = orderId.trim();
  return id.isEmpty ? null : id;
}

/// Collega i tap sulle notifiche al [NotificationRouter].
class PushOpenBinder {
  PushOpenBinder._(this._sub);

  final StreamSubscription<Map<String, dynamic>> _sub;
  bool _cancelled = false;

  static PushOpenBinder bind(
    MessagingFacade messaging,
    NotificationRouter router, {
    void Function(String message)? log,
  }) {
    final print = log ?? ((m) => debugPrint(m));
    late final PushOpenBinder binder;
    void open(Map<String, dynamic>? data) {
      if (binder._cancelled || data == null) return;
      final id = parseStaffPushOpen(data);
      if (id != null) router.openOrder(id);
    }

    binder = PushOpenBinder._(messaging.onMessageOpenedApp.listen(
      open,
      onError: (Object e) => print('Push: errore sul tap della notifica (${e.runtimeType})'),
    ));
    // Avvio a freddo da una notifica: il router tiene la richiesta finché, dopo l'accesso,
    // la pagina Ordini non si mette in ascolto.
    Future.sync(messaging.getInitialMessage).then(open, onError: (Object e) {
      print('Push: lettura del messaggio iniziale non riuscita (${e.runtimeType})');
    });
    // `onMessage` (app in primo piano) volutamente NON ascoltato: il pannello si aggiorna
    // in tempo reale e suona il proprio avviso in-app, una notifica di sistema sarebbe un doppione.
    return binder;
  }

  void cancel() {
    _cancelled = true;
    unawaited(_sub.cancel());
  }
}

/// Attiva [PushOpenBinder] per tutta la vita dell'app (sopra l'AuthGate, così un tap ad app
/// chiusa è raccolto anche prima dell'accesso). Senza push (web, test) non fa nulla.
class PushOpenBinding extends ConsumerStatefulWidget {
  const PushOpenBinding({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<PushOpenBinding> createState() => _PushOpenBindingState();
}

class _PushOpenBindingState extends ConsumerState<PushOpenBinding> {
  PushOpenBinder? _binder;

  @override
  void initState() {
    super.initState();
    final messaging = ref.read(messagingFacadeProvider);
    if (messaging != null) {
      _binder = PushOpenBinder.bind(messaging, ref.read(notificationRouterProvider));
    }
  }

  @override
  void dispose() {
    _binder?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
