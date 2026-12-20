// Adattato da apps/customer/lib/push/push_open.dart (piano Fase 3, B3): tipi dei rider,
// instradamento con go_router, allarme interno in primo piano.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/rider_access.dart';
import '../shift/shift_controller.dart';
import 'foreground_alarm.dart';
import 'messaging_facade.dart';

/// Tipi di messaggio per i rider (supabase/functions/_shared/push_templates.ts).
enum RiderPushKind {
  /// Nuova consegna libera (allarme).
  available('delivery_available', alarm: true),

  /// Consegna ancora libera, rinvio (allarme).
  waiting('delivery_waiting', alarm: true),

  /// Consegna annullata dal locale.
  cancelled('delivery_cancelled', alarm: false),

  /// Consegna riassegnata (rilasciata dal locale).
  released('delivery_released', alarm: false);

  const RiderPushKind(this.wire, {required this.alarm});

  /// Valore del campo `kind` nel messaggio.
  final String wire;

  /// true = fa suonare l'allarme (con l'app aperta: quello interno).
  final bool alarm;

  static RiderPushKind? fromWire(Object? value) {
    for (final k in values) {
      if (k.wire == value) return k;
    }
    return null;
  }
}

/// Dati di un messaggio push per i rider, già controllati.
class RiderPush {
  const RiderPush(this.kind, this.orderId);

  final RiderPushKind kind;
  final String orderId;
}

final _uuid = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

/// `data` di una notifica -> [RiderPush]. Tipo sconosciuto (anche dello staff o dei clienti),
/// campi non testuali o `order_id` che non è un UUID -> null. Non lancia mai.
RiderPush? parseRiderPush(Map<String, dynamic> data) {
  final kind = RiderPushKind.fromWire(data['kind']);
  final id = data['order_id'];
  if (kind == null || id is! String) return null;
  final orderId = id.trim().toLowerCase();
  if (!_uuid.hasMatch(orderId)) return null;
  return RiderPush(kind, orderId);
}

/// `data` di una notifica toccata -> percorso del router. Le consegne portano all'elenco; per
/// annullo e riassegnazione si aggiunge l'avviso sulla consegna interessata (lo mostra il
/// Blocco C). Tutto il resto -> pagina iniziale.
String routeForRiderPush(Map<String, dynamic> data) {
  final push = parseRiderPush(data);
  if (push == null) return '/';
  return switch (push.kind) {
    RiderPushKind.available || RiderPushKind.waiting => '/deliveries',
    RiderPushKind.cancelled =>
      Uri(path: '/deliveries', queryParameters: {'notice': 'cancelled', 'order': push.orderId}).toString(),
    RiderPushKind.released =>
      Uri(path: '/deliveries', queryParameters: {'notice': 'released', 'order': push.orderId}).toString(),
  };
}

/// Percorso di destinazione tenuto in attesa mentre l'app è sullo splash (avvio da una notifica).
class StartupRoute extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String route) => state = route;

  /// La destinazione in attesa, una volta sola.
  String? take() {
    final route = state;
    state = null;
    return route;
  }
}

final startupRouteProvider = NotifierProvider<StartupRoute, String?>(StartupRoute.new);

/// «È arrivato un avviso per le consegne» (app in primo piano): l'elenco si rilegge subito
/// (Blocco C). Ogni avviso aumenta [seq].
class RiderPushSignal extends Notifier<({RiderPush push, int seq})?> {
  int _seq = 0;

  @override
  ({RiderPush push, int seq})? build() => null;

  void notify(RiderPush push) => state = (push: push, seq: ++_seq);
}

final riderPushSignalProvider =
    NotifierProvider<RiderPushSignal, ({RiderPush push, int seq})?>(RiderPushSignal.new);

/// Tocchi sulle notifiche (anche ad app chiusa, con `getInitialMessage`) e messaggi in primo
/// piano. Durante lo splash il percorso resta in [startupRouteProvider], poi si naviga; il
/// redirect del router chiede l'accesso. Senza push (Firebase assente, test) non fa nulla.
class PushOpenBinding extends ConsumerStatefulWidget {
  const PushOpenBinding({super.key, required this.router, required this.child});

  final GoRouter router;
  final Widget child;

  @override
  ConsumerState<PushOpenBinding> createState() => _PushOpenBindingState();
}

class _PushOpenBindingState extends ConsumerState<PushOpenBinding> {
  final _subs = <StreamSubscription<Object?>>[];

  bool get _onSplash => widget.router.state.uri.path == '/splash';

  void _open(Map<String, dynamic>? data) {
    if (!mounted || data == null) return;
    final push = parseRiderPush(data);
    if (push == null) return; // tipo sconosciuto o dati non validi: nulla
    final route = routeForRiderPush(data);
    if (_onSplash) {
      ref.read(startupRouteProvider.notifier).set(route);
    } else {
      widget.router.go(route);
    }
  }

  void _foreground(PushMessage m) {
    if (!mounted) return;
    final push = parseRiderPush(m.data);
    if (push == null) return;
    // Solo un rider confermato reagisce agli avvisi delle consegne.
    if (ref.read(riderAccessProvider).status != RiderAccessStatus.ok) return;
    ref.read(riderPushSignalProvider.notifier).notify(push);
    final alarm = ref.read(foregroundAlarmProvider.notifier);
    if (push.kind.alarm) {
      // m-6: l'allarme in primo piano suona solo a turno aperto (una consegna arrivata subito dopo
      // la chiusura del turno non si può prendere); l'avviso di sistema resta comunque.
      if (!ref.read(shiftControllerProvider).isOpen) return;
      alarm.trigger(push.orderId);
      return;
    }
    // Annullo o riassegnazione: l'allarme di quella consegna finisce e compare un avviso.
    alarm.orderGone(push.orderId);
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final title = m.title?.trim() ?? '';
    final body = m.body?.trim() ?? '';
    messenger.showSnackBar(SnackBar(
      key: const Key('push-banner'),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 8),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title.isEmpty ? 'Consegna cambiata' : title, style: const TextStyle(fontWeight: FontWeight.bold)),
          if (body.isNotEmpty) Text(body),
        ],
      ),
      action: SnackBarAction(label: 'Apri', onPressed: () => _open(m.data)),
    ));
  }

  @override
  void initState() {
    super.initState();
    final messaging = ref.read(messagingFacadeProvider);
    if (messaging == null) return;
    void log(Object e) => debugPrint('Push: errore su una notifica (${e.runtimeType})');
    _subs.add(messaging.onMessageOpenedApp.listen(_open, onError: log));
    _subs.add(messaging.onMessage.listen(_foreground, onError: log));
    Future.sync(messaging.getInitialMessage).then(_open, onError: log);
  }

  @override
  void dispose() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
