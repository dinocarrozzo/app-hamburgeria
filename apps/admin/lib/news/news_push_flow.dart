import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../core/image_uploader.dart' show promoImagesBucket;
import '../menu/menu_dialogs.dart' show confirmMenuAction;
import '../promotions/campaign_dialog.dart';
import '../promotions/campaign_models.dart';
import '../promotions/campaign_send_flow.dart';
import '../promotions/campaigns_repository.dart';
import 'news_models.dart';

/// Accorcia [text] a [max] caratteri (come li conta il database), con «…» finale; non spezza
/// emoji composte.
String fitNotificationText(String text, int max) {
  final t = text.trim();
  if (t.runes.length <= max) return t;
  final out = StringBuffer();
  var used = 0;
  for (final g in t.characters) {
    used += g.runes.length;
    if (used > max - 1) break;
    out.write(g);
  }
  return '${out.toString().trimRight()}…';
}

/// Le notifiche accettano solo foto del bucket `promo-images`; le novità vecchie possono avere
/// un indirizzo esterno: in quel caso la notifica parte senza foto (si vede aprendo la novità).
String? _notificationImage(String? url) =>
    url != null && url.contains('/storage/v1/object/public/$promoImagesBucket/') ? url : null;

/// Notifica proposta per una novità: titolo, testo e foto della novità, tocco -> la novità.
/// Tipo predefinito **promozione** (solo chi ha dato il consenso): il pannello non può sapere se
/// una novità è commerciale, quindi si parte dalla scelta prudente; l'admin può passare ad avviso.
CampaignDraft newsCampaignDraft(NewsItem news) => CampaignDraft(
      kind: CampaignKind.promotion,
      title: fitNotificationText(news.title, maxTitleLength),
      body: fitNotificationText(news.body, maxBodyLength),
      imageUrl: _notificationImage(news.imageUrl),
      deepLink: DeepLinkTarget(DeepLinkKind.news, news.id).toUri(),
    );

const _draftKept = 'Notifica non inviata: la trovi tra le bozze in Promozioni';

/// Invia una novità PUBBLICATA come campagna: stesso editor delle promozioni (tipo, segmento con
/// il conteggio, testo, orario), poi stessa conferma, stesso limite giornaliero e stesse RPC
/// ([runSendFlow]). Annullando l'editor non resta nulla; dopo, resta la bozza.
Future<void> runNewsPushFlow(
  BuildContext context, {
  required CampaignsRepository repo,
  required NewsItem news,
  required DateTime Function() clock,
  required void Function(String message) notify,
}) async {
  final LinkTargets targets;
  final List<Campaign> campaigns;
  try {
    (targets, campaigns) = await (repo.linkTargets(), repo.list()).wait;
  } catch (_) {
    notify('Impossibile preparare la notifica. Riprova con «Invia come notifica».');
    return;
  }
  if (!context.mounted) return;
  final draft = await CampaignDialog.show(
    context,
    initial: newsCampaignDraft(news),
    title: 'Notifica della novità',
    submitLabel: 'Continua',
    targets: targets,
    promotions: campaigns,
  );
  if (draft == null) {
    notify('Notifica non inviata');
    return;
  }

  if (!context.mounted) return;
  final campaign = await _saveDraft(context, repo, draft, clock(), notify);
  if (campaign == null || !context.mounted) return;
  String? message;
  final sent = await runSendFlow(context, repo: repo, campaign: campaign, now: clock(), notify: (m) => message = m);
  notify([?message, if (!sent) _draftKept].join('\n'));
}

/// Salva la bozza; se la foto non è ammessa nelle notifiche propone di continuare senza.
/// null se non salvata (il motivo è già in [notify]).
Future<Campaign?> _saveDraft(
  BuildContext context,
  CampaignsRepository repo,
  CampaignDraft draft,
  DateTime now,
  void Function(String message) notify,
) async {
  try {
    final id = await repo.save(draft);
    return Campaign(
      id: id,
      kind: draft.kind,
      title: draft.title.trim(),
      body: draft.body.trim(),
      imageUrl: draft.imageUrl,
      deepLink: draft.deepLink,
      segment: draft.segment,
      scheduledAt: draft.scheduledAt,
      status: CampaignStatus.draft,
      createdAt: now,
    );
  } catch (e) {
    final imageRefused = draft.imageUrl != null &&
        e is PostgrestException &&
        const {'images_not_configured', 'invalid_image_url'}.contains(e.message.trim());
    if (!imageRefused) {
      notify(describeCampaignError(e));
      return null;
    }
  }
  if (!context.mounted) return null;
  final ok = await confirmMenuAction(
    context,
    title: 'Inviare la notifica senza foto?',
    message: 'La foto non può essere allegata alla notifica (avvisa chi gestisce il sistema). '
        'I clienti la vedranno aprendo la novità.',
    yes: 'Continua senza foto',
  );
  if (!ok || !context.mounted) {
    notify('Notifica non inviata');
    return null;
  }
  return _saveDraft(context, repo, draft.withoutImage(), now, notify);
}
