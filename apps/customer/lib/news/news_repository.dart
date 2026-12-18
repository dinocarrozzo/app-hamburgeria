import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Novità pubblicate (tabella `news`, RLS di 0006: solo `published_at <= now()`).
class NewsItem {
  const NewsItem({
    required this.id,
    required this.title,
    required this.body,
    this.imageUrl,
    this.locationId,
    required this.publishedAt,
  });

  final String id;
  final String title;
  final String body;
  final String? imageUrl;

  /// null = tutte le sedi.
  final String? locationId;
  final DateTime publishedAt;

  factory NewsItem.fromJson(Map<String, dynamic> json) => NewsItem(
        id: json['id'] as String,
        title: json['title'] as String,
        body: json['body'] as String,
        imageUrl: json['image_url'] as String?,
        locationId: json['location_id'] as String?,
        publishedAt: DateTime.parse(json['published_at'] as String).toUtc(),
      );
}

abstract class NewsRepository {
  /// Novità della sede [locationId] e di tutte le sedi, dalla più recente.
  Future<List<NewsItem>> latest({String? locationId, int limit = 20});

  /// Una novità; null se non esiste o non è (più) pubblicata.
  Future<NewsItem?> byId(String id);
}

const _newsColumns = 'id, title, body, image_url, location_id, published_at';

final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');

class SupabaseNewsRepository implements NewsRepository {
  SupabaseNewsRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<List<NewsItem>> latest({String? locationId, int limit = 20}) async {
    var query = _client.from('news').select(_newsColumns);
    if (locationId != null && _uuid.hasMatch(locationId)) {
      query = query.or('location_id.is.null,location_id.eq.$locationId');
    } else {
      query = query.isFilter('location_id', null);
    }
    final rows = await query.order('published_at', ascending: false).order('id').limit(limit);
    return [for (final r in rows) NewsItem.fromJson(r)];
  }

  @override
  Future<NewsItem?> byId(String id) async {
    if (!_uuid.hasMatch(id)) return null;
    final row = await _client.from('news').select(_newsColumns).eq('id', id).maybeSingle();
    return row == null ? null : NewsItem.fromJson(row);
  }
}

/// Sovrascritto in `main.dart` (e nei test).
final newsRepositoryProvider = Provider<NewsRepository>(
  (ref) => throw UnimplementedError('newsRepositoryProvider non sovrascritto'),
);

/// Novità di una sede (null = solo quelle per tutte le sedi).
final newsListProvider = FutureProvider.family<List<NewsItem>, String?>(
  (ref, locationId) => ref.watch(newsRepositoryProvider).latest(locationId: locationId),
  retry: (_, _) => null,
);

final newsItemProvider = FutureProvider.family<NewsItem?, String>(
  (ref, id) => ref.watch(newsRepositoryProvider).byId(id),
  retry: (_, _) => null,
);
