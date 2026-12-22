import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/expect_row.dart';
import '../orders/order_models.dart' show LocationInfo;
import 'campaign_models.dart';

/// Elemento scelto come destinazione di un collegamento diretto.
class LinkOption {
  const LinkOption(this.id, this.label);

  final String id;
  final String label;
}

/// Prodotto collegabile: gli stessi nomi si ripetono tra sedi e categorie, quindi l'etichetta è
/// «Nome — Categoria (Sede, Sede)». Le sedi vengono da `location_products` (il menu di una sede).
class ProductOption extends LinkOption {
  ProductOption({
    required String id,
    required this.name,
    required this.category,
    this.locations = const [],
  }) : super(id, _label(name, category, locations));

  final String name;
  final String category;
  final List<LocationInfo> locations;

  /// Sede in cui il cliente può ordinare il prodotto dall'app (come `productLookupProvider`
  /// dell'app clienti: conta `orders_supported`; `orders_enabled` è l'interruttore del momento).
  bool get orderableInApp => locations.any((l) => l.ordersSupported);

  static String _label(String name, String category, List<LocationInfo> locations) {
    final where = locations.isEmpty ? 'nessuna sede' : locations.map((l) => l.name).join(', ');
    return category.isEmpty ? '$name ($where)' : '$name — $category ($where)';
  }

  /// Ordine dell'elenco: sede, categoria, nome (senza maiuscole/minuscole).
  static int compare(ProductOption a, ProductOption b) {
    String site(ProductOption p) => p.locations.map((l) => l.name.toLowerCase()).join(',');
    final c = site(a).compareTo(site(b));
    if (c != 0) return c;
    final k = a.category.toLowerCase().compareTo(b.category.toLowerCase());
    return k != 0 ? k : a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }
}

/// Elementi da cui scegliere il collegamento diretto (elenco chiuso).
class LinkTargets {
  const LinkTargets({this.locations = const [], this.news = const [], this.products = const []});

  final List<LocationInfo> locations;
  final List<LinkOption> news;
  final List<ProductOption> products;
}

/// Promozioni e avvisi (solo admin: RLS su `campaigns`, RPC che rifiutano gli altri ruoli).
abstract class CampaignsRepository {
  /// Tutte le campagne, le più recenti prima.
  Future<List<Campaign>> list();

  /// Insert (senza id) o update di una bozza; restituisce l'id.
  Future<String> save(CampaignDraft draft);
  Future<void> delete(String id);
  Future<Audience> preview(String id);

  /// Destinatari di una bozza non ancora salvata (`preview_audience`, 0030).
  Future<Audience> previewAudience(CampaignKind kind, CampaignSegment segment);

  /// `send_campaign(id, force)`. `frequency_limit_exceeded` diventa [LimitExceeded] (non
  /// un'eccezione); ogni altro errore si propaga.
  Future<SendOutcome> send(String id, {required bool force});
  Future<void> cancel(String id);

  /// Carica nel bucket `promo-images` e restituisce l'URL pubblico.
  Future<String> uploadImage(Uint8List bytes, String extension);
  Future<LinkTargets> linkTargets();
}

/// Sovrascritto in `main.dart` (e nei test).
final campaignsRepositoryProvider = Provider<CampaignsRepository>(
  (ref) => throw UnimplementedError('campaignsRepositoryProvider non sovrascritto'),
);

const promoImagesBucket = 'promo-images';

String _two(int n) => n.toString().padLeft(2, '0');

/// `campaigns/20261210-183005-1a2b3c4d5e6f.png`: solo caratteri ammessi dal database
/// (`campaign_image_url_ok`), nessun nome originale del file (niente dati personali).
String promoImagePath(DateTime now, String extension, Random random) {
  final u = now.toUtc();
  final rand = List.generate(12, (_) => random.nextInt(16).toRadixString(16)).join();
  return 'campaigns/${u.year}${_two(u.month)}${_two(u.day)}-${_two(u.hour)}${_two(u.minute)}${_two(u.second)}'
      '-$rand.$extension';
}

class SupabaseCampaignsRepository implements CampaignsRepository {
  SupabaseCampaignsRepository(this._client, {DateTime Function()? clock, Random? random, this.productPageSize = 1000})
      : _clock = clock ?? DateTime.now,
        _random = random ?? Random.secure();

  final SupabaseClient _client;

