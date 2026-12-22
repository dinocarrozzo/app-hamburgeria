/// Modelli delle promozioni/avvisi (tabella `campaigns`, RPC `preview_campaign`,
/// `send_campaign`, `cancel_campaign`) e validazioni lato pannello.
library;

import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException, StorageException;

enum CampaignKind {
  promotion('promotion', 'Promozione'),
  info('info', 'Avviso informativo');

  const CampaignKind(this.db, this.label);
  final String db;
  final String label;

  static CampaignKind fromDb(Object? v) =>
      values.firstWhere((k) => k.db == v, orElse: () => throw FormatException('Tipo sconosciuto: $v'));
}

enum CampaignStatus {
  draft('draft', 'Bozza'),
  scheduled('scheduled', 'Programmata'),
  sending('sending', 'In invio'),
  sent('sent', 'Inviata'),
  cancelled('cancelled', 'Annullata');

  const CampaignStatus(this.db, this.label);
  final String db;
  final String label;

  bool get isHistory => this == sent || this == cancelled;

  static CampaignStatus fromDb(Object? v) =>
      values.firstWhere((s) => s.db == v, orElse: () => throw FormatException('Stato sconosciuto: $v'));
}

enum SegmentType {
  all('all', 'Tutti'),
  consented('consented', 'Chi ha dato il consenso'),

  /// Segmento predefinito calcolato dal server ([SegmentPreset], migrazione 0030).
  preset('preset', 'Segmento predefinito');

  const SegmentType(this.db, this.label);
  final String db;
  final String label;
}

/// Segmenti predefiniti dei clienti (chiavi di `customer_segment_catalog`, 0030). Le regole e i
/// numeri stanno solo nel database; qui ci sono i nomi.
enum SegmentPreset {
  nuovi('nuovi', 'Nuovi'),
  maiOrdinato('mai_ordinato', 'Mai ordinato'),
  abituali('abituali', 'Abituali'),
  dormienti('dormienti', 'A rischio / dormienti'),
  persi('persi', 'Persi'),
  grandiClienti('grandi_clienti', 'Grandi clienti'),
  soloRitiro('solo_ritiro', 'Solo ritiro'),
  soloConsegna('solo_consegna', 'Solo consegna'),
  viciniPremio('vicini_premio', 'Vicini a un premio');

  const SegmentPreset(this.db, this.label);
  final String db;
  final String label;

  static SegmentPreset? tryParse(Object? v) => values.where((p) => p.db == v).firstOrNull;
}

/// Destinatari: `{type, key?, location_id?}` (formato estendibile lato server; `key` solo con
/// `preset`). Un tipo o una chiave che il pannello non conosce restano leggibili ([raw]) e non
/// sono modificabili.
class CampaignSegment {
  const CampaignSegment({required this.type, this.preset, this.locationId, this.raw})
      : assert((type == SegmentType.preset) == (preset != null));

  final SegmentType? type;

  /// Solo con [SegmentType.preset].
  final SegmentPreset? preset;

  /// Clienti che hanno ordinato in questa sede (null = tutte).
  final String? locationId;
  final Map<String, dynamic>? raw;

  static const all = CampaignSegment(type: SegmentType.all);

  factory CampaignSegment.fromJson(Object? json) {
    final m = json is Map ? Map<String, dynamic>.from(json) : <String, dynamic>{};
    final preset = m['type'] == SegmentType.preset.db ? SegmentPreset.tryParse(m['key']) : null;
    var t = SegmentType.values.where((s) => s.db == m['type']).firstOrNull;
    if (t == SegmentType.preset && preset == null) t = null;
    return CampaignSegment(
        type: t, preset: preset, locationId: m['location_id'] as String?, raw: t == null ? m : null);
  }

  Map<String, dynamic> toJson() => raw ??
      {
        'type': type!.db,
        if (preset != null) 'key': preset!.db,
        if (locationId != null) 'location_id': locationId,
      };

  String get label => preset?.label ?? type?.label ?? 'Segmento personalizzato';
}

const _uuid = r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
final _linkWithId = RegExp('^hamburgeria://(promo|news|product)/($_uuid)\$');
final _menuLink = RegExp('^hamburgeria://menu(?:\\?location=($_uuid))?\$');

