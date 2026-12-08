import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'order_format.dart';
import 'order_models.dart';

/// Un orario scelto prima di "adesso" vale per domani solo se cade entro
/// queste ore da adesso (es. alle 23:50 si può promettere 00:20).
const maxRolloverHours = 6;

const futureTimeMessage = 'L\'orario deve essere futuro';

/// Interpreta l'orario scelto (ora locale) rispetto ad [now]: oggi se è più
/// tardi di adesso; altrimenti domani se dista al massimo [maxRolloverHours]
/// ore (durata reale, corretta anche nei giorni del cambio d'ora); altrimenti
/// null (non valido). Unica regola condivisa da tutti i dialoghi d'orario.
DateTime? resolvePromisedTime(DateTime now, TimeOfDay picked) => resolvePromisedTimeIn(
      now,
      picked,
      dateOf: (t) {
        final l = t.toLocal();
        return (year: l.year, month: l.month, day: l.day);
      },
      at: (y, mo, d, h, mi) => DateTime(y, mo, d, h, mi),
    );

/// Come [resolvePromisedTime] con il calendario locale iniettato ([dateOf]: data
/// del calendario di un istante; [at]: istante di una data e ora del calendario).
@visibleForTesting
DateTime? resolvePromisedTimeIn(
  DateTime now,
  TimeOfDay picked, {
  required ({int year, int month, int day}) Function(DateTime instant) dateOf,
  required DateTime Function(int year, int month, int day, int hour, int minute) at,
}) {
  final d = dateOf(now);
  final today = at(d.year, d.month, d.day, picked.hour, picked.minute);
  if (today.isAfter(now)) return today;
  final tomorrow = at(d.year, d.month, d.day + 1, picked.hour, picked.minute);
  final ahead = tomorrow.difference(now);
  if (ahead > Duration.zero && ahead <= const Duration(hours: maxRolloverHours)) {
    return tomorrow;
  }
  return null;
}

typedef TimePicker = Future<TimeOfDay?> Function(BuildContext context, TimeOfDay initial);

/// Selettore dell'ora (24 h), iniettabile nei test.
final timePickerProvider = Provider<TimePicker>(
  (ref) => (context, initial) => showTimePicker(
        context: context,
        initialTime: initial,
        helpText: 'Orario',
        cancelText: 'Annulla',
        confirmText: 'OK',
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
          child: child!,
        ),
      ),
);

TimeOfDay _timeOf(DateTime t) {
  final l = t.toLocal();
  return TimeOfDay(hour: l.hour, minute: l.minute);
}

/// `Pronto alle 14:30` oppure `Pronto domani alle 00:20 (22/10 00:20)`.
String readyLabel(DateTime chosen, DateTime now) => isSameLocalDay(chosen, now)
    ? 'Pronto alle ${formatHm(chosen)}'
    : 'Pronto domani alle ${formatHm(chosen)} (${formatDayHm(chosen)})';

const _quickMinutes = [10, 15, 20, 30, 45, 60];
const _defaultLeadMinutes = 20;

final _bigButton = FilledButton.styleFrom(minimumSize: const Size(120, 56));

/// Logica condivisa: scelta dell'orario, validazione e messaggi.
mixin _PromisedTimeChoice<W extends ConsumerStatefulWidget> on ConsumerState<W> {
  DateTime? chosen;
  String? error;

  DateTime now() => ref.read(clockProvider)();

  /// Valore iniziale del selettore: l'orario scelto, [fallback] o adesso + 20 min
  /// (dopo le 23:40 cade domani ed è comunque valido grazie al passaggio di giorno).
  TimeOfDay initialTime([DateTime? fallback]) =>
      _timeOf(chosen ?? fallback ?? now().add(const Duration(minutes: _defaultLeadMinutes)));

  void applyPicked(TimeOfDay picked) {
    final resolved = resolvePromisedTime(now(), picked);
    setState(() {
      chosen = resolved;
      error = resolved == null ? futureTimeMessage : null;
    });
  }

  Future<void> pickTime([DateTime? fallback]) async {
    final picked = await ref.read(timePickerProvider)(context, initialTime(fallback));
    if (picked == null || !mounted) return;
    applyPicked(picked);
  }

  /// Controllo finale: l'orario scelto deve essere ancora nel futuro.
  bool stillFuture() {
    final c = chosen;
    if (c != null && c.isAfter(now())) return true;
    setState(() {
      chosen = null;
      error = futureTimeMessage;
    });
    return false;
  }

  Widget chooser(BuildContext context, {required String pickLabel, DateTime? fallback}) {
    final theme = Theme.of(context);
    final c = chosen;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final m in _quickMinutes)
              OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size(72, 48)),
                onPressed: () => applyPicked(_timeOf(now().add(Duration(minutes: m)))),
                child: Text('+$m min'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () => pickTime(fallback),
          icon: const Icon(Icons.schedule),
          label: Text(pickLabel),
        ),
        if (c != null) ...[
          const SizedBox(height: 12),
          Text(readyLabel(c, now()),
              style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
        ],
        if (error != null) ...[
          const SizedBox(height: 12),
          Text(error!,
              style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.error)),
        ],
      ],
    );
  }
}

