import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/image_field.dart';
import '../news/news_dialogs.dart' show newsPickersProvider;
import '../news/news_models.dart' show formatNewsDate;
import '../orders/order_format.dart' show clockProvider;
import 'campaign_models.dart';
import 'campaigns_repository.dart';
import 'product_picker.dart';

/// Finestra "Nuova promozione" / "Modifica bozza". Restituisce la bozza o null se annullata.
/// Con [initial] senza id è una bozza nuova già compilata (es. la notifica di una novità, con
/// [title] e [submitLabel] propri); con l'id è la modifica di quella bozza.
/// L'immagine si carica subito nel bucket `promo-images` (l'URL pubblico va nella bozza).
class CampaignDialog extends ConsumerStatefulWidget {
  const CampaignDialog({
    super.key,
    this.initial,
    this.title,
    this.submitLabel = 'Salva bozza',
    required this.targets,
    required this.promotions,
  });

  final CampaignDraft? initial;
  final String? title;
  final String submitLabel;
  final LinkTargets targets;

  /// Promozioni esistenti, per il collegamento "Una promozione".
  final List<Campaign> promotions;

  static Future<CampaignDraft?> show(BuildContext context,
          {CampaignDraft? initial,
          String? title,
          String submitLabel = 'Salva bozza',
          required LinkTargets targets,
          required List<Campaign> promotions}) =>
      showDialog<CampaignDraft>(
        context: context,
        builder: (_) => CampaignDialog(
          initial: initial,
          title: title,
          submitLabel: submitLabel,
          targets: targets,
          promotions: promotions,
        ),
      );

  @override
  ConsumerState<CampaignDialog> createState() => _CampaignDialogState();
}

class _CampaignDialogState extends ConsumerState<CampaignDialog> {
  late final TextEditingController _title;
  late final TextEditingController _body;
  late CampaignKind _kind;
  late SegmentType? _segmentType;
  late SegmentPreset? _segmentPreset;
  late String? _segmentLocation;
  late CampaignSegment? _rawSegment;
  late DeepLinkKind _linkKind;
  String? _linkId;
  String? _imageUrl;
  bool _uploading = false;
  bool _schedule = false;
  DateTime? _date;
  TimeOfDay? _time;
  bool _done = false;

  /// Conteggio dei destinatari per la scelta attuale: null = in corso o non disponibile.
  Audience? _audience;
  bool _audienceFailed = false;
  int _audienceSeq = 0;

  @override
  void initState() {
    super.initState();
    final e = widget.initial;
    _title = TextEditingController(text: e?.title ?? '');
    _body = TextEditingController(text: e?.body ?? '');
    _kind = e?.kind ?? CampaignKind.promotion;
    final seg = e?.segment ?? CampaignSegment.all;
    _segmentType = seg.type;
    _segmentPreset = seg.preset;
    _segmentLocation = seg.locationId;
    _rawSegment = seg.type == null ? seg : null;
    final link = DeepLinkTarget.parse(e?.deepLink);
    _linkKind = link.kind;
    _linkId = link.id;
    _imageUrl = e?.imageUrl;
    final at = e?.scheduledAt?.toLocal();
    if (at != null) {
      _schedule = true;
      _date = DateTime(at.year, at.month, at.day);
      _time = TimeOfDay(hour: at.hour, minute: at.minute);
    }
    unawaited(_countAudience());
  }

  CampaignSegment get _segment =>
      _rawSegment ??
      CampaignSegment(type: _segmentType ?? SegmentType.all, preset: _segmentPreset, locationId: _segmentLocation);

  /// Rilegge il conteggio; le risposte di scelte precedenti si scartano. Un errore non impedisce
  /// di salvare: il numero si rivede comunque alla conferma dell'invio.
  Future<void> _countAudience() async {
    final seq = ++_audienceSeq;
    _audience = null;
    _audienceFailed = false;
    Audience? result;
    try {
      result = await ref.read(campaignsRepositoryProvider).previewAudience(_kind, _segment);
    } catch (_) {}
    if (!mounted || seq != _audienceSeq) return;
    setState(() {
      _audience = result;
      _audienceFailed = result == null;
    });
  }

