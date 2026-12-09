import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../orders/order_format.dart' show clockProvider;
import '../orders/order_models.dart' show LocationInfo;
import 'news_models.dart';

/// Selettori di data e ora (sostituibili nei test).
class NewsPickers {
  const NewsPickers();

  Future<DateTime?> pickDate(BuildContext context,
          {required DateTime initial, required DateTime first, required DateTime last}) =>
      showDatePicker(context: context, initialDate: initial, firstDate: first, lastDate: last);

  Future<TimeOfDay?> pickTime(BuildContext context, {required TimeOfDay initial}) =>
      showTimePicker(context: context, initialTime: initial);
}

final newsPickersProvider = Provider<NewsPickers>((ref) => const NewsPickers());

enum _Publish { now, schedule, keep }

/// Finestra "Nuova novità" / "Modifica novità". Restituisce la novità o null se annullata.
///
/// Pubblicazione: "Pubblica subito" (ora = orologio iniettabile) o "Programma" (data e ora,
/// non nel passato). Modificando una novità GIÀ pubblicata la data resta quella e il
/// controllo sul passato non si applica; una ancora programmata si valida contro l'orologio.
class NewsDialog extends ConsumerStatefulWidget {
  const NewsDialog({super.key, this.existing, required this.locations});

  final NewsItem? existing;
  final List<LocationInfo> locations;

  static Future<NewsItem?> show(BuildContext context,
          {NewsItem? existing, required List<LocationInfo> locations}) =>
      showDialog<NewsItem>(
          context: context, builder: (_) => NewsDialog(existing: existing, locations: locations));

  @override
  ConsumerState<NewsDialog> createState() => _NewsDialogState();
}

class _NewsDialogState extends ConsumerState<NewsDialog> {
  late final TextEditingController _title;
  late final TextEditingController _body;
  late final TextEditingController _image;
  late String? _locationId;
  late _Publish _publish;
  DateTime? _date;
  TimeOfDay? _time;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _title = TextEditingController(text: e?.title ?? '');
    _body = TextEditingController(text: e?.body ?? '');
    _image = TextEditingController(text: e?.imageUrl ?? '');
    _locationId = e?.locationId;
    if (e == null) {
      _publish = _Publish.now;
    } else if (e.isScheduled(ref.read(clockProvider)())) {
      _publish = _Publish.schedule;
      final local = e.publishedAt!.toLocal();
      _date = DateTime(local.year, local.month, local.day);
      _time = TimeOfDay(hour: local.hour, minute: local.minute);
    } else {
      _publish = _Publish.keep;
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _image.dispose();
    super.dispose();
  }

  DateTime? get _scheduled {
    final d = _date;
    final t = _time;
    if (d == null || t == null) return null;
    return DateTime(d.year, d.month, d.day, t.hour, t.minute);
  }

  String? _scheduleError(DateTime now) {
    if (_publish != _Publish.schedule) return null;
    final s = _scheduled;
    if (s == null) return 'Scegli data e ora';
    if (s.isBefore(now)) return 'La data non può essere nel passato';
    return null;
  }

  bool _isValid(DateTime now) =>
      newsTitleError(_title.text) == null &&
      newsBodyError(_body.text) == null &&
      newsImageError(_image.text) == null &&
      _scheduleError(now) == null;

  Future<void> _pickDate() async {
    final now = ref.read(clockProvider)();
    final today = DateTime(now.year, now.month, now.day);
    final current = _date ?? today;
    final first = current.isBefore(today) ? current : today;
    final picked = await ref.read(newsPickersProvider).pickDate(
          context,
          initial: current,
          first: first,
          last: DateTime(now.year + 5, now.month, now.day),
        );
    if (picked != null && mounted) {
      setState(() => _date = DateTime(picked.year, picked.month, picked.day));
    }
  }

  Future<void> _pickTime() async {
    final picked = await ref
        .read(newsPickersProvider)
        .pickTime(context, initial: _time ?? const TimeOfDay(hour: 12, minute: 0));
    if (picked != null && mounted) setState(() => _time = picked);
  }