/// Esito di [AcceptOrderDialog]: [promisedTime] null = conferma l'orario richiesto.
class AcceptDecision {
  const AcceptDecision(this.promisedTime);
  final DateTime? promisedTime;
}

/// Accettazione: per `asap` serve un orario valido; per `scheduled` l'orario
/// richiesto va bene finché è nel futuro (altrimenti il server risponde
/// `invalid_time`, quindi va scelto un nuovo orario).
class AcceptOrderDialog extends ConsumerStatefulWidget {
  const AcceptOrderDialog({super.key, required this.order});

  final Order order;

  static Future<AcceptDecision?> show(BuildContext context, Order order) =>
      showDialog<AcceptDecision>(
        context: context,
        builder: (_) => AcceptOrderDialog(order: order),
      );

  @override
  ConsumerState<AcceptOrderDialog> createState() => _AcceptOrderDialogState();
}

class _AcceptOrderDialogState extends ConsumerState<AcceptOrderDialog>
    with _PromisedTimeChoice<AcceptOrderDialog> {
  bool _requestedExpired = false;

  DateTime? get _requested =>
      widget.order.timeMode == TimeMode.scheduled ? widget.order.requestedTime : null;

  bool _requestedUsable(DateTime at) {
    final r = _requested;
    return r != null && !_requestedExpired && r.isAfter(at);
  }

  void _confirm() {
    final c = chosen;
    if (c != null) {
      if (!stillFuture()) return;
      final r = _requested;
      Navigator.of(context)
          .pop(AcceptDecision(r != null && c.isAtSameMomentAs(r) ? null : c));
      return;
    }
    if (_requestedUsable(now())) {
      Navigator.of(context).pop(const AcceptDecision(null));
      return;
    }
    setState(() => _requestedExpired = true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final at = now();
    final requested = _requested;
    final usable = _requestedUsable(at);
    final canAccept = chosen != null || (usable && error == null);
    return AlertDialog(
      title: const Text('Accetta ordine'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (requested == null)
              Text('Ordine "prima possibile": indica quando sarà pronto',
                  style: theme.textTheme.titleMedium)
            else ...[
              Text('Richiesto per le ${formatWhen(requested, at)}',
                  style: theme.textTheme.titleLarge),
              if (!usable)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('L\'orario richiesto è già passato: scegli un nuovo orario',
                      style: theme.textTheme.titleMedium
                          ?.copyWith(color: theme.colorScheme.error)),
                ),
            ],
            const SizedBox(height: 16),
            chooser(context,
                pickLabel: usable ? 'Cambia orario' : 'Scegli orario',
                fallback: usable ? requested : null),
          ],
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(96, 56)),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Indietro'),
        ),
        FilledButton(
          style: _bigButton,
          onPressed: canAccept ? _confirm : null,
          child: const Text('Accetta'),
        ),
      ],
    );
  }
}

/// "Modifica orario" per ordini accettati/in preparazione/pronti.
/// Restituisce il nuovo orario, o null se annullato o invariato.
class PromisedTimeDialog extends ConsumerStatefulWidget {
  const PromisedTimeDialog({super.key, required this.order});

  final Order order;

  static Future<DateTime?> show(BuildContext context, Order order) => showDialog<DateTime>(
        context: context,
        builder: (_) => PromisedTimeDialog(order: order),
      );

  @override
  ConsumerState<PromisedTimeDialog> createState() => _PromisedTimeDialogState();
}

class _PromisedTimeDialogState extends ConsumerState<PromisedTimeDialog>
    with _PromisedTimeChoice<PromisedTimeDialog> {
  bool get _unchanged {
    final c = chosen;
    final current = widget.order.promisedTime;
    return c == null || (current != null && c.isAtSameMomentAs(current));
  }

  void _confirm() {
    if (!stillFuture()) return;
    Navigator.of(context).pop(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = widget.order.promisedTime;
    return AlertDialog(
      title: const Text('Modifica orario'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (current != null)
              Text('Orario attuale: ${formatWhen(current, now())}',
                  style: theme.textTheme.titleLarge),
            const SizedBox(height: 16),
            chooser(context, pickLabel: 'Scegli orario'),
          ],
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(96, 56)),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Indietro'),
        ),
        FilledButton(
          style: _bigButton,
          onPressed: _unchanged ? null : _confirm,
          child: const Text('Salva'),
        ),
      ],
    );
  }
}
