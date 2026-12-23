// Adattato da apps/admin/lib/push/push_open.dart (PushOpenBinding; piano Fase 2, D1 ed E2):
// tipi del cliente, instradamento con go_router, banner interno in primo piano (D17).
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/deep_link_binding.dart';
import '../core/deep_links.dart';
import '../orders/orders_list.dart';
import 'messaging_facade.dart';

/// Tipi del cliente che riguardano un ordine (supabase/functions/_shared/push_templates.ts).
const customerOrderPushKinds = {'order_received', 'order_accepted', 'order_time_changed', 'order_status', 'rider_near'};

/// Tipi delle campagne (promozioni e avvisi del locale).
const campaignPushKinds = {'campaign_promotion', 'campaign_info'};

String? _string(Object? value) => value is String ? value.trim() : null;

/// `data` di una notifica -> id dell'ordine da rileggere (solo tipi d'ordine del cliente con
/// un UUID valido), altrimenti null. Non lancia mai.
String? orderIdForRefresh(Map<String, dynamic> data) {
  if (!customerOrderPushKinds.contains(data['kind'])) return null;
  final id = _string(data['order_id']);
  return routeForOrderId(id) == null ? null : id;
}

/// `data` di una notifica toccata -> percorso del router. Ordini -> `/orders/<id>`; campagne ->
/// il loro collegamento se è nell'elenco chiuso ([routeForLink]), altrimenti `/promo/<id>`;
/// tutto il resto (tipi sconosciuti o dello staff, id non validi) -> home. Non lancia mai.
String routeForPush(Map<String, dynamic> data) {
  final kind = data['kind'];
  if (customerOrderPushKinds.contains(kind)) {
    return routeForOrderId(_string(data['order_id'])) ?? '/';
  }
  if (campaignPushKinds.contains(kind)) {
    final link = routeForLink(_string(data['deep_link']));
    if (link != null) return link;
    return routeForLink('hamburgeria://promo/${_string(data['campaign_id']) ?? ''}') ?? '/';
  }
  return '/';
}

/// Segnale «è arrivata una notifica per questo ordine» (app in primo piano): il dettaglio
/// aperto si rilegge subito (piano E2).
class OrderPushSignal extends Notifier<({String orderId, int seq})?> {
  int _seq = 0;

  @override
  ({String orderId, int seq})? build() => null;

  void notify(String orderId) => state = (orderId: orderId, seq: ++_seq);
}

final orderPushSignalProvider =
    NotifierProvider<OrderPushSignal, ({String orderId, int seq})?>(OrderPushSignal.new);

/// Testo del banner quando la notifica non ha un titolo (non dovrebbe succedere).
String foregroundTitle(PushMessage m) {
  final title = m.title?.trim() ?? '';
  if (title.isNotEmpty) return title;
  return orderIdForRefresh(m.data) != null ? 'Novità sul tuo ordine' : 'Novità dal locale';
}

/// Tocchi sulle notifiche (anche ad app chiusa, con `getInitialMessage`) e messaggi in primo
/// piano. Durante lo splash il percorso resta in [startupLinkProvider] (come i collegamenti),
/// poi si naviga; il redirect del router chiede l'accesso per gli ordini. Senza push (web,
/// test, Firebase assente) non fa nulla.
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
    final route = routeForPush(data);
    if (_onSplash) {
      ref.read(startupLinkProvider.notifier).set(route);
    } else {
      widget.router.go(route);
    }
  }

  void _foreground(PushMessage m) {
    if (!mounted) return;
    final orderId = orderIdForRefresh(m.data);
    if (orderId != null) {
      ref.read(orderPushSignalProvider.notifier).notify(orderId);
      ref.invalidate(ordersListProvider);
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final body = m.body?.trim() ?? '';
    messenger.showSnackBar(SnackBar(
      key: const Key('push-banner'),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 6),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(foregroundTitle(m), style: const TextStyle(fontWeight: FontWeight.bold)),
          if (body.isNotEmpty) Text(body),
        ],
      ),
      action: SnackBarAction(label: 'Apri', onPressed: () => _open(m.data)),
    ));
  }

  @override
  void initState() {
    super.initState();
    // Si ascolta il provider: Firebase può partire più tardi (PushSetupController.retry).
    ref.listenManual<MessagingFacade?>(messagingFacadeProvider, (_, next) => _bind(next), fireImmediately: true);
  }

  void _bind(MessagingFacade? messaging) {
    _cancelSubs();
    if (messaging == null) return;
    void log(Object e) => debugPrint('Push: errore su una notifica (${e.runtimeType})');
    _subs.add(messaging.onMessageOpenedApp.listen(_open, onError: log));
    _subs.add(messaging.onMessage.listen(_foreground, onError: log));
    Future.sync(messaging.getInitialMessage).then(_open, onError: log);
  }

  void _cancelSubs() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
  }

  @override
  void dispose() {
    _cancelSubs();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
