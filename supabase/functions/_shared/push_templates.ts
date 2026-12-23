// Modelli dei messaggi push (italiano). Nessun dato personale: i payload della coda non ne contengono
// e qui si leggono solo i campi elencati.
import type { FcmMessage } from './fcm.ts';

export interface TemplateRow {
  kind: string;
  app: string;
  payload: Record<string, unknown>;
}

const TZ = 'Europe/Rome';
const STAFF_TTL = '600s';
const CUSTOMER_TTL = '3600s';
const TEST_TTL = '600s';
const RIDER_AVAILABLE_TTL = '600s';
const RIDER_WAITING_TTL = '120s';
const RIDER_TTL = '3600s';
/**
 * Allarme dei rider (Fase 3, decisions §31): canale con volume sveglia e sirena propria, DIVERSA da quella dello staff.
 * Un canale Android esistente non si cambia: nuovo suono o importanza = nuovo id (RiderApplication.kt, manifest, test).
 */
export const RIDER_ALARM_CHANNEL = 'new_deliveries_v1';
export const RIDER_ALARM_SOUND = 'new_delivery_alarm_v1';
/** Annullo e rilascio: avviso importante ma col suono normale (sostituiscono e tolgono l'allarme). */
const RIDER_CHANNEL = 'deliveries';
/** Un tag per ordine per tutti i messaggi ai rider: il rinvio sostituisce la notifica, annullo/rilascio la rimpiazzano. */
const riderTag = (orderId: string) => `delivery_${orderId}`;
const PROMO_TTL = '86400s';
/** Limite di FCM per il messaggio (byte). */
export const FCM_MAX_BYTES = 4096;
/** Margine sotto il limite: oltre, la campagna parte senza immagine. */
const FCM_SAFE_BYTES = 4000;

/** Configurazione dalle variabili d'ambiente della funzione. */
export interface PushConfig {
  /** PROMO_IMAGES_BASE_URL: URL pubblico del bucket promo-images (come app.settings.promo_images_base_url). */
  promoImagesBase?: string;
}

/** App ammessa per ogni tipo emesso dal database. Un tipo fuori elenco è un errore definitivo. */
const KIND_APP: Record<string, string> = {
  new_order: 'staff',
  order_unseen: 'staff',
  order_received: 'customer',
  order_accepted: 'customer',
  order_time_changed: 'customer',
  order_status: 'customer',
  rider_near: 'customer',
  delivery_available: 'rider',
  delivery_cancelled: 'rider',
  delivery_released: 'rider',
  delivery_waiting: 'rider',
  campaign_promotion: 'customer',
  campaign_info: 'customer',
  test_push: 'customer',
};
const CAMPAIGN_KINDS = new Set(['campaign_promotion', 'campaign_info']);
const UUID = '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
// Stesso elenco chiuso del database (0015, campaign_deep_link_ok): difesa in profondità.
const DEEP_LINK = new RegExp(`^hamburgeria://((promo|news|product)/${UUID}|menu(\\?location=${UUID})?)$`);

const optional = (v: unknown, ok: (s: string) => boolean) => v === null || v === undefined || (typeof v === 'string' && ok(v));
const IMAGE_FILE = /^[A-Za-z0-9_-][A-Za-z0-9._/-]*$/;

/**
 * Stessa regola di campaign_image_url_ok (0015): base obbligatoria e https, URL sotto la base, nome
 * di file prudente, niente '..' né '//', al massimo 2048 caratteri. Fuori regola l'immagine si ignora.
 */
export function imageAllowed(url: string, base: string | undefined): boolean {
  const b = base?.trim();
  if (!b || !b.startsWith('https://') || url.length > 2048) return false;
  const prefix = `${b.replace(/\/+$/, '')}/`;
  if (!url.startsWith(prefix)) return false;
  const file = url.slice(prefix.length);
  return IMAGE_FILE.test(file) && !file.includes('..') && !file.includes('//');
}

/** Dimensione in byte (UTF-8) di ciò che FCM conta: notifica, dati e opzioni Android. */
export function fcmPayloadBytes(m: FcmMessage): number {
  return new TextEncoder().encode(JSON.stringify({ notification: m.notification, data: m.data, android: m.android })).length;
}

/**
 * Motivo per cui una riga non potrà MAI essere consegnata (tipo sconosciuto, app sbagliata per il tipo,
 * payload senza i campi necessari), oppure null. send-push chiude queste righe come fallite subito
 * (fail_outbox) invece di segnarle inviate in silenzio.
 */
export function rejectReason(row: TemplateRow): string | null {
  const app = KIND_APP[row.kind];
  if (!app) return `unknown kind ${String(row.kind).slice(0, 40)}`;
  if (row.app !== app) return `app ${String(row.app).slice(0, 20)} not allowed for ${row.kind}`;
  const p = (row.payload && typeof row.payload === 'object' ? row.payload : {}) as Record<string, unknown>;
  if (CAMPAIGN_KINDS.has(row.kind)) {
    const ok = !!str(p.campaign_id) && !!str(p.title) && !!str(p.body) &&
      optional(p.image_url, () => true) && optional(p.deep_link, (d) => DEEP_LINK.test(d));
    return ok ? null : 'invalid payload';
  }
  if (row.kind === 'test_push') return null; // testo fisso, nessun campo
  return str(p.order_id) ? null : 'invalid payload';
}

