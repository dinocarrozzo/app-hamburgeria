import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/load_errors.dart';

/// Promozione o avviso inviato (RPC `public_campaigns` / `public_campaign` di 0019: solo
/// quelle inviate negli ultimi 30 giorni, visibili anche agli ospiti).
class Campaign {
  const Campaign({
    required this.id,
    required this.kind,
    required this.title,
    required this.body,
    this.imageUrl,
    this.deepLink,
    this.sentAt,
  });

  final String id;

  /// `promotion` o `info`.
  final String kind;
  final String title;
  final String body;
  final String? imageUrl;

  /// Collegamento `hamburgeria://...` già validato dal server (`campaign_deep_link_ok`);
  /// l'app lo ricontrolla con `routeForLink` prima di seguirlo.
  final String? deepLink;
  final DateTime? sentAt;

  bool get isPromotion => kind == 'promotion';

  factory Campaign.fromJson(Map<String, dynamic> json) => Campaign(
        id: json['id'] as String,
        kind: json['kind'] as String? ?? 'info',
        title: json['title'] as String,
        body: json['body'] as String,
        imageUrl: json['image_url'] as String?,
        deepLink: json['deep_link'] as String?,
        sentAt: json['sent_at'] == null ? null : DateTime.parse(json['sent_at'] as String).toUtc(),
      );
}

abstract class CampaignsRepository {
  /// Le più recenti (al massimo 10).
  Future<List<Campaign>> recent();

  /// Una campagna; null se non esiste o non è più pubblica (`campaign_not_found`).
  Future<Campaign?> byId(String id);
}

final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');

class SupabaseCampaignsRepository implements CampaignsRepository {
  SupabaseCampaignsRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<List<Campaign>> recent() async {
    final rows = await _client.rpc('public_campaigns', params: {'p_limit': 10});
    return [for (final r in rows as List) Campaign.fromJson(Map<String, dynamic>.from(r as Map))];
  }

  @override
  Future<Campaign?> byId(String id) async {
    if (!_uuid.hasMatch(id)) return null;
    try {
      final row = await _client.rpc('public_campaign', params: {'p_campaign_id': id});
      return Campaign.fromJson(Map<String, dynamic>.from(row as Map));
    } catch (e) {
      if (rpcErrorCode(e) == 'campaign_not_found') return null;
      rethrow;
    }
  }
}

/// Sovrascritto in `main.dart` (e nei test).
final campaignsRepositoryProvider = Provider<CampaignsRepository>(
  (ref) => throw UnimplementedError('campaignsRepositoryProvider non sovrascritto'),
);

final campaignsProvider = FutureProvider<List<Campaign>>(
  (ref) => ref.watch(campaignsRepositoryProvider).recent(),
  retry: (_, _) => null,
);

final campaignProvider = FutureProvider.family<Campaign?, String>(
  (ref, id) => ref.watch(campaignsRepositoryProvider).byId(id),
  retry: (_, _) => null,
);
