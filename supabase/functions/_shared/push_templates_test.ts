import { assert, assertEquals } from 'jsr:@std/assert@1';
import { buildMessage } from './push_templates.ts';

const OID = '11111111-2222-3333-4444-555555555555';
const clock = (iso: string) => () => new Date(iso);
// 2026-10-25 12:00 UTC = 13:00 a Roma (CET, l'ora legale è finita alle 01:00 UTC di quel giorno)
const NOW = clock('2026-10-25T12:00:00Z');

const newOrder = (over: Record<string, unknown> = {}) => ({
  kind: 'new_order',
  app: 'staff',
  payload: {
    order_id: OID, location_id: 'loc-1', location_name: 'Centro', type: 'delivery', items_count: 3,
    time_mode: 'asap', requested_time: null, total: 25.5, ...over,
  },
});
const cust = (kind: string, payload: Record<string, unknown> = {}) => ({
  kind, app: 'customer', payload: { order_id: OID, status: 'nuovo', promised_time: null, time_mode: 'asap', ...payload },
});

Deno.test('new_order: asap, consegna, plurale, struttura completa', () => {
  const m = buildMessage(newOrder(), 'TOK', NOW)!;
  assertEquals(m, {
    token: 'TOK',
    notification: { title: 'Nuovo ordine — Centro', body: 'Consegna · 3 voci · €25,50 · prima possibile' },
    data: { kind: 'new_order', order_id: OID, location_id: 'loc-1' },
    android: {
      priority: 'HIGH',
      ttl: '600s',
      collapse_key: `order_${OID}`,
      notification: { channel_id: 'new_orders', sound: 'new_order', tag: `order_${OID}` },
    },
  });
});
Deno.test('new_order: asporto, singolare, totale da stringa', () => {
  const m = buildMessage(newOrder({ type: 'pickup', items_count: 1, total: '9.9' }), 'T', NOW)!;
  assertEquals(m.notification.body, 'Asporto · 1 voce · €9,90 · prima possibile');
});
Deno.test('new_order: 0 voci plurale', () => {
  assertEquals(buildMessage(newOrder({ items_count: 0 }), 'T', NOW)!.notification.body.includes('0 voci'), true);
});
Deno.test('new_order: orario di oggi HH:mm Europe/Rome (CET dopo il cambio ora)', () => {
  // 17:30Z del 25/10 = 18:30 CET (con +2 fisso sarebbe 19:30)
  const m = buildMessage(newOrder({ time_mode: 'scheduled', requested_time: '2026-10-25T17:30:00Z' }), 'T', NOW)!;
  assertEquals(m.notification.body, 'Consegna · 3 voci · €25,50 · 18:30');
});
Deno.test('new_order: orario non di oggi dd/MM HH:mm, ora legale (CEST) del giorno prima', () => {
  // 20:30Z del 24/10 = 22:30 CEST
  const m = buildMessage(newOrder({ time_mode: 'scheduled', requested_time: '2026-10-24T20:30:00Z' }), 'T', NOW)!;
  assertEquals(m.notification.body, 'Consegna · 3 voci · €25,50 · 24/10 22:30');
});
Deno.test('new_order: estate CEST (+2)', () => {
  const m = buildMessage(newOrder({ time_mode: 'scheduled', requested_time: '2026-07-15T18:30:00Z' }), 'T', clock('2026-07-15T09:00:00Z'))!;
  assertEquals(m.notification.body.endsWith('· 20:30'), true);
});
Deno.test('new_order: "oggi" è la data di Roma, non quella UTC', () => {
  // 23:30Z del 31/12 = 00:30 del 01/01 a Roma; ora = 31/12 13:00 Roma
  const m = buildMessage(newOrder({ time_mode: 'scheduled', requested_time: '2026-12-31T23:30:00Z' }), 'T', clock('2026-12-31T12:00:00Z'))!;
  assertEquals(m.notification.body.endsWith('· 01/01 00:30'), true);
  // 22:30Z del 31/12 = 23:30 a Roma, ancora oggi
  const m2 = buildMessage(newOrder({ time_mode: 'scheduled', requested_time: '2026-12-31T22:30:00Z' }), 'T', clock('2026-12-31T12:00:00Z'))!;
  assertEquals(m2.notification.body.endsWith('· 23:30'), true);
});
Deno.test('new_order: scheduled senza orario valido -> "da definire"', () => {
  assertEquals(buildMessage(newOrder({ time_mode: 'scheduled', requested_time: null }), 'T', NOW)!.notification.body.endsWith('· da definire'), true);
  assertEquals(buildMessage(newOrder({ time_mode: 'scheduled', requested_time: 'garbage' }), 'T', NOW)!.notification.body.endsWith('· da definire'), true);
});
Deno.test('new_order: senza nome sede', () => {
  assertEquals(buildMessage(newOrder({ location_name: undefined }), 'T', NOW)!.notification.title, 'Nuovo ordine');
});

