import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/role_provider.dart';
import '../menu/menu_dialogs.dart' show confirmMenuAction;
import '../news/news_models.dart' show formatNewsDate;
import '../orders/order_format.dart' show clockProvider;
import 'campaign_dialog.dart';
import 'campaign_models.dart';
import 'campaign_send_flow.dart';
import 'campaigns_repository.dart';

/// Un invio in corso da più di così senza concludersi è segnalato (job dei lotti fermo?).
const _stuckAfter = Duration(minutes: 15);

/// Ricarico automatico dell'elenco finché c'è un invio in corso o programmato (§19, I1).
const autoRefreshInterval = Duration(seconds: 20);

/// Sezione "Promozioni" (registrata in `main.dart`). Solo admin: per gli altri profili
/// nessun controllo, solo "Non autorizzato".
class PromotionsPage extends ConsumerWidget {
  const PromotionsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider).value;
    if (profile == null) return const Center(child: CircularProgressIndicator());
    if (profile.role != AppRole.admin) return const Center(child: Text('Non autorizzato'));
    return PromotionsView(key: ValueKey(profile.id));
  }
}

class PromotionsView extends ConsumerStatefulWidget {
  const PromotionsView({super.key});

  @override
  ConsumerState<PromotionsView> createState() => _PromotionsViewState();
}

class _PromotionsViewState extends ConsumerState<PromotionsView> {
  late final CampaignsRepository _repo;
  bool _loading = true;
  bool _loadError = false;
  bool _busy = false;
  List<Campaign> _items = const [];
  LinkTargets _targets = const LinkTargets();

