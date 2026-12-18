import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Profilo del cliente (tabella `profiles`, solo la propria riga per RLS).
class CustomerProfile {
  const CustomerProfile({
    required this.id,
    required this.role,
    this.fullName,
    this.phone,
    this.email,
  });

  final String id;

  /// Valore grezzo di `profiles.role`: l'app la usa chiunque (anche staff o rider che
  /// ordinano), ma solo `customer` può eliminare l'account dall'app (D10).
  final String role;
  final String? fullName;
  final String? phone;
  final String? email;

  bool get isCustomer => role == 'customer';

  factory CustomerProfile.fromRow(Map<String, dynamic> row) => CustomerProfile(
        id: row['id'] as String,
        // Ruolo assente: ripiego restrittivo (non cliente), così l'eliminazione self-service
        // dell'account resta riservata a chi è davvero `customer`.
        role: (row['role'] as String?) ?? '',
        fullName: row['full_name'] as String?,
        phone: row['phone'] as String?,
        email: row['email'] as String?,
      );
}

/// Lettura del profilo. Il Blocco E aggiunge modifica, esportazione ed eliminazione.
abstract class ProfileRepository {
  Future<CustomerProfile> load(String userId);
}

class SupabaseProfileRepository implements ProfileRepository {
  SupabaseProfileRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<CustomerProfile> load(String userId) async {
    final row = await _client
        .from('profiles')
        .select('id, role, full_name, phone, email')
        .eq('id', userId)
        .maybeSingle();
    if (row == null) throw StateError('profilo non trovato');
    return CustomerProfile.fromRow(row);
  }
}

/// Sovrascritto in `main.dart` (e nei test).
final profileRepositoryProvider = Provider<ProfileRepository>(
  (ref) => throw UnimplementedError('profileRepositoryProvider non sovrascritto'),
);
