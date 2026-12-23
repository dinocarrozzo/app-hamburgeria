import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'order_format.dart';
import 'promised_time.dart';
import 'order_models.dart';

export 'promised_time.dart';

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

const _quickMinutes = [10, 15, 20, 30, 45, 60];
const _defaultLeadMinutes = 20;

final _bigButton = FilledButton.styleFrom(minimumSize: const Size(120, 56));

/// Logica condivisa: scelta del giorno (ordini programmati) e dell'orario,
/// validazione e messaggi.
mixin _PromisedTimeChoice<W extends ConsumerStatefulWidget> on ConsumerState<W> {
  DateTime? chosen;
  String? error;

  /// Giorno scelto (data locale) quando [usesDay]; altrimenti null e vale la
  /// regola del passaggio di giorno degli ordini `asap`.
  DateTime? day;

  /// Orario di riferimento dell'ordine (richiesto o promesso).
  DateTime? get reference;

  /// Ordini programmati: giorno esplicito, nessun passaggio di giorno.
  bool get usesDay;

  DateTime now() => ref.read(clockProvider)();

  DateTime? get _futureReference {
    final r = reference;
    return r != null && r.isAfter(now()) ? r : null;
  }

  DateTime _defaultTime() =>
      _futureReference ?? now().add(const Duration(minutes: _defaultLeadMinutes));

  @override
  void initState() {
    super.initState();
    // Giorno predefinito: quello (locale) del riferimento, se ancora futuro.
    if (usesDay) day = localDateOf(_defaultTime());
  }

  /// Valore iniziale del selettore: l'orario scelto, il riferimento se futuro,
  /// altrimenti adesso + 20 min (dopo le 23:40 resta valido grazie al passaggio
  /// di giorno per gli `asap` e al giorno predefinito per i programmati).
  TimeOfDay initialTime() => timeOfLocal(chosen ?? _defaultTime());

  void applyPicked(TimeOfDay picked) {
    final resolved = resolvePromisedTime(now(), picked, day: usesDay ? day : null);
    setState(() {
      chosen = resolved;
      error = resolved == null ? futureTimeMessage : null;
    });
  }

  /// Cambio di giorno: si tiene l'ora scelta (o quella di riferimento).
  void selectDay(DateTime d) {
    setState(() => day = d);
    final base = chosen ?? reference;
    if (base != null) applyPicked(timeOfLocal(base));
  }

  /// Scorciatoie: minuti aggiunti al più tardi fra adesso e il riferimento,
  /// con la data risultante.
  void quick(int minutes) {
    final t = _defaultTimeBase().add(Duration(minutes: minutes));
    if (usesDay) setState(() => day = localDateOf(t));
    applyPicked(timeOfLocal(t));
  }

  DateTime _defaultTimeBase() => _futureReference ?? now();

  Future<void> pickTime() async {
    final picked = await ref.read(timePickerProvider)(context, initialTime());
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

  Widget chooser(BuildContext context, {required String pickLabel}) {
    final theme = Theme.of(context);
    final c = chosen;
    final at = now();
    final selectedDay = day;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (usesDay && selectedDay != null) ...[
          Text('Giorno', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i <= maxScheduleDays; i++)
                Builder(builder: (context) {
                  final l = at.toLocal();
                  final d = DateTime(l.year, l.month, l.day + i, 12);
                  return ChoiceChip(
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    label: Text(dayChipLabel(d, at)),
                    selected: isSameLocalDay(d, selectedDay),
                    onSelected: (_) => selectDay(d),
                  );
                }),
            ],
          ),
          const SizedBox(height: 16),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final m in _quickMinutes)
              OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size(72, 48)),
                onPressed: () => quick(m),
                child: Text('+$m min'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: pickTime,
          icon: const Icon(Icons.schedule),
          label: Text(pickLabel),
        ),
        if (c != null) ...[
          const SizedBox(height: 12),
          Text(readyLabel(c, at),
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

  /// «Appena aprite» (ordine fuori orario) accettato prima dell'apertura: gli orari si contano
  /// dall'apertura, con il giorno esplicito.
  DateTime? get _opening => widget.order.waitingForOpening(now()) ? widget.order.opensAt : null;

  @override
  DateTime? get reference => _requested ?? _opening;

  @override
  bool get usesDay => widget.order.timeMode == TimeMode.scheduled || _opening != null;

  bool _requestedUsable(DateTime at) {
    final r = _requested;
    return r != null && !_requestedExpired && r.isAfter(at);
  }

  void _confirm() {
    final c = chosen;
    if (c != null) {
      if (!stillFuture()) return;
      Navigator.of(context).pop(AcceptDecision(c));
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
              Text(
                  _opening == null
                      ? 'Ordine "prima possibile": indica quando sarà pronto'
                      : 'Ordine "appena aprite" (apertura ${formatWhen(_opening!, at)}): indica quando sarà pronto',
                  style: theme.textTheme.titleMedium)
            else ...[
              Text(
                  isSameLocalDay(requested, at)
                      ? 'Richiesto per le ${formatHm(requested)}'
                      : 'Richiesto per il ${twoDigits(requested.toLocal().day)}/'
                          '${twoDigits(requested.toLocal().month)} alle ${formatHm(requested)}',
                  style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
              if (usable && chosen == null && error == null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(readyLabel(requested, at),
                      style: theme.textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.bold)),
                ),
              if (!usable)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('L\'orario richiesto è già passato: scegli un nuovo orario',
                      style: theme.textTheme.titleMedium
                          ?.copyWith(color: theme.colorScheme.error)),
                ),
            ],
            const SizedBox(height: 16),
            chooser(context, pickLabel: usable ? 'Cambia orario' : 'Scegli orario'),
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
  @override
  DateTime? get reference => widget.order.promisedTime ?? widget.order.requestedTime;

  /// Programmati: sempre il giorno esplicito. `asap`: regola del passaggio di
  /// giorno, salvo un orario attuale oltre quella finestra.
  @override
  bool get usesDay {
    if (widget.order.timeMode == TimeMode.scheduled) return true;
    final r = reference;
    return r != null && r.difference(now()) > const Duration(hours: maxRolloverHours);
  }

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