Deno.test('order_unseen: testi, stesso tag/canale/suono del new_order', () => {
  const m = buildMessage({ kind: 'order_unseen', app: 'staff', payload: { order_id: OID, location_id: 'loc-1', location_name: 'Centro', type: 'pickup', minutes_waiting: 7 } }, 'TOK', NOW)!;
  assertEquals(m.notification, { title: 'Ordine non ancora visto — Centro', body: 'In attesa da 7 min · Asporto' });
  assertEquals(m.data, { kind: 'order_unseen', order_id: OID, location_id: 'loc-1' });
  const n = buildMessage(newOrder(), 'TOK', NOW)!;
  assertEquals(m.android.notification, n.android.notification);
  assertEquals(m.android.collapse_key, n.android.collapse_key);
  assertEquals(m.android.ttl, '600s');
  assertEquals(m.android.priority, 'HIGH');
});

Deno.test('order_accepted', () => {
  const m = buildMessage(cust('order_accepted', { promised_time: '2026-10-25T17:30:00Z' }), 'TOK', NOW)!;
  assertEquals(m.notification, { title: 'Ordine accettato', body: 'Sarà pronto alle 18:30' });
  assertEquals(m.data, { kind: 'order_accepted', order_id: OID, status: 'nuovo' });
  assertEquals(m.android, {
    priority: 'HIGH', ttl: '3600s', collapse_key: `order_${OID}`,
    notification: { channel_id: 'orders', tag: `order_${OID}` },
  });
});
Deno.test('order_accepted: non oggi -> dd/MM HH:mm; senza orario -> testo generico', () => {
  assertEquals(buildMessage(cust('order_accepted', { promised_time: '2026-10-26T10:15:00Z' }), 'T', NOW)!.notification.body, 'Sarà pronto il 26/10 alle 11:15');
  assertEquals(buildMessage(cust('order_accepted'), 'T', NOW)!.notification.body, 'Il tuo ordine è stato accettato');
});
Deno.test('order_time_changed: non oggi -> "il dd/MM alle HH:mm"', () => {
  const m = buildMessage(cust('order_time_changed', { promised_time: '2026-10-24T20:30:00Z' }), 'T', NOW)!;
  assertEquals(m.notification.body, 'Il nuovo orario previsto è il 24/10 alle 22:30');
});
Deno.test('order_time_changed', () => {
  const m = buildMessage(cust('order_time_changed', { promised_time: '2026-07-15T18:30:00Z' }), 'T', clock('2026-07-15T08:00:00Z'))!;
  assertEquals(m.notification, { title: 'Orario aggiornato', body: 'Il nuovo orario previsto è 20:30' });
});
const statuses: Array<[string, string, string]> = [
  ['in_preparazione', 'Stiamo preparando il tuo ordine', 'Ti avviseremo appena è pronto'],
  ['pronto', 'Il tuo ordine è pronto', "Apri l'app per i dettagli"],
  ['in_consegna', 'Il tuo ordine è in consegna', 'È stato affidato al rider: arriverà a breve'],
  ['completato', 'Buon appetito!', 'Il tuo ordine è completato'],
  ['annullato', 'Ordine annullato', 'Il tuo ordine è stato annullato'],
];
for (const [status, title, body] of statuses) {
  Deno.test(`order_status ${status}`, () => {
    const m = buildMessage(cust('order_status', { status }), 'T', NOW)!;
    assertEquals(m.notification, { title, body });
    assertEquals(m.data, { kind: 'order_status', order_id: OID, status });
    assertEquals(m.android.notification.channel_id, 'orders');
    assertEquals(m.android.notification.tag, `order_${OID}`);
    assertEquals(m.android.collapse_key, `order_${OID}`);
  });
}

