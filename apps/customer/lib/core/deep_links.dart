/// Collegamenti `hamburgeria://` -> percorso del router.
///
/// Elenco CHIUSO identico a `campaign_deep_link_ok` (supabase/migrations/0015): promo, news,
/// product con UUID, menu con `?location=<uuid>` facoltativo. `orders/<uuid>` NON è
/// accettato da fuori (non è nell'elenco del server): il tocco sulle notifiche d'ordine
/// costruisce il percorso con [routeForOrderId], senza passare da qui.
/// UUID solo minuscoli (come li restituisce Postgres). Il confronto è sulla stringa grezza:
/// `Uri` normalizzerebbe in minuscolo schema e host e accetterebbe forme che il server
/// rifiuta. Tutto il resto -> null (l'app apre la home).
library;

const _uuid = '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';

final _itemLink = RegExp('^hamburgeria://(promo|news|product)/($_uuid)\$');
final _menuLink = RegExp('^hamburgeria://menu(?:\\?location=($_uuid))?\$');
final _uuidOnly = RegExp('^$_uuid\$');

String? routeForLink(String? link) {
  if (link == null) return null;
  final value = link.trim();
  final item = _itemLink.firstMatch(value);
  if (item != null) return '/${item.group(1)}/${item.group(2)}';
  final menu = _menuLink.firstMatch(value);
  if (menu != null) {
    final location = menu.group(1);
    return location == null ? '/menu' : '/menu?location=$location';
  }
  return null;
}

/// Percorso del dettaglio ordine da un `order_id` (dati di una notifica): solo UUID minuscoli.
String? routeForOrderId(String? orderId) =>
    orderId != null && _uuidOnly.hasMatch(orderId) ? '/orders/$orderId' : null;