enum DeepLinkKind {
  none('Nessuno'),
  menu('Menu'),
  promo('Una promozione'),
  news('Una novità'),
  product('Un prodotto');

  const DeepLinkKind(this.label);
  final String label;
}

/// Collegamento diretto da un elenco chiuso (lo stesso del database):
/// `hamburgeria://promo|news|product/<uuid>` e `hamburgeria://menu[?location=<uuid>]`.
class DeepLinkTarget {
  const DeepLinkTarget(this.kind, [this.id]);

  final DeepLinkKind kind;

  /// Id dell'elemento; per il menu la sede (null = tutte).
  final String? id;

  static const none = DeepLinkTarget(DeepLinkKind.none);

  /// null per "Nessuno" o se manca l'elemento richiesto. UUID sempre in minuscolo.
  String? toUri() {
    final id = this.id?.toLowerCase();
    switch (kind) {
      case DeepLinkKind.none:
        return null;
      case DeepLinkKind.menu:
        return id == null ? 'hamburgeria://menu' : 'hamburgeria://menu?location=$id';
      case DeepLinkKind.promo || DeepLinkKind.news || DeepLinkKind.product:
        return id == null ? null : 'hamburgeria://${kind.name}/$id';
    }
  }

  /// Completo: "Nessuno", il menu, oppure un elemento scelto.
  bool get isComplete =>
      kind == DeepLinkKind.none || kind == DeepLinkKind.menu || (id != null && toUri() != null);

  static DeepLinkTarget parse(String? link) {
    if (link == null) return none;
    final m = _linkWithId.firstMatch(link);
    if (m != null) return DeepLinkTarget(DeepLinkKind.values.byName(m.group(1)!), m.group(2));
    final menu = _menuLink.firstMatch(link);
    if (menu != null) return DeepLinkTarget(DeepLinkKind.menu, menu.group(1));
    return none;
  }
}

class Campaign {
  const Campaign({
    required this.id,
    required this.kind,
    required this.title,
    required this.body,
    required this.segment,
    required this.status,
    required this.createdAt,
    this.imageUrl,
    this.deepLink,
    this.scheduledAt,
    this.sendStartedAt,
    this.sentAt,
    this.recipientsCount = 0,
    this.skippedRecent = 0,
    this.limitOverridden = false,
  });

  final String id;
  final CampaignKind kind;
  final String title;
  final String body;
  final String? imageUrl;
  final String? deepLink;
  final CampaignSegment segment;
  final DateTime? scheduledAt;
  final CampaignStatus status;
  final DateTime createdAt;
  final DateTime? sendStartedAt;
  final DateTime? sentAt;
  final int recipientsCount;

  /// Programmata non forzata: clienti saltati perché già raggiunti nelle 24 ore precedenti.
  final int skippedRecent;

  /// Inviata con "Invia comunque" oltre il limite giornaliero.
  final bool limitOverridden;

  static DateTime? _t(Object? v) => v == null ? null : DateTime.parse(v as String).toUtc();

  factory Campaign.fromJson(Map<String, dynamic> j) => Campaign(
        id: j['id'] as String,
        kind: CampaignKind.fromDb(j['kind']),
        title: j['title'] as String,
        body: j['body'] as String,
        imageUrl: j['image_url'] as String?,
        deepLink: j['deep_link'] as String?,
        segment: CampaignSegment.fromJson(j['segment']),
        scheduledAt: _t(j['scheduled_at']),
        status: CampaignStatus.fromDb(j['status']),
        createdAt: _t(j['created_at'])!,
        sendStartedAt: _t(j['send_started_at']),
        sentAt: _t(j['sent_at']),
        recipientsCount: (j['recipients_count'] as num?)?.toInt() ?? 0,
        skippedRecent: (j['skipped_recent'] as num?)?.toInt() ?? 0,
        limitOverridden: j['limit_overridden'] == true,
      );
}

/// Bozza da salvare (insert senza id, update delle sole bozze con id).
class CampaignDraft {
  const CampaignDraft({
    this.id,
    required this.kind,
    required this.title,
    required this.body,
    this.imageUrl,
    this.deepLink,
    this.segment = CampaignSegment.all,
    this.scheduledAt,
  });

