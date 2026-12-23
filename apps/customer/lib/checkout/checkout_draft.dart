/// Dati del checkout pronti per `place_order` (piano D3) e loro impronta.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;

import '../cart/cart_models.dart';
import 'time_slots.dart';

class CheckoutDraft {
  const CheckoutDraft({
    required this.cart,
    required this.type,
    required this.requestedTime,
    this.atOpening,
    required this.customerName,
    required this.phone,
    required this.email,
    this.address = '',
    this.addressNotes = '',
    this.note = '',
    this.zoneId,
    this.destLat,
    this.destLng,
    this.rewardId,
  });

  final Cart cart;
  final OrderType type;

  /// null = «prima possibile», oppure «appena aprite» con [atOpening].
  final DateTime? requestedTime;

  /// Ordine a sede chiusa «appena aprite»: l'istante di apertura mostrato al cliente. Si manda con
  /// `asap` come conferma: il server rifiuta un `asap` a sede chiusa senza questo orario (0032).
  final DateTime? atOpening;
  final String customerName;
  final String phone;
  final String email;
  final String address;
  final String addressNotes;
  final String note;
  final String? zoneId;
  final double? destLat;
  final double? destLng;
  final String? rewardId;

  bool get isDelivery => type == OrderType.delivery;

  static String? _text(String v) {
    final t = v.trim();
    return t.isEmpty ? null : t;
  }

  /// Orario in UTC ISO troncato al minuto (il server lo tronca comunque, decisions §11).
  static String? wireTime(DateTime? t) {
    if (t == null) return null;
    final u = t.toUtc();
    return DateTime.utc(u.year, u.month, u.day, u.hour, u.minute).toIso8601String();
  }

  /// Parametri di `place_order` per nome, senza la chiave di idempotenza. Indirizzo, note
  /// dell'indirizzo, coordinate e zona solo per la consegna.
  Map<String, dynamic> params() => {
        'p_location_id': cart.locationId,
        'p_type': type.wire,
        'p_time_mode': requestedTime == null ? 'asap' : 'scheduled',
        'p_requested_time': wireTime(requestedTime ?? atOpening),
        'p_phone': phone.trim(),
        'p_email': _text(email),
        'p_address': isDelivery ? _text(address) : null,
        'p_note': _text(note),
        'p_items': [for (final l in cart.lines) l.toOrderItem()],
        'p_reward_id': rewardId,
        'p_customer_name': _text(customerName),
        'p_address_notes': isDelivery ? _text(addressNotes) : null,
        'p_dest_lat': isDelivery ? destLat : null,
        'p_dest_lng': isDelivery ? destLng : null,
        'p_zone_id': isDelivery ? zoneId : null,
      };

  /// Impronta stabile di TUTTO ciò che si invia (sede, righe, premio, ogni campo): stessa
  /// impronta = stessa chiave di idempotenza (piano D15). È lo SHA-256 del JSON canonico
  /// dei parametri (chiavi in ordine alfabetico): sul telefono si salva solo questo, mai
  /// nome, telefono, indirizzo o coordinate in chiaro (revisione D, MD1).
  String fingerprint() => sha256.convert(utf8.encode(canonicalJson())).toString();

  /// JSON canonico dei parametri (solo in memoria: serve all'impronta).
  String canonicalJson() => jsonEncode(_canonical(params()));

  static Object? _canonical(Object? v) {
    if (v is Map) {
      final keys = v.keys.map((k) => k.toString()).toList()..sort();
      return {for (final k in keys) k: _canonical(v[k])};
    }
    if (v is List) return [for (final x in v) _canonical(x)];
    return v;
  }
}