  /// Ora dell'ultima lettura riuscita dell'elenco: «sembra fermo» si valuta su questa, non
  /// sull'ora attuale, così dati vecchi non danno falsi allarmi.
  DateTime? _loadedAt;
  Timer? _autoRefresh;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(campaignsRepositoryProvider);
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // sezione nascosta nella shell (IndexedStack): niente ricarichi; tornando visibile si rilegge
    final visible = Visibility.of(context);
    if (visible == _visible) {
      _autoRefresh ??= Timer.periodic(autoRefreshInterval, (_) => _autoTick());
      return;
    }
    _visible = visible;
    _autoRefresh?.cancel();
    _autoRefresh = null;
    if (visible) {
      _autoRefresh = Timer.periodic(autoRefreshInterval, (_) => _autoTick());
      if (!_loading && !_loadError) unawaited(_reloadList(silent: true));
    }
  }

  @override
  void dispose() {
    _autoRefresh?.cancel();
    super.dispose();
  }

  bool get _hasActive =>
      _items.any((c) => c.status == CampaignStatus.sending || c.status == CampaignStatus.scheduled);

  void _autoTick() {
    if (!mounted || !_visible || _busy || _loading || _loadError || !_hasActive) return;
    unawaited(_reloadList(silent: true));
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = false;
    });
    try {
      final results = await Future.wait<Object>([_repo.list(), _repo.linkTargets()]);
      if (!mounted) return;
      setState(() {
        _items = results[0] as List<Campaign>;
        _targets = results[1] as LinkTargets;
        _loadedAt = ref.read(clockProvider)();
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

  /// Rilegge l'elenco; [silent] (ricarico automatico): un errore non mostra avvisi.
  Future<void> _reloadList({bool silent = false}) async {
    try {
      final items = await _repo.list();
      if (mounted) {
        setState(() {
          _items = items;
          _loadedAt = ref.read(clockProvider)();
        });
      }
    } catch (_) {
      if (mounted && !silent) _snack("Impossibile aggiornare l'elenco. Riprova.");
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Un'azione alla volta; poi si ricarica l'elenco (sempre, anche dopo un errore).
  Future<void> _run(Future<void> Function() action, {String? done}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (done != null && mounted) _snack(done);
    } catch (e) {
      if (mounted) _snack(describeCampaignError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
      await _reloadList();
    }
  }

  Future<void> _edit([Campaign? existing]) async {
    final draft = await CampaignDialog.show(context,
        initial: existing == null ? null : CampaignDraft.fromCampaign(existing),
        targets: _targets,
        promotions: _items);
    if (draft == null || !mounted) return;
    await _run(() => _repo.save(draft), done: 'Bozza salvata: premi «Invia notifica» per mandarla ai clienti');
  }

  Future<void> _delete(Campaign c) async {
    final ok = await confirmMenuAction(context, title: 'Eliminare la bozza «${c.title}»?', yes: 'Elimina');
    if (!ok || !mounted) return;
    await _run(() => _repo.delete(c.id));
  }

  Future<void> _cancel(Campaign c) async {
    final ok = await confirmMenuAction(context,
        title: 'Annullare l\'invio di «${c.title}»?',
        message: c.status == CampaignStatus.sending
            ? 'I messaggi già messi in coda verranno comunque consegnati.'
            : null,
        yes: 'Annulla invio');
    if (!ok || !mounted) return;
    await _run(() => _repo.cancel(c.id));
  }

  Future<void> _send(Campaign c) => _run(() => runSendFlow(
        context,
        repo: _repo,
        campaign: c,
        now: ref.read(clockProvider)(),
        notify: (m) {
          if (mounted) _snack(m);
        },
      ));

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_loadError) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Impossibile caricare le promozioni'),
            const SizedBox(height: 8),
            FilledButton(onPressed: _load, child: const Text('Riprova')),
          ],
        ),
      );
    }
    final text = Theme.of(context).textTheme;
    final now = _loadedAt ?? ref.watch(clockProvider)();
    final pending = [for (final c in _items) if (!c.status.isHistory) c];
    final history = [for (final c in _items) if (c.status.isHistory) c];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Promozioni', style: text.headlineMedium?.copyWith(fontWeight: FontWeight.bold)),
            ),
            IconButton(
              key: const ValueKey('campaigns-refresh'),
              tooltip: 'Aggiorna',
              onPressed: _busy ? null : () => _reloadList(),
              icon: const Icon(Icons.refresh),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              key: const ValueKey('add-campaign'),
              onPressed: _busy ? null : () => _edit(),
              icon: const Icon(Icons.add),
              label: const Text('Nuova promozione'),
            ),
          ],
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text('Prepara la bozza, poi premi «Invia notifica»: arriva sul telefono dei clienti. Prima di '
              'confermare vedrai quanti la riceveranno.'),
        ),
        Text('Da inviare', style: text.titleLarge),
        if (pending.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Nessuna bozza')),
        for (final c in pending) _tile(c, now),
        const SizedBox(height: 16),
        Text('Storico', style: text.titleLarge),
        if (history.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Nessun invio')),
        for (final c in history) _tile(c, now),
      ],
    );
  }

  /// «Apre: Big Egg» per un prodotto (o la novità) noto; altrimenti il tipo di destinazione.
  String _linkText(DeepLinkTarget link) {
    final id = link.id;
    if (id == null) return link.kind.label;
    return switch (link.kind) {
      DeepLinkKind.product => _targets.products.where((p) => p.id == id).map((p) => p.name).firstOrNull,
      DeepLinkKind.news => _targets.news.where((n) => n.id == id).map((n) => n.label).firstOrNull,
      _ => null,
    } ??
        link.kind.label;
  }

  Widget _tile(Campaign c, DateTime now) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final started = c.sendStartedAt;
    final stuck = c.status == CampaignStatus.sending && started != null && now.difference(started) > _stuckAfter;
    final link = DeepLinkTarget.parse(c.deepLink);
    final location = c.segment.locationId == null
        ? null
        : _targets.locations.where((l) => l.id == c.segment.locationId).map((l) => l.name).firstOrNull ??
            'sede sconosciuta';
    final details = <String>[
      'Pubblico: ${c.segment.label}${location == null ? '' : ' · clienti di $location'}',
      if (link.kind != DeepLinkKind.none) 'Apre: ${_linkText(link)}',
      if (c.imageUrl != null) 'Con immagine',
      if (c.scheduledAt != null && !c.status.isHistory) 'Invio programmato: ${formatNewsDate(c.scheduledAt!)}',
      if (c.sentAt != null) 'Inviata il ${formatNewsDate(c.sentAt!)}',
      if (c.status == CampaignStatus.sending || c.status == CampaignStatus.sent)
        'Destinatari: ${c.recipientsCount}',
    ];
    return Card(
      key: ValueKey('campaign-${c.id}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(c.title, style: text.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                Chip(label: Text(c.kind.label)),
                Chip(label: Text(c.status.label), backgroundColor: scheme.secondaryContainer),
              ],
            ),
            Text(c.body, maxLines: 3, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 4),
            for (final d in details) Text(d),
            if (c.skippedRecent > 0)
              Text('Saltati perché già raggiunti da una promozione nelle 24 ore: ${c.skippedRecent}'),
            if (c.limitOverridden)
              Text('Inviata comunque oltre il limite giornaliero', style: TextStyle(color: scheme.tertiary)),
            if (stuck)
              Text('L\'invio sembra fermo: avvisa chi gestisce il sistema (controllare l\'invio a lotti).',
                  style: TextStyle(color: scheme.error)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                if (c.status == CampaignStatus.draft) ...[
                  FilledButton.icon(
                    key: ValueKey('send-campaign-${c.id}'),
                    onPressed: _busy ? null : () => _send(c),
                    icon: const Icon(Icons.send),
                    label: const Text('Invia notifica'),
                  ),
                  OutlinedButton.icon(
                    key: ValueKey('edit-campaign-${c.id}'),
                    onPressed: _busy ? null : () => _edit(c),
                    icon: const Icon(Icons.edit),
                    label: const Text('Modifica'),
                  ),
                  TextButton.icon(
                    key: ValueKey('delete-campaign-${c.id}'),
                    onPressed: _busy ? null : () => _delete(c),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Elimina'),
                  ),
                ],
                if (c.status == CampaignStatus.scheduled || c.status == CampaignStatus.sending)
                  OutlinedButton.icon(
                    key: ValueKey('cancel-campaign-${c.id}'),
                    onPressed: _busy ? null : () => _cancel(c),
                    icon: const Icon(Icons.cancel_outlined),
                    label: const Text('Annulla invio'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