  factory CampaignDraft.fromCampaign(Campaign c) => CampaignDraft(
        id: c.id,
        kind: c.kind,
        title: c.title,
        body: c.body,
        imageUrl: c.imageUrl,
        deepLink: c.deepLink,
        segment: c.segment,
        scheduledAt: c.scheduledAt,
      );

  /// null = bozza non ancora salvata.
  final String? id;
  final CampaignKind kind;
  final String title;
  final String body;
  final String? imageUrl;
  final String? deepLink;
  final CampaignSegment segment;

  /// null = "Invia subito" (all'invio). Sempre scritto in UTC.
  final DateTime? scheduledAt;

  CampaignDraft withoutImage() => CampaignDraft(
        id: id,
        kind: kind,
        title: title,
        body: body,
        deepLink: deepLink,
        segment: segment,
        scheduledAt: scheduledAt,
      );

  /// Solo le colonne di composizione (le uniche con grant): mai stato o contatori.
  Map<String, dynamic> toRow() => {
        'kind': kind.db,
        'title': title.trim(),
        'body': body.trim(),
        'image_url': imageUrl,
        'deep_link': deepLink,
        'segment': segment.toJson(),
        'scheduled_at': scheduledAt?.toUtc().toIso8601String(),
      };
}

const maxTitleLength = 80;
const maxBodyLength = 500;

String? campaignTitleError(String input) {
  final n = input.trim().runes.length;
  if (n == 0) return 'Obbligatorio';
  if (n > maxTitleLength) return 'Massimo $maxTitleLength caratteri';
  return null;
}

String? campaignBodyError(String input) {
  final n = input.trim().runes.length;
  if (n == 0) return 'Obbligatorio';
  if (n > maxBodyLength) return 'Massimo $maxBodyLength caratteri';
  return null;
}

