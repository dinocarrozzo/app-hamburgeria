import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/expect_row.dart';
import '../menu/menu_models.dart' show Category;
import 'loyalty_models.dart';

/// Accesso alla fedeltà (solo admin: RLS su `loyalty_rules` e `rewards`).
abstract class LoyaltyRepository {
  /// La regola attiva, altrimenti l'eventuale riga inattiva esistente (così l'editor la
  /// modifica sul posto); null se non c'è alcuna regola.
  Future<LoyaltyRule?> activeRule();

  /// Update se la regola ha un id, insert altrimenti. Restituisce l'id della riga scritta
  /// (quello della riga inserita): la pagina lo usa subito, così una ricarica fallita non
  /// può portare a un secondo insert.
  Future<String> saveRule(LoyaltyRule rule);
  Future<List<Reward>> rewards();

  /// Update se il premio ha un id, insert altrimenti.
  Future<void> saveReward(Reward reward);
  Future<void> deleteReward(String id);
  Future<List<Category>> categories();
}

/// Sovrascritto in `main.dart` (e nei test).
final loyaltyRepositoryProvider = Provider<LoyaltyRepository>(
  (ref) => throw UnimplementedError('loyaltyRepositoryProvider non sovrascritto'),
);

const _genericError = 'Operazione non riuscita. Riprova.';

/// Messaggi italiani per gli errori della fedeltà; mai testo grezzo.
String describeLoyaltyError(Object error) {
  if (error is! PostgrestException) return _genericError;
  if (error.code == '23514') return 'Valore fuori dai limiti consentiti';
  if (error.code == '23505') return 'Esiste già una regola attiva';
  if (error.code == '42501' || error.message.trim() == 'forbidden') {
    return 'Operazione non consentita';
  }
  return _genericError;
}

class SupabaseLoyaltyRepository implements LoyaltyRepository {
  SupabaseLoyaltyRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<LoyaltyRule?> activeRule() async {
    final rows = await _client
        .from('loyalty_rules')
        .select('id, mode, points_per_unit, category_ids, active')
        .order('active', ascending: false)
        .order('id', ascending: true)
        .limit(1);
    return rows.isEmpty ? null : LoyaltyRule.fromJson(rows.first);
  }

  @override
  Future<String> saveRule(LoyaltyRule rule) async {
    final id = rule.id;
    if (id == null) {
      final rows = await _client.from('loyalty_rules').insert(rule.toRow()).select('id');
      if (rows.isEmpty) throw StateError('nessuna riga inserita');
      return rows.first['id'] as String;
    }
    await expectRow(_client.from('loyalty_rules').update(rule.toRow()).eq('id', id).select('id'));
    return id;
  }

  @override
  Future<List<Reward>> rewards() async {
    final rows = await _client
        .from('rewards')
        .select('id, name, points_cost, active')
        .order('points_cost', ascending: true)
        .order('name', ascending: true);
    return [for (final r in rows) Reward.fromJson(r)];
  }

  @override
  Future<void> saveReward(Reward reward) async {
    final id = reward.id;
    if (id == null) {
      await _client.from('rewards').insert(reward.toRow());
    } else {
      await expectRow(_client.from('rewards').update(reward.toRow()).eq('id', id).select('id'));
    }
  }

  @override
  Future<void> deleteReward(String id) =>
      expectRow(_client.from('rewards').delete().eq('id', id).select('id'));

  @override
  Future<List<Category>> categories() async {
    final rows = await _client
        .from('categories')
        .select('id, name, sort_order')
        .order('sort_order', ascending: true)
        .order('name', ascending: true);
    return [for (final r in rows) Category.fromJson(r)];
  }
}
