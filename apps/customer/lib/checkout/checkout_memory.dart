import 'dart:convert';

import '../core/key_value_store.dart';

/// Ultimo indirizzo, note e comune usati, salvati solo sul telefono (piano D19).
const checkoutMemoryKey = 'checkout_address_v1';

class CheckoutMemory {
  const CheckoutMemory({this.address = '', this.addressNotes = '', this.zoneId});

  final String address;
  final String addressNotes;
  final String? zoneId;

  static CheckoutMemory read(KeyValueStore store) {
    try {
      final raw = store.getString(checkoutMemoryKey);
      if (raw == null) return const CheckoutMemory();
      final m = jsonDecode(raw) as Map;
      return CheckoutMemory(
        address: m['address'] as String? ?? '',
        addressNotes: m['address_notes'] as String? ?? '',
        zoneId: m['zone_id'] as String?,
      );
    } catch (_) {
      return const CheckoutMemory();
    }
  }

  Future<void> save(KeyValueStore store) async {
    try {
      await store.setString(
          checkoutMemoryKey, jsonEncode({'address': address, 'address_notes': addressNotes, 'zone_id': zoneId}));
    } catch (_) {}
  }
}