  /// Cambia una scelta che incide sui destinatari e rilegge il conteggio.
  void _changeAudience(VoidCallback change) {
    setState(change);
    unawaited(_countAudience());
  }

  String get _audienceText {
    if (_audienceFailed) return 'Destinatari: conteggio non disponibile (lo rivedrai prima dell\'invio)';
    final a = _audience;
    if (a == null) return 'Destinatari: conteggio in corso…';
    final onlyConsented = _kind == CampaignKind.promotion || _segment.type == SegmentType.consented;
    return 'Destinatari: ${a.recipients} (${onlyConsented ? 'con consenso' : 'anche senza consenso alle promozioni'})';
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  DateTime? get _scheduledAt {
    final d = _date;
    final t = _time;
    if (!_schedule || d == null || t == null) return null;
    return DateTime(d.year, d.month, d.day, t.hour, t.minute);
  }

  String? get _scheduleError {
    if (!_schedule) return null;
    final at = _scheduledAt;
    if (at == null) return 'Scegli data e ora';
    if (!at.isAfter(ref.read(clockProvider)())) return 'L\'orario deve essere futuro';
    return null;
  }

  DeepLinkTarget get _link => DeepLinkTarget(_linkKind, _linkId);

  bool get _valid =>
      campaignTitleError(_title.text) == null &&
      campaignBodyError(_body.text) == null &&
      _scheduleError == null &&
      _link.isComplete &&
      !_uploading;

  Future<void> _pickDate() async {
    final now = ref.read(clockProvider)();
    final today = DateTime(now.year, now.month, now.day);
    final d = await ref.read(newsPickersProvider).pickDate(context,
        initial: _date ?? today, first: today, last: today.add(const Duration(days: 365)));
    if (d != null && mounted) setState(() => _date = d);
  }

  Future<void> _pickTime() async {
    final now = ref.read(clockProvider)();
    final t = await ref
        .read(newsPickersProvider)
        .pickTime(context, initial: _time ?? TimeOfDay(hour: (now.hour + 1) % 24, minute: 0));
    if (t != null && mounted) setState(() => _time = t);
  }

  void _save() {
    if (!_valid || _done) return;
    _done = true;
    Navigator.of(context).pop(CampaignDraft(
      id: widget.initial?.id,
      kind: _kind,
      title: _title.text,
      body: _body.text,
      imageUrl: _imageUrl,
      deepLink: _link.toUri(),
      segment: _segment,
      scheduledAt: _scheduledAt,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(widget.title ?? (widget.initial?.id == null ? 'Nuova promozione' : 'Modifica bozza')),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SegmentedButton<CampaignKind>(
                key: const ValueKey('campaign-kind'),
                segments: [
                  for (final k in CampaignKind.values) ButtonSegment(value: k, label: Text(k.label)),
                ],
                selected: {_kind},
                onSelectionChanged: (s) => _changeAudience(() => _kind = s.single),
              ),
              if (_kind == CampaignKind.info)
                Card(
                  key: const ValueKey('info-warning'),
                  color: scheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      'Attenzione: l\'avviso informativo arriva a TUTTI i clienti con le notifiche attive, '
                      'anche a chi non ha dato il consenso alle promozioni. Usalo solo per comunicazioni di '
                      'servizio (chiusure, cambi di orario, problemi con le consegne), mai per offerte o sconti: '
                      'quelle vanno inviate come Promozione.',
                      style: TextStyle(color: scheme.onErrorContainer),
                    ),
                  ),
                )
              else
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('Le promozioni arrivano solo ai clienti che hanno dato il consenso. '
                      'Consigliato: al massimo una promozione al giorno per cliente.'),
                ),
              TextField(
                key: const ValueKey('campaign-title'),
                controller: _title,
                maxLength: maxTitleLength,
                decoration: InputDecoration(labelText: 'Titolo', errorText: _fieldError(_title, campaignTitleError)),
                onChanged: (_) => setState(() {}),
              ),
              TextField(
                key: const ValueKey('campaign-body'),
                controller: _body,
                maxLength: maxBodyLength,
                minLines: 2,
                maxLines: 5,
                decoration: InputDecoration(labelText: 'Testo', errorText: _fieldError(_body, campaignBodyError)),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              ImageField(
                url: _imageUrl,
                upload: ref.read(campaignsRepositoryProvider).uploadImage,
                onChanged: (url) => setState(() => _imageUrl = url),
                onBusyChanged: (busy) => setState(() => _uploading = busy),
              ),
              const SizedBox(height: 16),
              _linkSection(),
              const SizedBox(height: 16),
              _segmentSection(),
              const SizedBox(height: 16),
              _scheduleSection(),
              const SizedBox(height: 16),
              _preview(),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annulla')),
        FilledButton(
          key: const ValueKey('save-campaign'),
          onPressed: _valid ? _save : null,
          child: Text(widget.submitLabel),
        ),
      ],
    );
  }

  /// Errore mostrato solo quando il campo non è vuoto (il pulsante resta comunque disabilitato).
  String? _fieldError(TextEditingController c, String? Function(String) check) =>
      c.text.isEmpty ? null : check(c.text);

  List<DropdownMenuItem<String?>> _targetItems() {
    List<DropdownMenuItem<String?>> withUnknown(List<(String, String)> options) {
      final ids = {for (final o in options) o.$1};
      return [
        for (final o in options) DropdownMenuItem<String?>(value: o.$1, child: Text(o.$2)),
        if (_linkId != null && !ids.contains(_linkId))
          DropdownMenuItem<String?>(value: _linkId, child: const Text('Elemento non più disponibile')),
      ];
    }

    return switch (_linkKind) {
      DeepLinkKind.none => const [],
      DeepLinkKind.menu => [
          const DropdownMenuItem<String?>(value: null, child: Text('Tutte le sedi')),
          ...withUnknown([for (final l in widget.targets.locations) (l.id, l.name)]),
        ],
      DeepLinkKind.news => withUnknown([for (final n in widget.targets.news) (n.id, n.label)]),
      DeepLinkKind.product => const [],
      DeepLinkKind.promo => withUnknown([
          for (final c in widget.promotions)
            if (c.kind == CampaignKind.promotion && c.id != widget.initial?.id) (c.id, c.title),
        ]),
    };
  }

  /// Avviso sul prodotto scelto: dove il cliente non può ordinare dall'app vede solo la scheda.
  String? get _productWarning {
    if (_linkKind != DeepLinkKind.product || _linkId == null) return null;
    final p = widget.targets.products.where((p) => p.id == _linkId).firstOrNull;
    if (p == null) return 'Questo prodotto non è più in elenco: il cliente vedrà «non più disponibile».';
    if (p.locations.isEmpty) {
      return 'Questo prodotto non è nel menu di nessuna sede: il cliente vedrà «non più disponibile».';
    }
    if (!p.orderableInApp) {
      final names = p.locations.map((l) => l.name).join(' e ');
      return 'A $names non si può ordinare dall\'app: il cliente vedrà solo la scheda.';
    }
    final closed = p.locations.where((l) => l.ordersSupported && !l.ordersEnabled).toList();
    if (closed.length == p.locations.length) {
      return 'Gli ordini a ${closed.map((l) => l.name).join(' e ')} sono ora chiusi: il cliente potrà ordinare '
          'quando riapriranno.';
    }
    return null;
  }

  Widget _linkSection() {
    final warning = _productWarning;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _linkChoice(),
      if (warning != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(warning,
              key: const ValueKey('product-warning'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ),
    ]);
  }

  Widget _linkChoice() {
    return Wrap(
      spacing: 16,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text('Al tocco apre:'),
        DropdownButton<DeepLinkKind>(
          key: const ValueKey('link-kind'),
          value: _linkKind,
          items: [
            for (final k in DeepLinkKind.values) DropdownMenuItem(value: k, child: Text(k.label)),
          ],
          onChanged: (k) => setState(() {
            _linkKind = k ?? DeepLinkKind.none;
            _linkId = null;
          }),
        ),
        if (_linkKind == DeepLinkKind.product)
          ProductPicker(
            products: widget.targets.products,
            selectedId: _linkId,
            onChanged: (id) => setState(() => _linkId = id),
          )
        else if (_linkKind != DeepLinkKind.none)
          DropdownButton<String?>(
            key: const ValueKey('link-target'),
            value: _linkId,
            hint: const Text('Scegli…'),
            items: _targetItems(),
            onChanged: (v) => setState(() => _linkId = v),
          ),
      ],
    );
  }

  Widget _segmentSection() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _segmentChoice(),
          const SizedBox(height: 4),
          Text(_audienceText,
              key: const ValueKey('campaign-audience'), style: Theme.of(context).textTheme.titleSmall),
        ],
      );

  Widget _segmentChoice() {
    if (_rawSegment != null) {
      return const Text('Destinatari: segmento personalizzato (non modificabile da qui)');
    }
    // chi non ha mai ordinato non può avere una sede
    final withLocation = _segmentPreset != SegmentPreset.maiOrdinato;
    return Wrap(
      spacing: 16,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text('A chi:'),
        DropdownButton<(SegmentType, SegmentPreset?)>(
          key: const ValueKey('campaign-segment'),
          value: (_segmentType ?? SegmentType.all, _segmentPreset),
          items: [
            for (final t in SegmentType.values)
              if (t != SegmentType.preset) DropdownMenuItem(value: (t, null), child: Text(t.label)),
            for (final p in SegmentPreset.values)
              DropdownMenuItem(value: (SegmentType.preset, p), child: Text(p.label)),
          ],
          onChanged: (s) => _changeAudience(() {
            if (s == null) return;
            _segmentType = s.$1;
            _segmentPreset = s.$2;
            if (_segmentPreset == SegmentPreset.maiOrdinato) _segmentLocation = null;
          }),
        ),
        if (withLocation)
          DropdownButton<String?>(
            key: const ValueKey('campaign-location'),
            value: _segmentLocation,
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('Tutte le sedi')),
              for (final l in widget.targets.locations) DropdownMenuItem<String?>(value: l.id, child: Text(l.name)),
              if (_segmentLocation != null && !widget.targets.locations.any((l) => l.id == _segmentLocation))
                DropdownMenuItem<String?>(value: _segmentLocation, child: const Text('Sede sconosciuta')),
            ],
            onChanged: (v) => _changeAudience(() => _segmentLocation = v),
          ),
        if (withLocation && _segmentLocation != null) const Text('(clienti che hanno ordinato in questa sede)'),
      ],
    );
  }

  Widget _scheduleSection() {
    final at = _scheduledAt;
    final error = _scheduleError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              key: const ValueKey('send-now'),
              label: const Text('Invia subito (alla conferma)'),
              selected: !_schedule,
              onSelected: (_) => setState(() => _schedule = false),
            ),
            ChoiceChip(
              key: const ValueKey('send-schedule'),
              label: const Text('Programma'),
              selected: _schedule,
              onSelected: (_) => setState(() => _schedule = true),
            ),
          ],
        ),
        if (_schedule)
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton(key: const ValueKey('pick-date'), onPressed: _pickDate, child: const Text('Data')),
              OutlinedButton(key: const ValueKey('pick-time'), onPressed: _pickTime, child: const Text('Ora')),
              if (at != null) Text('Invio: ${formatNewsDate(at)}'),
              if (error != null) Text(error, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ),
      ],
    );
  }

  Widget _preview() {
    final text = Theme.of(context).textTheme;
    return Card(
      key: const ValueKey('notification-preview'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Anteprima della notifica', style: text.labelSmall),
            const SizedBox(height: 4),
            Text(_title.text.trim().isEmpty ? 'Titolo' : _title.text.trim(), style: text.titleSmall),
            Text(_body.text.trim().isEmpty ? 'Testo' : _body.text.trim(), maxLines: 4, overflow: TextOverflow.ellipsis),
          ],
        ),
      ),
    );
  }
}