const fmt = new Intl.DateTimeFormat('en-GB', {
  timeZone: TZ, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23',
});

function romeParts(d: Date): Record<string, string> {
  const o: Record<string, string> = {};
  for (const p of fmt.formatToParts(d)) o[p.type] = p.value;
  return o;
}

/** Orario a Roma: `day` (dd/MM) presente solo se non è oggi; null se la data non è valida. */
function formatWhen(value: unknown, now: Date): { day?: string; hm: string } | null {
  if (typeof value !== 'string' || !value) return null;
  const d = new Date(value);
  if (Number.isNaN(d.getTime())) return null;
  const t = romeParts(d);
  const n = romeParts(now);
  const hm = `${t.hour}:${t.minute}`;
  const sameDay = t.year === n.year && t.month === n.month && t.day === n.day;
  return sameDay ? { hm } : { day: `${t.day}/${t.month}`, hm };
}

const staffWhen = (w: { day?: string; hm: string } | null) => (w ? (w.day ? `${w.day} ${w.hm}` : w.hm) : null);
const str = (v: unknown): string | undefined => (typeof v === 'string' && v ? v : undefined);

function euro(v: unknown): string {
  const n = typeof v === 'number' ? v : typeof v === 'string' ? Number(v) : NaN;
  return `€${(Number.isFinite(n) ? n : 0).toFixed(2).replace('.', ',')}`;
}

const typeLabel = (t: unknown) => (t === 'delivery' ? 'Consegna' : 'Asporto');

function build(
  token: string,
  title: string,
  body: string,
  data: Record<string, string | undefined>,
  opts: { channel: string; sound?: string; ttl: string; orderId?: string; tag?: string; priority?: 'HIGH' | 'NORMAL'; image?: string },
): FcmMessage {
  const clean: Record<string, string> = {};
  for (const [k, v] of Object.entries(data)) if (v !== undefined) clean[k] = v;
  const tag = opts.tag ?? `order_${opts.orderId}`;
  return {
    token,
    notification: { title, body, ...(opts.image ? { image: opts.image } : {}) },
    data: clean,
    android: {
      priority: opts.priority ?? 'HIGH',
      ttl: opts.ttl,
      collapse_key: tag,
      notification: { channel_id: opts.channel, ...(opts.sound ? { sound: opts.sound } : {}), tag },
    },
  };
}

const CUSTOMER_STATUS: Record<string, [string, string]> = {
  in_preparazione: ['Stiamo preparando il tuo ordine', 'Ti avviseremo appena è pronto'],
  pronto: ['Il tuo ordine è pronto', "Apri l'app per i dettagli"],
  in_consegna: ['Il tuo ordine è in consegna', 'Consegnato al rider per la consegna: arriverà a breve'],
  completato: ['Buon appetito!', 'Il tuo ordine è completato'],
  annullato: ['Ordine annullato', 'Il tuo ordine è stato annullato'],
};

