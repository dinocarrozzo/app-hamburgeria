import 'package:material_ui/material_ui.dart';

import '../news/news_models.dart' show formatNewsDate;
import 'campaign_models.dart';
import 'campaigns_repository.dart';

String _two(int n) => n.toString().padLeft(2, '0');

/// `12/12/2026 alle 18:30` (ora locale).
String _dayAt(DateTime t) {
  final l = t.toLocal();
  return '${_two(l.day)}/${_two(l.month)}/${l.year} alle ${_two(l.hour)}:${_two(l.minute)}';
}

/// Invio di una bozza dal pannello:
/// 1. anteprima (`preview_campaign`): destinatari e già raggiunti nelle 24 ore;
/// 2. conferma (per le programmate: scelta se includere chi è già stato raggiunto, = force);
/// 3. `send_campaign(id, force)`;
/// 4. se il server risponde `frequency_limit_exceeded` (limite MORBIDO): "N clienti hanno già
///    ricevuto una promozione nelle ultime 24 ore" con "Annulla" / "Invia comunque"; solo
///    "Invia comunque" richiama `send_campaign(id, true)`.
/// Ogni errore diventa un messaggio italiano in [notify]. `true` se l'invio è partito o è
/// programmato; `false` se è fallito o annullato (la bozza resta).
Future<bool> runSendFlow(
  BuildContext context, {
  required CampaignsRepository repo,
  required Campaign campaign,
  required DateTime now,
  required void Function(String message) notify,
}) async {
  final Audience audience;
  try {
    audience = await repo.preview(campaign.id);
  } catch (e) {
    notify(describeCampaignError(e));
    return false;
  }
  if (!context.mounted) return false;
  final force = await SendConfirmDialog.show(context, campaign: campaign, audience: audience, now: now);
  if (force == null || !context.mounted) return false;
  try {
    var outcome = await repo.send(campaign.id, force: force);
    if (outcome is LimitExceeded) {
      if (!context.mounted) return false;
      final override = await LimitDialog.show(context, outcome.counts);
      if (!override) {
        notify('Invio annullato: la promozione resta in bozza');
        return false;
      }
      outcome = await repo.send(campaign.id, force: true);
    }
    switch (outcome) {
      case SendStarted(:final recipients):
        notify('Invio avviato: $recipients destinatari');
        return true;
      case SendScheduled(:final at):
        notify(at == null ? 'Invio programmato' : 'Invio programmato per il ${_dayAt(at)}');
        return true;
      case LimitExceeded():
        // Non dovrebbe accadere dopo force=true: il server non applica il limite.
        notify(describeCampaignError(StateError('limite')));
        return false;
    }
  } catch (e) {
    notify(describeCampaignError(e));
    return false;
  }
}

/// Conferma con l'anteprima del conteggio. Restituisce null se annullata, altrimenti il
/// valore di `force` da inviare (vero solo per una promozione con orario e "includi" spuntato).
class SendConfirmDialog extends StatefulWidget {
  const SendConfirmDialog({super.key, required this.campaign, required this.audience, required this.now});

  final Campaign campaign;
  final Audience audience;
  final DateTime now;

  static Future<bool?> show(
    BuildContext context, {
    required Campaign campaign,
    required Audience audience,
    required DateTime now,
  }) => showDialog<bool>(
    context: context,
    builder: (_) => SendConfirmDialog(campaign: campaign, audience: audience, now: now),
  );

  @override
  State<SendConfirmDialog> createState() => _SendConfirmDialogState();
}

class _SendConfirmDialogState extends State<SendConfirmDialog> {
  bool _includeRecent = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.campaign;
    final a = widget.audience;
    final at = c.scheduledAt;
    // Solo per il testo: se partirà subito o all'orario lo decide il SERVER (send_campaign);
    // la scelta sul limite si mostra per ogni promozione con un orario, qualunque sia
    // l'orologio di questo dispositivo (§19, M3).
    final scheduled = at != null && at.isAfter(widget.now);
    final promo = c.kind == CampaignKind.promotion;
    final askForce = promo && at != null;
    return AlertDialog(
      title: Text('${scheduled ? 'Programmare' : 'Inviare'} «${c.title}»?'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${c.kind.label} · ${c.segment.label}'),
            const SizedBox(height: 8),
            Text(
              a.recipients == 0
                  ? 'Nessun destinatario al momento.'
                  : 'Destinatari: ${a.recipients} ${a.recipients == 1 ? 'cliente' : 'clienti'}',
            ),
            if (promo && !scheduled && a.alreadyReceived24h > 0)
              Text('Di questi, ${a.alreadyReceived24h} hanno già ricevuto una promozione nelle ultime 24 ore.'),
            if (at != null && !scheduled)
              Text(
                'L\'orario programmato (${formatNewsDate(at)}) risulta già passato: in quel caso l\'invio '
                'parte subito.',
              ),
            if (scheduled) ...[
              const SizedBox(height: 8),
              Text('Verrà inviata il ${_dayAt(at)}. I destinatari si contano di nuovo all\'orario d\'invio.'),
            ],
            if (askForce)
              CheckboxListTile(
                key: const ValueKey('force-scheduled'),
                contentPadding: EdgeInsets.zero,
                value: _includeRecent,
                onChanged: (v) => setState(() => _includeRecent = v ?? false),
                title: const Text('Invia anche a chi avrà già ricevuto una promozione nelle 24 ore precedenti'),
                subtitle: const Text('Se non lo spunti, all\'orario d\'invio quei clienti verranno saltati.'),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annulla')),
        FilledButton(
          key: const ValueKey('confirm-send'),
          onPressed: () => Navigator.of(context).pop(askForce && _includeRecent),
          child: Text(scheduled ? 'Programma' : 'Invia'),
        ),
      ],
    );
  }
}

/// Limite giornaliero superato (soglia di avviso, non blocco). `true` solo con "Invia comunque".
class LimitDialog extends StatelessWidget {
  const LimitDialog({super.key, required this.counts});

  final Audience? counts;

  static Future<bool> show(BuildContext context, Audience? counts) async =>
      await showDialog<bool>(
        context: context,
        builder: (_) => LimitDialog(counts: counts),
      ) ==
      true;

  @override
  Widget build(BuildContext context) {
    final total = counts?.recipients;
    return AlertDialog(
      title: const Text('Limite giornaliero delle promozioni'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(alreadyReceivedText(counts)),
          const SizedBox(height: 8),
          Text(
            'Il limite di una promozione al giorno è un avviso, non un blocco: puoi annullare '
            'oppure inviare comunque${total == null ? '' : ' a tutti i $total destinatari'}.',
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const ValueKey('limit-cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Annulla'),
        ),
        FilledButton(
          key: const ValueKey('limit-force'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Invia comunque'),
        ),
      ],
    );
  }
}