  void _submit() {
    if (_done) return;
    final now = ref.read(clockProvider)();
    if (!_isValid(now)) {
      setState(() {}); // l'orologio può essere avanzato: mostra l'errore aggiornato
      return;
    }
    _done = true;
    final image = _image.text.trim();
    final publishedAt = switch (_publish) {
      // Nuova novità: nessuna data inviata, la mette il database (now()). In modifica (es. una
      // programmata da anticipare) serve l'istante esplicito.
      _Publish.now => widget.existing == null ? null : now,
      _Publish.schedule => _scheduled!,
      _Publish.keep => widget.existing!.publishedAt,
    };
    Navigator.of(context).pop(NewsItem(
      id: widget.existing?.id,
      title: _title.text.trim(),
      body: _body.text.trim(),
      imageUrl: image.isEmpty ? null : image,
      locationId: _locationId,
      publishedAt: publishedAt,
    ));
  }

  List<DropdownMenuItem<String?>> get _locationItems {
    final known = {for (final l in widget.locations) l.id};
    final current = _locationId;
    return [
      const DropdownMenuItem<String?>(value: null, child: Text('Tutte le sedi')),
      for (final l in widget.locations) DropdownMenuItem<String?>(value: l.id, child: Text(l.name)),
      // La sede della novità non è nell'elenco (cancellata/non visibile): voce dedicata,
      // altrimenti il menu andrebbe in errore (nessuna voce con quel valore).
      if (current != null && !known.contains(current))
        DropdownMenuItem<String?>(value: current, child: const Text('Sede sconosciuta')),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(clockProvider)();
    final scheduleError = _scheduleError(now);
    final scheduled = _scheduled;
    return AlertDialog(
      title: Text(widget.existing == null ? 'Nuova novità' : 'Modifica novità'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const ValueKey('news-title'),
                controller: _title,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: 'Titolo',
                  errorText: _title.text.isEmpty ? null : newsTitleError(_title.text),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('news-body'),
                controller: _body,
                minLines: 3,
                maxLines: 6,
                decoration: InputDecoration(
                  labelText: 'Testo',
                  errorText: _body.text.isEmpty ? null : newsBodyError(_body.text),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('news-image'),
                controller: _image,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: 'Indirizzo immagine (facoltativo)',
                  errorText: newsImageError(_image.text),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              InputDecorator(
                decoration: const InputDecoration(labelText: 'Sede'),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String?>(
                    key: const ValueKey('news-location'),
                    isExpanded: true,
                    value: _locationId,
                    items: _locationItems,
                    onChanged: (v) => setState(() => _locationId = v),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text('Pubblicazione', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              if (_publish == _Publish.keep)
                Text('Già pubblicata il ${formatNewsDate(widget.existing!.publishedAt!)}',
                    key: const ValueKey('news-published-at'))
              else ...[
                SegmentedButton<_Publish>(
                  key: const ValueKey('news-publish-mode'),
                  segments: const [
                    ButtonSegment(value: _Publish.now, label: Text('Pubblica subito')),
                    ButtonSegment(value: _Publish.schedule, label: Text('Programma')),
                  ],
                  selected: {_publish},
                  onSelectionChanged: (s) => setState(() => _publish = s.first),
                ),
                if (_publish == _Publish.schedule) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        key: const ValueKey('news-pick-date'),
                        onPressed: _pickDate,
                        icon: const Icon(Icons.calendar_today),
                        label: Text(scheduled == null
                            ? 'Scegli la data'
                            : formatNewsDate(scheduled).substring(0, 10)),
                      ),
                      OutlinedButton.icon(
                        key: const ValueKey('news-pick-time'),
                        onPressed: _pickTime,
                        icon: const Icon(Icons.schedule),
                        label: Text(_time == null
                            ? "Scegli l'ora"
                            : '${_time!.hour.toString().padLeft(2, '0')}:${_time!.minute.toString().padLeft(2, '0')}'),
                      ),
                    ],
                  ),
                  if (scheduleError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(scheduleError,
                          key: const ValueKey('news-schedule-error'),
                          style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    ),
                ],
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annulla')),
        FilledButton(
          key: const ValueKey('save-news'),
          onPressed: _isValid(now) ? _submit : null,
          child: const Text('Salva'),
        ),
      ],
    );
  }
}
