import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/role_provider.dart';
import '../menu/menu_dialogs.dart' show confirmMenuAction;
import '../orders/order_format.dart' show clockProvider;
import '../orders/order_models.dart' show LocationInfo;
import '../promotions/campaigns_repository.dart';
import 'news_dialogs.dart';
import 'news_models.dart';
import 'news_push_flow.dart';
import 'news_repository.dart';

/// Le novità lette dal server hanno sempre una data.
DateTime _at(NewsItem n) => n.publishedAt ?? DateTime.fromMillisecondsSinceEpoch(0);

/// Sezione "Novità" (registrata in `main.dart`). Solo admin: per gli altri profili
/// nessun controllo, solo "Non autorizzato".
class NewsPage extends ConsumerWidget {
  const NewsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider).value;
    if (profile == null) return const Center(child: CircularProgressIndicator());
    if (profile.role != AppRole.admin) return const Center(child: Text('Non autorizzato'));
    return NewsView(key: ValueKey(profile.id));
  }
}

class NewsView extends ConsumerStatefulWidget {
  const NewsView({super.key});

  @override
  ConsumerState<NewsView> createState() => _NewsViewState();
}

class _NewsViewState extends ConsumerState<NewsView> {
  late final NewsRepository _repo;
  bool _loading = true;
  bool _loadError = false;
  bool _busy = false;
  List<NewsItem> _items = const [];
  List<LocationInfo> _locations = const [];

  @override
  void initState() {
    super.initState();
    _repo = ref.read(newsRepositoryProvider);
    unawaited(_load());
  }

  List<NewsItem> _sorted(List<NewsItem> items) =>
      [...items]..sort((a, b) => _at(b).compareTo(_at(a)));

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = false;
    });
    try {
      final results = await Future.wait<Object>([_repo.list(), _repo.locations()]);
      if (!mounted) return;
      setState(() {
        _items = _sorted(results[0] as List<NewsItem>);
        _locations = results[1] as List<LocationInfo>;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = true;
      });
    }
  }

  Future<void> _reloadList() async {
    try {
      final items = await _repo.list();
      if (mounted) setState(() => _items = _sorted(items));
    } catch (_) {
      if (mounted) _snack("Impossibile aggiornare l'elenco. Riprova.");
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Una scrittura alla volta; poi si ricarica l'elenco (sempre, anche dopo un errore).
  /// `true` se è riuscita.
  Future<bool> _run(Future<void> Function() action) async {
    if (_busy) return false;
    setState(() => _busy = true);
    try {
      await action();
      return true;
    } catch (e) {
      if (mounted) _snack(describeNewsError(e));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
      await _reloadList();
    }
  }

  Future<void> _edit([NewsItem? existing]) async {
    final result = await NewsDialog.show(context, existing: existing, locations: _locations);
    if (result == null || !mounted) return;
    late final String id;
    final saved = await _run(() async => id = await _repo.save(result.item));
    if (saved && result.notify && mounted) await _notify(result.item.withId(id));
  }

  /// Prepara la notifica di una novità pubblicata: nulla parte senza la conferma finale.
  Future<void> _notify(NewsItem item) => _run(() => runNewsPushFlow(
        context,
        repo: ref.read(campaignsRepositoryProvider),
        news: item,
        clock: ref.read(clockProvider),
        notify: (m) {
          if (mounted) _snack(m);
        },
      ));

  Future<void> _delete(NewsItem item) async {
    final ok = await confirmMenuAction(context,
        title: 'Eliminare la novità "${item.title}"?', yes: 'Elimina');
    if (!ok || !mounted) return;
    await _run(() => _repo.delete(item.id!));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_loadError) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Impossibile caricare le novità'),
            const SizedBox(height: 8),
            FilledButton(onPressed: _load, child: const Text('Riprova')),
          ],
        ),
      );
    }
    final text = Theme.of(context).textTheme;
    final now = ref.watch(clockProvider)();
    final names = {for (final l in _locations) l.id: l.name};
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Novità', style: text.headlineMedium?.copyWith(fontWeight: FontWeight.bold)),
            ),
            FilledButton.icon(
              key: const ValueKey('add-news'),
              onPressed: _busy ? null : () => _edit(),
              icon: const Icon(Icons.add),
              label: const Text('Nuova novità'),
            ),
          ],
        ),
        if (_items.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Nessuna novità')),
        for (final n in _items) _tile(n, now, names),
      ],
    );
  }

  Widget _tile(NewsItem n, DateTime now, Map<String, String> names) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: ValueKey('news-${n.id}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(n.title, style: text.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Text(n.body, maxLines: 3, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(newsLocationLabel(n.locationId, names), key: ValueKey('news-location-${n.id}')),
                      Text(formatNewsDate(_at(n))),
                      if (n.isScheduled(now))
                        Chip(
                          key: ValueKey('news-badge-${n.id}'),
                          label: const Text('Bozza/Programmata'),
                          backgroundColor: scheme.tertiaryContainer,
                        ),
                    ],
                  ),
                  // solo se pubblicata: il collegamento della notifica deve aprirsi
                  if (!n.isScheduled(now)) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: ValueKey('notify-news-${n.id}'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                      onPressed: _busy ? null : () => _notify(n),
                      icon: const Icon(Icons.send),
                      label: const Text('Invia come notifica'),
                    ),
                  ],
                ],
              ),
            ),
            IconButton(
              key: ValueKey('edit-news-${n.id}'),
              tooltip: 'Modifica',
              onPressed: _busy ? null : () => _edit(n),
              icon: const Icon(Icons.edit),
            ),
            IconButton(
              key: ValueKey('delete-news-${n.id}'),
              tooltip: 'Elimina',
              onPressed: _busy ? null : () => _delete(n),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
      ),
    );
  }
}
