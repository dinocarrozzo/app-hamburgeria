import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/expect_row.dart';
import '../orders/order_models.dart' show LocationInfo;
import 'news_models.dart';

/// Accesso alle novità (solo admin: RLS su `news`; l'admin vede anche bozze e programmate).
abstract class NewsRepository {
  /// Tutte le novità, la più recente per prima.
  Future<List<NewsItem>> list();

  /// Update se la novità ha un id, insert altrimenti; restituisce l'id.
  Future<String> save(NewsItem item);
  Future<void> delete(String id);
  Future<List<LocationInfo>> locations();
}

/// Sovrascritto in `main.dart` (e nei test).
final newsRepositoryProvider = Provider<NewsRepository>(
  (ref) => throw UnimplementedError('newsRepositoryProvider non sovrascritto'),
);

const _genericError = 'Operazione non riuscita. Riprova.';

/// Messaggi italiani per gli errori delle novità; mai testo grezzo.
String describeNewsError(Object error) {
  if (error is! PostgrestException) return _genericError;
  if (error.code == '23514') return 'Valore fuori dai limiti consentiti';
  if (error.code == '42501' || error.message.trim() == 'forbidden') {
    return 'Operazione non consentita';
  }
  return _genericError;
}

class SupabaseNewsRepository implements NewsRepository {
  SupabaseNewsRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<List<NewsItem>> list() async {
    final rows = await _client
        .from('news')
        .select('id, title, body, image_url, location_id, published_at')
        .order('published_at', ascending: false);
    return [for (final r in rows) NewsItem.fromJson(r)];
  }

  @override
  Future<String> save(NewsItem item) async {
    final id = item.id;
    if (id == null) {
      final row = await _client.from('news').insert(item.toRow()).select('id').single();
      return row['id'] as String;
    }
    await expectRow(_client.from('news').update(item.toRow()).eq('id', id).select('id'));
    return id;
  }

  @override
  Future<void> delete(String id) =>
      expectRow(_client.from('news').delete().eq('id', id).select('id'));

  @override
  Future<List<LocationInfo>> locations() async {
    final rows = await _client
        .from('locations')
        .select('id, name, orders_enabled, orders_supported')
        .order('name', ascending: true);
    return [for (final r in rows) LocationInfo.fromJson(r)];
  }
}
