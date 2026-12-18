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

/// Profilo e diritti GDPR (piano E4).
abstract class ProfileRepository {
  Future<CustomerProfile> load(String userId);

  /// Nome e telefono (le sole colonne con grant UPDATE, 0002). Una modifica che non tocca
  /// nessuna riga (RLS, profilo sparito) è un errore, non un successo silenzioso.
  Future<CustomerProfile> update(String userId, {required String fullName, required String phone});

  /// `export_my_data` (0020): il JSON da consegnare così com'è al cliente.
  Future<Map<String, dynamic>> exportData();

  /// `delete_my_account` (0020).
  Future<void> deleteAccount();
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

  @override
  Future<CustomerProfile> update(String userId, {required String fullName, required String phone}) async {
    final row = await _client
        .from('profiles')
        .update({'full_name': fullName, 'phone': phone})
        .eq('id', userId)
        .select('id, role, full_name, phone, email')
        .maybeSingle();
    if (row == null) throw StateError('profilo non aggiornato');
    return CustomerProfile.fromRow(row);
  }

  @override
  Future<Map<String, dynamic>> exportData() async {
    final json = await _client.rpc('export_my_data');
    return Map<String, dynamic>.from(json as Map);
  }

  @override
  Future<void> deleteAccount() => _client.rpc('delete_my_account');
}

/// Sovrascritto in `main.dart` (e nei test).
final profileRepositoryProvider = Provider<ProfileRepository>(
  (ref) => throw UnimplementedError('profileRepositoryProvider non sovrascritto'),
);