  /// Righe per richiesta dei prodotti (il limite del server è 1000): si leggono tutte, a pagine.
  final int productPageSize;
  final DateTime Function() _clock;
  final Random _random;

  static const _columns = 'id, kind, title, body, image_url, deep_link, segment, scheduled_at, status, '
      'created_at, send_started_at, sent_at, recipients_count, skipped_recent, limit_overridden';

  @override
  Future<List<Campaign>> list() async {
    final rows = await _client.from('campaigns').select(_columns).order('created_at', ascending: false).limit(300);
    return [for (final r in rows) Campaign.fromJson(r)];
  }

  @override
  Future<String> save(CampaignDraft draft) async {
    final id = draft.id;
    if (id == null) {
      final row = await _client.from('campaigns').insert(draft.toRow()).select('id').single();
      return row['id'] as String;
    }
    await expectRow(_client.from('campaigns').update(draft.toRow()).eq('id', id).select('id'));
    return id;
  }

  @override
  Future<void> delete(String id) => expectRow(_client.from('campaigns').delete().eq('id', id).select('id'));

  @override
  Future<Audience> preview(String id) async {
    final r = await _client.rpc('preview_campaign', params: {'p_campaign_id': id});
    return Audience.tryParse(r) ?? (throw StateError('anteprima non leggibile'));
  }

  @override
  Future<Audience> previewAudience(CampaignKind kind, CampaignSegment segment) async {
    final r = await _client.rpc('preview_audience', params: {'p_kind': kind.db, 'p_segment': segment.toJson()});
    return Audience.tryParse(r) ?? (throw StateError('conteggio non leggibile'));
  }

  @override
  Future<SendOutcome> send(String id, {required bool force}) async {
    try {
      final r = await _client.rpc('send_campaign', params: {'p_campaign_id': id, 'p_force': force});
      return parseSendResult(r);
    } on PostgrestException catch (e) {
      final limit = limitExceededFrom(e);
      if (limit != null) return limit;
      rethrow;
    }
  }

  @override
  Future<void> cancel(String id) => _client.rpc('cancel_campaign', params: {'p_campaign_id': id});

  @override
  Future<String> uploadImage(Uint8List bytes, String extension) async {
    final ext = extension.toLowerCase();
    final type = imageContentTypes[ext] ?? (throw ArgumentError('estensione non ammessa'));
    final path = promoImagePath(_clock(), ext, _random);
    final bucket = _client.storage.from(promoImagesBucket);
    await bucket.uploadBinary(path, bytes, fileOptions: FileOptions(contentType: type, upsert: false));
    return bucket.getPublicUrl(path);
  }

  /// Tutti i prodotti, a pagine con ordine stabile (nome, id), fino a [_maxProductPages] pagine
  /// (con 1000 per pagina: 20.000 prodotti, oltre l'elenco finirebbe senza avviso: errore).
  Future<List<Map<String, dynamic>>> _allProducts() async {
    final rows = <Map<String, dynamic>>[];
    for (var page = 0; page < _maxProductPages; page++) {
      final chunk = await _client
          .from('products')
          .select('id, name, categories(name), location_products(location_id)')
          .order('name', ascending: true)
          .order('id', ascending: true)
          .range(page * productPageSize, (page + 1) * productPageSize - 1);
      rows.addAll(chunk);
      if (chunk.length < productPageSize) return rows;
    }
    throw StateError('troppi prodotti per l\'elenco');
  }

  static const _maxProductPages = 20;

  @override
  Future<LinkTargets> linkTargets() async {
    final results = await Future.wait<List<Map<String, dynamic>>>([
      _client.from('locations').select('id, name, orders_enabled, orders_supported').order('name', ascending: true),
      _client.from('news').select('id, title').order('published_at', ascending: false).limit(100),
      _allProducts(),
    ]);
    final locations = [for (final r in results[0]) LocationInfo.fromJson(r)];
    final byId = {for (final l in locations) l.id: l};
    final products = [
      for (final r in results[2])
        ProductOption(
          id: r['id'] as String,
          name: r['name'] as String,
          category: ((r['categories'] as Map?)?['name'] as String?) ?? '',
          locations: [
            for (final lp in (r['location_products'] as List? ?? const []))
              ?byId[(lp as Map)['location_id']],
          ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
        ),
    ]..sort(ProductOption.compare);
    return LinkTargets(
      locations: locations,
      news: [for (final r in results[1]) LinkOption(r['id'] as String, r['title'] as String)],
      products: products,
    );
  }
}