Deno.test('null: kind sconosciuto, stato sconosciuto/assente, order_id mancante', () => {
  assertEquals(buildMessage({ kind: 'boh', app: 'customer', payload: { order_id: OID } }, 'T', NOW), null);
  assertEquals(buildMessage(cust('order_status', { status: 'nuovo' }), 'T', NOW), null);
  assertEquals(buildMessage(cust('order_status', { status: 'xyz' }), 'T', NOW), null);
  assertEquals(buildMessage(cust('order_status', { status: undefined }), 'T', NOW), null);
  assertEquals(buildMessage(newOrder({ order_id: undefined }), 'T', NOW), null);
});

Deno.test('kind × app: i tipi staff non vanno mai a clienti/rider e viceversa', () => {
  for (const app of ['customer', 'rider']) {
    assertEquals(buildMessage({ ...newOrder(), app }, 'T', NOW), null, `new_order/${app}`);
    assertEquals(buildMessage({ kind: 'order_unseen', app, payload: { order_id: OID, minutes_waiting: 5 } }, 'T', NOW), null, `order_unseen/${app}`);
  }
  for (const kind of ['order_accepted', 'order_time_changed', 'order_status']) {
    for (const app of ['staff', 'rider']) {
      assertEquals(buildMessage({ ...cust(kind, { status: 'pronto', promised_time: '2026-10-25T17:30:00Z' }), app }, 'T', NOW), null, `${kind}/${app}`);
    }
  }
});

Deno.test('tutti i valori di data sono stringhe; nessun dato personale', () => {
  const pii = { customer_name: 'Mario Rossi', name: 'Mario', phone: '+39333', email: 'm@x.it', address: 'Via Roma 1', notes: 'citofono' };
  const rows = [
    newOrder({ ...pii, items_count: 2 }),
    { kind: 'order_unseen', app: 'staff', payload: { order_id: OID, location_id: 'l', location_name: 'C', type: 'pickup', minutes_waiting: 5, ...pii } },
    cust('order_accepted', { promised_time: '2026-10-25T17:30:00Z', ...pii }),
    cust('order_time_changed', { promised_time: '2026-10-25T17:30:00Z', ...pii }),
    ...statuses.map(([s]) => cust('order_status', { status: s, ...pii })),
  ];
  for (const r of rows) {
    const m = buildMessage(r, 'T', NOW)!;
    assert(m, r.kind);
    for (const v of Object.values(m.data)) assertEquals(typeof v, 'string');
    const dump = JSON.stringify(m);
    for (const v of Object.values(pii)) assertEquals(dump.includes(v), false, `PII ${v} in ${r.kind}`);
    assertEquals(Object.keys(m.data).some((k) => /name|phone|email|address|notes/.test(k)), false);
  }
});

Deno.test('il token è quello passato e non compare nel testo', () => {
  const m = buildMessage(newOrder(), 'SECRET-TOKEN-123', NOW)!;
  assertEquals(m.token, 'SECRET-TOKEN-123');
  assertEquals(JSON.stringify({ ...m, token: '' }).includes('SECRET-TOKEN-123'), false);
});

Deno.test('senza clock iniettato usa l orologio reale (non lancia)', () => {
  assert(buildMessage(newOrder({ time_mode: 'scheduled', requested_time: '2000-01-01T10:00:00Z' }), 'T'));
});
