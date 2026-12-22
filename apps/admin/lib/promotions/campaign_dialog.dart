import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/external_actions.dart';
import '../news/news_dialogs.dart' show newsPickersProvider;
import '../news/news_models.dart' show formatNewsDate;
import '../orders/order_format.dart' show clockProvider;
import 'campaign_models.dart';
import 'campaigns_repository.dart';

/// Finestra "Nuova promozione" / "Modifica bozza". Restituisce la bozza o null se annullata.
/// L'immagine si carica subito nel bucket `promo-images` (l'URL pubblico va nella bozza).
class CampaignDialog extends ConsumerStatefulWidget {
  const CampaignDialog({super.key, this.existing, required this.targets, required this.promotions});

  final Campaign? existing;
  final LinkTargets targets;

  /// Promozioni esistenti, per il collegamento "Una promozione".
  final List<Campaign> promotions;

  static Future<CampaignDraft?> show(BuildContext context,
          {Campaign? existing, required LinkTargets targets, required List<Campaign> promotions}) =>
      showDialog<CampaignDraft>(
        context: context,
        builder: (_) => CampaignDialog(existing: existing, targets: targets, promotions: promotions),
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
  String? _imageError;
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
    final e = widget.existing;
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

  Future<void> _pickImage() async {
    final picked = await ref.read(imagePickerSourceProvider).pick();
    if (picked == null || !mounted) return;
    // formato e dimensione nota PRIMA di leggere il file (un file enorme non entra in memoria)
    final early = promoImageError(picked.name, picked.length ?? 1);
    if (early != null) {
      setState(() => _imageError = early);
      return;
    }
    setState(() {
      _uploading = true;
      _imageError = null;
    });
    try {
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      final error = promoImageError(picked.name, bytes.length);
      if (error != null) {
        setState(() => _imageError = error);
        return;
      }
      final url = await ref.read(campaignsRepositoryProvider).uploadImage(bytes, imageExtension(picked.name)!);
      if (mounted) setState(() => _imageUrl = url);
    } catch (e) {
      if (mounted) setState(() => _imageError = describeCampaignError(e));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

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
      id: widget.existing?.id,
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
      title: Text(widget.existing == null ? 'Nuova promozione' : 'Modifica bozza'),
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
              _imageSection(),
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
          child: const Text('Salva bozza'),
        ),
      ],
    );
  }

  /// Errore mostrato solo quando il campo non è vuoto (il pulsante resta comunque disabilitato).
  String? _fieldError(TextEditingController c, String? Function(String) check) =>
      c.text.isEmpty ? null : check(c.text);

  Widget _imageSection() {
    final url = _imageUrl;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Immagine (facoltativa, JPG/PNG/WEBP fino a 2 MB)', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 4),
        Row(
          children: [
            if (url != null) ...[
              SizedBox(
                key: const ValueKey('image-preview'),
                height: 80,
                width: 120,
                child: Image.network(url,
                    fit: BoxFit.cover, errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined)),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                key: const ValueKey('remove-image'),
                onPressed: _uploading ? null : () => setState(() => _imageUrl = null),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Rimuovi immagine'),
              ),
            ] else
              OutlinedButton.icon(
                key: const ValueKey('upload-image'),
                onPressed: _uploading ? null : _pickImage,
                icon: _uploading
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.image_outlined),
                label: Text(_uploading ? 'Caricamento…' : 'Carica immagine'),
              ),
          ],
        ),
        if (_imageError != null)
          Text(_imageError!,
              key: const ValueKey('image-error'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ],
    );
  }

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
      DeepLinkKind.product => withUnknown([for (final p in widget.targets.products) (p.id, p.label)]),
      DeepLinkKind.promo => withUnknown([
          for (final c in widget.promotions)
            if (c.kind == CampaignKind.promotion && c.id != widget.existing?.id) (c.id, c.title),
        ]),
    };
  }

  Widget _linkSection() {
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
        if (_linkKind != DeepLinkKind.none)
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