/// Immagini: jpeg, png o webp fino a 2 MB (come il bucket `promo-images`).
const maxImageBytes = 2 * 1024 * 1024;
const imageContentTypes = {'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'webp': 'image/webp'};

/// Estensione ammessa (minuscola) oppure null.
String? imageExtension(String fileName) {
  final dot = fileName.lastIndexOf('.');
  if (dot < 0) return null;
  final ext = fileName.substring(dot + 1).toLowerCase();
  return imageContentTypes.containsKey(ext) ? ext : null;
}

/// Foto scelta: formato e peso massimo che si accetta di elaborare (§48: poi si rimpicciolisce).
const maxPickedImageBytes = 40 * 1024 * 1024;
const pickedImageTooBigError = 'Foto troppo grande per essere elaborata (massimo 40 MB)';

String? promoImageError(String fileName, int sizeBytes) {
  if (imageExtension(fileName) == null) return imageFormatError;
  return pickedImageError(sizeBytes);
}

/// Controllo prima della lettura: la foto viene poi ridotta, il limite di 2 MB vale dopo.
String? pickedImageError(int sizeBytes) {
  if (sizeBytes > maxPickedImageBytes) return pickedImageTooBigError;
  if (sizeBytes == 0) return 'Immagine vuota';
  return null;
}

const imageFormatError = 'Formato non ammesso: usa JPG, PNG o WEBP';

String? imageSizeError(int sizeBytes) {
  if (sizeBytes > maxImageBytes) return 'Immagine troppo grande (massimo 2 MB)';
  if (sizeBytes == 0) return 'Immagine vuota';
  return null;
}

/// Formato ricavato dai primi byte, per i file senza estensione nel nome (alcune gallerie Android).
String? sniffImageExtension(List<int> bytes) {
  bool at(int offset, List<int> magic) =>
      bytes.length >= offset + magic.length &&
      [for (var i = 0; i < magic.length; i++) bytes[offset + i] == magic[i]].every((ok) => ok);
  if (at(0, const [0xFF, 0xD8, 0xFF])) return 'jpg';
  if (at(0, const [0x89, 0x50, 0x4E, 0x47])) return 'png';
  if (at(0, 'RIFF'.codeUnits) && at(8, 'WEBP'.codeUnits)) return 'webp';
  return null;
}

/// Conteggi dell'anteprima / del limite morbido.
class Audience {
  const Audience({required this.recipients, required this.alreadyReceived24h});

  final int recipients;
  final int alreadyReceived24h;

  static Audience? tryParse(Object? json) {
    Object? v = json;
    if (v is String) {
      try {
        v = jsonDecode(v);
      } catch (_) {
        return null;
      }
    }
    if (v is! Map) return null;
    final r = v['recipients'];
    final a = v['already_received_24h'];
    if (r is! num || a is! num) return null;
    return Audience(recipients: r.toInt(), alreadyReceived24h: a.toInt());
  }
}

/// Esito di `send_campaign`.
sealed class SendOutcome {
  const SendOutcome();
}

/// Invio avviato (primo lotto accodato) o già concluso.
class SendStarted extends SendOutcome {
  const SendStarted({required this.recipients, required this.limitOverridden, required this.status});

  final int recipients;
  final bool limitOverridden;
  final CampaignStatus status;
}

class SendScheduled extends SendOutcome {
  const SendScheduled(this.at);

  final DateTime? at;
}

/// Limite morbido: promozione immediata con clienti già raggiunti nelle ultime 24 ore e senza
/// "Invia comunque". Nulla è cambiato sul server. [counts] null se il DETAIL non è leggibile.
class LimitExceeded extends SendOutcome {
  const LimitExceeded(this.counts);

  final Audience? counts;
}

SendOutcome parseSendResult(Object? json) {
  final m = json is Map ? json : const {};
  final status = CampaignStatus.values.where((s) => s.db == m['status']).firstOrNull;
  if (status == CampaignStatus.scheduled) {
    final at = m['scheduled_at'];
    return SendScheduled(at is String ? DateTime.parse(at).toUtc() : null);
  }
  return SendStarted(
    recipients: (m['recipients'] as num?)?.toInt() ?? 0,
    limitOverridden: m['limit_overridden'] == true,
    status: status ?? CampaignStatus.sending,
  );
}

/// `frequency_limit_exceeded` con i conteggi nel DETAIL; null per ogni altro errore.
LimitExceeded? limitExceededFrom(Object error) {
  if (error is! PostgrestException || error.message.trim() != 'frequency_limit_exceeded') return null;
  return LimitExceeded(Audience.tryParse(error.details));
}

/// "3 clienti hanno già ricevuto una promozione nelle ultime 24 ore".
String alreadyReceivedText(Audience? counts) {
  final n = counts?.alreadyReceived24h;
  if (n == null) return 'Alcuni clienti hanno già ricevuto una promozione nelle ultime 24 ore';
  if (n == 1) return '1 cliente ha già ricevuto una promozione nelle ultime 24 ore';
  return '$n clienti hanno già ricevuto una promozione nelle ultime 24 ore';
}

const _genericError = 'Operazione non riuscita. Riprova.';

const _campaignErrors = {
  'not_authenticated': 'Sessione scaduta: accedi di nuovo',
  'forbidden': 'Operazione non consentita',
  'campaign_not_found': 'Promozione non trovata: aggiorna l\'elenco',
  'invalid_status': 'La promozione è già stata inviata o annullata: aggiorna l\'elenco',
  'invalid_image_url':
      'Immagine non accettata: caricala di nuovo. Se succede ancora, salva senza immagine e avvisa chi gestisce il sistema',
  // 0018: manca promo_images_base_url (né impostazione né Vault)
  'images_not_configured':
      'Le immagini delle promozioni non sono configurate: salva senza immagine e avvisa chi gestisce il sistema',
  'invalid_deep_link': 'Collegamento non valido: sceglilo di nuovo',
  'invalid_segment': 'Destinatari non validi',
  'frequency_limit_exceeded': 'Limite giornaliero delle promozioni raggiunto',
};

/// Messaggi italiani per gli errori delle promozioni; mai testo grezzo del server.
String describeCampaignError(Object error) {
  if (error is StorageException) return 'Caricamento dell\'immagine non riuscito. Riprova.';
  if (error is! PostgrestException) return _genericError;
  if (error.code == '23514') return 'Valore fuori dai limiti consentiti';
  if (error.code == '42501') return 'Operazione non consentita';
  return _campaignErrors[error.message.trim()] ?? _genericError;
}
