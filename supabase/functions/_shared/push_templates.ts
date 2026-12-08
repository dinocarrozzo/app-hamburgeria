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
  opts: { channel: string; sound?: string; ttl: string; orderId: string },
): FcmMessage {
  const clean: Record<string, string> = {};
  for (const [k, v] of Object.entries(data)) if (v !== undefined) clean[k] = v;
  const tag = `order_${opts.orderId}`;
  return {
    token,
    notification: { title, body },
    data: clean,
    android: {
      priority: 'HIGH',
      ttl: opts.ttl,
      collapse_key: tag,
      notification: { channel_id: opts.channel, ...(opts.sound ? { sound: opts.sound } : {}), tag },
    },
  };
}

const CUSTOMER_STATUS: Record<string, [string, string]> = {
  in_preparazione: ['Stiamo preparando il tuo ordine', 'Ti avviseremo appena è pronto'],
  pronto: ['Il tuo ordine è pronto', "Apri l'app per i dettagli"],
  in_consegna: ['Il tuo ordine è in consegna', 'È stato affidato al rider: arriverà a breve'],
  completato: ['Buon appetito!', 'Il tuo ordine è completato'],
  annullato: ['Ordine annullato', 'Il tuo ordine è stato annullato'],
};

/** null: tipo sconosciuto, app non pertinente al tipo, order_id mancante o stato senza notifica. */
export function buildMessage(row: TemplateRow, token: string, now: () => Date = () => new Date()): FcmMessage | null {
  const p = row.payload ?? {};
  const orderId = str(p.order_id);
  if (!orderId) return null;

  if (row.kind === 'new_order' || row.kind === 'order_unseen') {
    if (row.app !== 'staff') return null;
    const loc = str(p.location_name);
    const data = { kind: row.kind, order_id: orderId, location_id: str(p.location_id) };
    const opts = { channel: 'new_orders', sound: 'new_order', ttl: STAFF_TTL, orderId };
    if (row.kind === 'new_order') {
      const n = Number(p.items_count) || 0;
      const when = p.time_mode === 'asap' ? 'prima possibile' : (staffWhen(formatWhen(p.requested_time, now())) ?? 'da definire');
      return build(
        token,
        loc ? `Nuovo ordine — ${loc}` : 'Nuovo ordine',
        `${typeLabel(p.type)} · ${n} ${n === 1 ? 'voce' : 'voci'} · ${euro(p.total)} · ${when}`,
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

  if (row.kind === 'order_accepted' || row.kind === 'order_time_changed' || row.kind === 'order_status') {
    if (row.app !== 'customer') return null;
    // Nota: le notifiche order_status del cliente condividono il tag order_<id>: un ritento in ritardo
    // potrebbe sostituirne una più recente (accettato; l'app controlla comunque lo stato all'apertura).
    const status = str(p.status);
    const data = { kind: row.kind, order_id: orderId, status };
    const opts = { channel: 'orders', ttl: CUSTOMER_TTL, orderId };
    const when = formatWhen(p.promised_time, now());
    if (row.kind === 'order_accepted') {
      return build(token, 'Ordine accettato', when ? (when.day ? `Sarà pronto il ${when.day} alle ${when.hm}` : `Sarà pronto alle ${when.hm}`) : 'Il tuo ordine è stato accettato', data, opts);
    }
    if (row.kind === 'order_time_changed') {
      return build(token, 'Orario aggiornato', when ? (when.day ? `Il nuovo orario previsto è il ${when.day} alle ${when.hm}` : `Il nuovo orario previsto è ${when.hm}`) : "Controlla il nuovo orario nell'app", data, opts);
    }
    const t = status ? CUSTOMER_STATUS[status] : undefined;
    return t ? build(token, t[0], t[1], data, opts) : null;
  }
  return null;
}