/** null: tipo sconosciuto, app non pertinente al tipo, order_id mancante o stato senza notifica. */
export function buildMessage(row: TemplateRow, token: string, now: () => Date = () => new Date(), cfg: PushConfig = {}): FcmMessage | null {
  const p = row.payload ?? {};

  if (CAMPAIGN_KINDS.has(row.kind)) {
    if (row.app !== 'customer' || rejectReason(row)) return null;
    // Titolo e testo li scrive l'admin (nessun dato del cliente: il payload è uguale per tutti).
    // Canali distinti: chi spegne le promozioni in Android riceve ancora gli avvisi di servizio.
    const id = str(p.campaign_id)!;
    const url = str(p.image_url);
    const image = url && imageAllowed(url, cfg.promoImagesBase) ? url : undefined;
    const make = (img?: string) =>
      build(token, str(p.title)!, str(p.body)!, { kind: row.kind, campaign_id: id, deep_link: str(p.deep_link) }, {
        channel: row.kind === 'campaign_info' ? 'info' : 'promotions', ttl: PROMO_TTL, tag: `campaign_${id}`, priority: 'NORMAL', image: img,
      });
    const m = make(image);
    // FCM rifiuta i messaggi oltre 4 KB: con testi lunghi a più byte l'immagine si sacrifica.
    return image && fcmPayloadBytes(m) > FCM_SAFE_BYTES ? make() : m;
  }

  if (row.kind === 'test_push') {
    // Prova chiesta dal cliente per il proprio telefono (send_test_push, 0031): testo fisso.
    if (row.app !== 'customer') return null;
    return build(token, 'Notifica di prova', 'Le notifiche funzionano su questo telefono', { kind: row.kind },
      { channel: 'orders', ttl: TEST_TTL, tag: 'test_push' });
  }

  const orderId = str(p.order_id);
  if (!orderId) return null;

  if (row.kind === 'new_order' || row.kind === 'order_unseen') {
    if (row.app !== 'staff') return null;
    const loc = str(p.location_name);
    const data = { kind: row.kind, order_id: orderId, location_id: str(p.location_id) };
    const opts = { channel: 'new_orders_v4', sound: 'new_order_alarm_v4', ttl: STAFF_TTL, orderId };
    if (row.kind === 'new_order') {
      const n = Number(p.items_count) || 0;
      const when = p.time_mode === 'asap' ? 'prima possibile' : (staffWhen(formatWhen(p.requested_time, now())) ?? 'da definire');
      return build(
        token,
        loc ? `Nuovo ordine — ${loc}` : 'Nuovo ordine',
        `${typeLabel(p.type)} · ${n} ${n === 1 ? 'voce' : 'voci'} · ${euro(p.total)} · ${when}${p.outside_hours === true ? ' · prenotato fuori orario' : ''}`,
        data,
        opts,
      );
    }
    const mins = Math.max(0, Math.floor(Number(p.minutes_waiting) || 0));
    return build(
      token,
      loc ? `Ordine non ancora visto — ${loc}` : 'Ordine non ancora visto',
      `In attesa da ${mins} min · ${typeLabel(p.type)}`,
      data,
      opts,
    );
  }

  if (row.kind === 'order_received' || row.kind === 'order_accepted' || row.kind === 'order_time_changed' || row.kind === 'order_status') {
    if (row.app !== 'customer') return null;
    // Nota: le notifiche order_status del cliente condividono il tag order_<id>: un ritento in ritardo
    // potrebbe sostituirne una più recente (accettato; l'app controlla comunque lo stato all'apertura).
    const status = str(p.status);
    const data = { kind: row.kind, order_id: orderId, status };
    const opts = { channel: 'orders', ttl: CUSTOMER_TTL, orderId };
    const when = formatWhen(p.promised_time, now());
    if (row.kind === 'order_received') {
      // Conferma di ricezione (0029): stesso tag order_<id> di «accettato», che la sostituisce.
      // Ordine inviato a sede chiusa (0032): lo staff lo vede solo all'apertura.
      const body = p.outside_hours === true
        ? "Abbiamo ricevuto il tuo ordine: lo confermeremo all'apertura"
        : 'Abbiamo ricevuto il tuo ordine: ti avvisiamo appena viene accettato';
      return build(token, 'Ordine ricevuto', body, data, opts);
    }
    if (row.kind === 'order_accepted') {
      return build(token, 'Ordine accettato', when ? (when.day ? `Sarà pronto il ${when.day} alle ${when.hm}` : `Sarà pronto alle ${when.hm}`) : 'Il tuo ordine è stato accettato', data, opts);
    }
    if (row.kind === 'order_time_changed') {
      return build(token, 'Orario aggiornato', when ? (when.day ? `Il nuovo orario previsto è il ${when.day} alle ${when.hm}` : `Il nuovo orario previsto è ${when.hm}`) : "Controlla il nuovo orario nell'app", data, opts);
    }
    const t = status ? CUSTOMER_STATUS[status] : undefined;
    return t ? build(token, t[0], t[1], data, opts) : null;
  }

  if (row.kind === 'rider_near') {
    if (row.app !== 'customer') return null;
    return build(token, 'Il rider è vicino', 'Il tuo ordine sta per arrivare', { kind: row.kind, order_id: orderId }, {
      channel: 'orders', ttl: CUSTOMER_TTL, orderId,
    });
  }

  if (row.kind === 'delivery_available' || row.kind === 'delivery_waiting') {
    if (row.app !== 'rider') return null;
    const alarm = { channel: RIDER_ALARM_CHANNEL, sound: RIDER_ALARM_SOUND, tag: riderTag(orderId) };
    const data = { kind: row.kind, order_id: orderId, location_id: str(p.location_id) };
    if (row.kind === 'delivery_available') {
      return build(token, 'Nuova consegna disponibile', "Un ordine è pronto da consegnare: aprilo nell'app per prenderlo", data,
        { ...alarm, ttl: RIDER_AVAILABLE_TTL });
    }
    // Rinvio finché la consegna è libera (0025): stesso tag, sostituisce la notifica e riavvia la sirena.
    return build(token, 'Consegna ancora libera', "Un ordine aspetta un rider: aprilo nell'app per prenderlo", data,
      { ...alarm, ttl: RIDER_WAITING_TTL });
  }
  if (row.kind === 'delivery_released') {
    if (row.app !== 'rider') return null;
    return build(token, 'Consegna riassegnata', "La consegna è stata riassegnata: non portarla, controlla l'app",
      { kind: row.kind, order_id: orderId }, { channel: RIDER_CHANNEL, ttl: RIDER_TTL, tag: riderTag(orderId) });
  }
  if (row.kind === 'delivery_cancelled') {
    if (row.app !== 'rider') return null;
    return build(token, 'Consegna annullata', "Un ordine che stai consegnando è stato annullato: controlla l'app",
      { kind: row.kind, order_id: orderId }, { channel: RIDER_CHANNEL, ttl: RIDER_TTL, tag: riderTag(orderId) });
  }
  return null;
}
