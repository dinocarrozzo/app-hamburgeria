import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/session.dart';
import 'loyalty_models.dart';

abstract class LoyaltyRepository {
  /// Regola e premi attivi (`loyalty_program()`, anche per gli ospiti).
  Future<LoyaltyProgram> program();

  /// Saldo dell'utente collegato (`loyalty_balance`).
  Future<int> balance(String userId);

  /// Movimenti dell'utente, dal più recente.
  Future<List<LoyaltyMovement>> movements(String userId, {int limit = 50});
}

class SupabaseLoyaltyRepository implements LoyaltyRepository {
  SupabaseLoyaltyRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<LoyaltyProgram> program() async {
    final json = await _client.rpc('loyalty_program');
    return LoyaltyProgram.fromJson(Map<String, dynamic>.from(json as Map));
  }

  @override
  Future<int> balance(String userId) async {
    final value = await _client.rpc('loyalty_balance', params: {'p_user': userId});
    return (value as num).toInt();
  }

  @override
  Future<List<LoyaltyMovement>> movements(String userId, {int limit = 50}) async {
    // Filtro esplicito sull'utente: la RLS lascerebbe leggere tutto a un admin.
    final rows = await _client
        .from('loyalty_ledger')
        .select('id, delta, reason, created_at')
        .eq('user_id', userId)
        .order('created_at', ascending: false)
        .order('id', ascending: false)
        .limit(limit);
    return [for (final r in rows) LoyaltyMovement.fromJson(r)];
  }
}

/// Sovrascritto in `main.dart` (e nei test).
final loyaltyRepositoryProvider = Provider<LoyaltyRepository>(
  (ref) => throw UnimplementedError('loyaltyRepositoryProvider non sovrascritto'),
);

final loyaltyProgramProvider = FutureProvider<LoyaltyProgram>(
  (ref) => ref.watch(loyaltyRepositoryProvider).program(),
  retry: (_, _) => null,
);

/// Saldo dell'utente collegato; null per l'ospite.
final loyaltyBalanceProvider = FutureProvider<int?>(
  (ref) async {
    final userId = await ref.watch(authUserIdProvider.future);
    if (userId == null) return null;
    return ref.watch(loyaltyRepositoryProvider).balance(userId);
  },
  retry: (_, _) => null,
);

/// Movimenti dell'utente collegato; vuoto per l'ospite.
final loyaltyMovementsProvider = FutureProvider<List<LoyaltyMovement>>(
  (ref) async {
    final userId = await ref.watch(authUserIdProvider.future);
    if (userId == null) return const [];
    return ref.watch(loyaltyRepositoryProvider).movements(userId);
  },
  retry: (_, _) => null,
);
