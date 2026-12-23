import { assert, assertEquals } from 'jsr:@std/assert@1';
import { buildMessage, FCM_MAX_BYTES, fcmPayloadBytes, imageAllowed, rejectReason } from './push_templates.ts';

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
      notification: { channel_id: 'new_orders_v4', sound: 'new_order_alarm_v4', tag: `order_${OID}` },
    },
  });
});
Deno.test('new_order: asporto, singolare, totale da stringa', () => {
  const m = buildMessage(newOrder({ type: 'pickup', items_count: 1, total: '9.9' }), 'T', NOW)!;
  assertEquals(m.notification.body, 'Asporto · 1 voce · €9,90 · prima possibile');
});
Deno.test('new_order: prenotato fuori orario, all\'apertura lo dice', () => {
  assertEquals(buildMessage(newOrder({ outside_hours: true }), 'T', NOW)!.notification.body, 'Consegna · 3 voci · €25,50 · prima possibile · prenotato fuori orario');
  assertEquals(buildMessage(newOrder({ outside_hours: 'true' }), 'T', NOW)!.notification.body, 'Consegna · 3 voci · €25,50 · prima possibile');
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
  assertEquals(m.android.notification.channel_id, 'new_orders_v4');
  assertEquals(m.android.notification.sound, 'new_order_alarm_v4');
  assertEquals(m.android.collapse_key, n.android.collapse_key);
  assertEquals(m.android.ttl, '600s');
  assertEquals(m.android.priority, 'HIGH');
});

// Rinvii di sicurezza (decisions §28-§29): affinché il suono RIPARTA a ogni rinvio, la notifica deve poter
// essere ripubblicata con lo stesso tag (Android la sostituisce e, senza setOnlyAlertOnce, la
// riannuncia con suono e vibrazione). L'API FCM v1 non ha un campo "only alert once": il sistema
// non lo imposta mai; il test blocca qualunque campo di quel tipo e il tag per ordine.
Deno.test('rinvii: tag per ordine (stesso ordine = stesso tag, ordini diversi = tag diversi), nessun onlyAlertOnce, canale v4', () => {
  const unseen = (oid: string, mins: number) =>
    buildMessage({ kind: 'order_unseen', app: 'staff', payload: { order_id: oid, location_name: 'Centro', type: 'pickup', minutes_waiting: mins } }, 'T', NOW)!;
  const a1 = unseen(OID, 0);
  const a2 = unseen(OID, 3);
  const b = unseen('altro-ordine', 0);
  assertEquals(a1.android.notification.tag, `order_${OID}`);
  assertEquals(a1.android.notification.tag, a2.android.notification.tag);
  assertEquals(a1.android.collapse_key, a2.android.collapse_key);
  assertEquals(b.android.notification.tag, 'order_altro-ordine');
  assertEquals(a1.android.notification.tag === b.android.notification.tag, false);
  for (const m of [a1, a2, b, buildMessage(newOrder(), 'T', NOW)!]) {
    assertEquals(/only.?alert|silent/i.test(JSON.stringify(m)), false);
    assertEquals(m.android.notification.channel_id, 'new_orders_v4');
    assertEquals(m.android.notification.sound, 'new_order_alarm_v4');
  }
});

Deno.test('order_received: titolo, testo, canale orders, stesso tag di order_accepted, TTL come gli altri', () => {
  const m = buildMessage(cust('order_received'), 'TOK', NOW)!;
  assertEquals(m.notification, { title: 'Ordine ricevuto', body: 'Abbiamo ricevuto il tuo ordine: ti avvisiamo appena viene accettato' });
  assertEquals(m.data, { kind: 'order_received', order_id: OID, status: 'nuovo' });
  assertEquals(m.android, {
    priority: 'HIGH', ttl: '3600s', collapse_key: `order_${OID}`,
    notification: { channel_id: 'orders', tag: `order_${OID}` },
  });
  const acc = buildMessage(cust('order_accepted'), 'TOK', NOW)!;
  assertEquals(m.android.collapse_key, acc.android.collapse_key);
  assertEquals(m.android.notification.tag, acc.android.notification.tag);
  assertEquals(m.android.ttl, acc.android.ttl);
});
Deno.test('order_received: fuori orario -> conferma all\'apertura; tutto il resto uguale', () => {
  const m = buildMessage(cust('order_received', { outside_hours: true }), 'TOK', NOW)!;
  assertEquals(m.notification, { title: 'Ordine ricevuto', body: "Abbiamo ricevuto il tuo ordine: lo confermeremo all'apertura" });
  const inHours = buildMessage(cust('order_received', { outside_hours: false }), 'TOK', NOW)!;
  assertEquals(inHours.notification.body, 'Abbiamo ricevuto il tuo ordine: ti avvisiamo appena viene accettato');
  assertEquals({ ...m, notification: null }, { ...inHours, notification: null });
});
Deno.test('order_received: solo app customer; senza order_id niente; rejectReason coerente', () => {
  for (const app of ['staff', 'rider']) {
    assertEquals(buildMessage({ ...cust('order_received'), app }, 'T', NOW), null, `order_received/${app}`);
    assertEquals(rejectReason({ kind: 'order_received', app, payload: { order_id: OID } }), `app ${app} not allowed for order_received`);
  }
  assertEquals(buildMessage(cust('order_received', { order_id: undefined }), 'T', NOW), null);
  assertEquals(rejectReason({ kind: 'order_received', app: 'customer', payload: { order_id: OID } }), null);
  assertEquals(rejectReason({ kind: 'order_received', app: 'customer', payload: {} }), 'invalid payload');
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
  ['in_consegna', 'Il tuo ordine è in consegna', 'Consegnato al rider per la consegna: arriverà a breve'],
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
  for (const kind of ['order_received', 'order_accepted', 'order_time_changed', 'order_status']) {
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

// ---- Blocco C: rider_near, consegne per i rider, campagne, tipi sconosciuti ----
const CID = '99999999-8888-7777-6666-555555555555';
const camp = (kind: string, over: Record<string, unknown> = {}) => ({
  kind, app: 'customer',
  payload: {
    campaign_id: CID, title: 'Doppio burger', body: 'A 9 euro fino a domenica',
    image_url: 'https://abc.supabase.co/storage/v1/object/public/promo-images/doppio.jpg',
    deep_link: `hamburgeria://product/${OID}`, ...over,
  },
});

Deno.test('rider_near: testo, canale orders, solo order_id nei dati', () => {
  const m = buildMessage({ kind: 'rider_near', app: 'customer', payload: { order_id: OID } }, 'TOK', NOW)!;
  assertEquals(m, {
    token: 'TOK',
    notification: { title: 'Il rider è vicino', body: 'Il tuo ordine sta per arrivare' },
    data: { kind: 'rider_near', order_id: OID },
    android: { priority: 'HIGH', ttl: '3600s', collapse_key: `order_${OID}`, notification: { channel_id: 'orders', tag: `order_${OID}` } },
  });
});
Deno.test('delivery_available (Fase 3): rider, allarme new_deliveries_v1 con la sirena rider, tag delivery_<id>, 10 minuti', () => {
  const m = buildMessage({ kind: 'delivery_available', app: 'rider', payload: { order_id: OID, location_id: 'loc-1' } }, 'TOK', NOW)!;
  assertEquals(m, {
    token: 'TOK',
    notification: { title: 'Nuova consegna disponibile', body: "Un ordine è pronto da consegnare: aprilo nell'app per prenderlo" },
    data: { kind: 'delivery_available', order_id: OID, location_id: 'loc-1' },
    android: {
      priority: 'HIGH', ttl: '600s', collapse_key: `delivery_${OID}`,
      notification: { channel_id: 'new_deliveries_v1', sound: 'new_delivery_alarm_v1', tag: `delivery_${OID}` },
    },
  });
});
Deno.test('delivery_waiting (Fase 3): «Consegna ancora libera», allarme new_deliveries_v1, sirena rider, TTL 120 s, tag delivery_<id>', () => {
  const m = buildMessage({ kind: 'delivery_waiting', app: 'rider', payload: { order_id: OID, location_id: 'loc-1', minutes_waiting: 3 } }, 'TOK', NOW)!;
  assertEquals(m, {
    token: 'TOK',
    notification: { title: 'Consegna ancora libera', body: "Un ordine aspetta un rider: aprilo nell'app per prenderlo" },
    data: { kind: 'delivery_waiting', order_id: OID, location_id: 'loc-1' },
    android: {
      priority: 'HIGH', ttl: '120s', collapse_key: `delivery_${OID}`,
      notification: { channel_id: 'new_deliveries_v1', sound: 'new_delivery_alarm_v1', tag: `delivery_${OID}` },
    },
  });
});
Deno.test('rider: stesso tag e collapse_key per i quattro tipi dello stesso ordine (il rinvio sostituisce, annullo/rilascio tolgono l\'allarme); ordini diversi = tag diversi', () => {
  const OID2 = '22222222-2222-3333-4444-555555555555';
  const tags = (oid: string) => ['delivery_available', 'delivery_waiting', 'delivery_cancelled', 'delivery_released'].map((kind) => {
    const m = buildMessage({ kind, app: 'rider', payload: { order_id: oid, location_id: 'l', minutes_waiting: 1 } }, 'T', NOW)!;
    return [m.android.notification.tag, m.android.collapse_key];
  });
  for (const [tag, ck] of tags(OID)) assertEquals([tag, ck], [`delivery_${OID}`, `delivery_${OID}`]);
  for (const [tag] of tags(OID2)) assertEquals(tag, `delivery_${OID2}`);
});
Deno.test('rider: allarme mai silenzioso né «una sola volta»; annullo e rilascio sul canale normale deliveries', () => {
  for (const kind of ['delivery_available', 'delivery_waiting', 'delivery_cancelled', 'delivery_released']) {
    const m = buildMessage({ kind, app: 'rider', payload: { order_id: OID, location_id: 'l' } }, 'T', NOW)!;
    const dump = JSON.stringify(m);
    assertEquals(/onlyAlertOnce|only_alert_once|silent|notification_count/i.test(dump), false, kind);
    assertEquals(m.android.priority, 'HIGH', kind);
    const alarm = kind === 'delivery_available' || kind === 'delivery_waiting';
    assertEquals(m.android.notification.channel_id, alarm ? 'new_deliveries_v1' : 'deliveries', kind);
    assertEquals(m.android.notification.sound, alarm ? 'new_delivery_alarm_v1' : undefined, kind);
  }
});
Deno.test('delivery_waiting: messaggio sotto il limite di FCM', () => {
  const m = buildMessage({ kind: 'delivery_waiting', app: 'rider', payload: { order_id: OID, location_id: OID, minutes_waiting: 9999 } }, 'T', NOW)!;
  assert(fcmPayloadBytes(m) <= 4000);
});
Deno.test('delivery_released: rider, canale deliveries, testo della riassegnazione', () => {
  const m = buildMessage({ kind: 'delivery_released', app: 'rider', payload: { order_id: OID } }, 'TOK', NOW)!;
  assertEquals(m, {
    token: 'TOK',
    notification: { title: 'Consegna riassegnata', body: "La consegna è stata riassegnata: non portarla, controlla l'app" },
    data: { kind: 'delivery_released', order_id: OID },
    android: { priority: 'HIGH', ttl: '3600s', collapse_key: `delivery_${OID}`, notification: { channel_id: 'deliveries', tag: `delivery_${OID}` } },
  });
});
Deno.test('delivery_cancelled: rider, canale deliveries', () => {
  const m = buildMessage({ kind: 'delivery_cancelled', app: 'rider', payload: { order_id: OID } }, 'TOK', NOW)!;
  assertEquals(m.notification, { title: 'Consegna annullata', body: "Un ordine che stai consegnando è stato annullato: controlla l'app" });
  assertEquals(m.data, { kind: 'delivery_cancelled', order_id: OID });
  assertEquals(m.android, { priority: 'HIGH', ttl: '3600s', collapse_key: `delivery_${OID}`, notification: { channel_id: 'deliveries', tag: `delivery_${OID}` } });
});
const BASE = 'https://abc.supabase.co/storage/v1/object/public/promo-images';
const CFG = { promoImagesBase: BASE };
const IMG = `${BASE}/doppio.jpg`;
for (const [kind, channel] of [['campaign_promotion', 'promotions'], ['campaign_info', 'info']]) {
  Deno.test(`${kind}: titolo e testo dalla campagna, immagine (solo in notification) e collegamento, canale ${channel}`, () => {
    const m = buildMessage(camp(kind), 'TOK', NOW, CFG)!;
    assertEquals(m, {
      token: 'TOK',
      notification: { title: 'Doppio burger', body: 'A 9 euro fino a domenica', image: IMG },
      data: { kind, campaign_id: CID, deep_link: `hamburgeria://product/${OID}` },
      android: { priority: 'NORMAL', ttl: '86400s', collapse_key: `campaign_${CID}`, notification: { channel_id: channel, tag: `campaign_${CID}` } },
    });
  });
  Deno.test(`${kind}: senza immagine né collegamento`, () => {
    const m = buildMessage(camp(kind, { image_url: null, deep_link: null }), 'TOK', NOW, CFG)!;
    assertEquals(m.notification, { title: 'Doppio burger', body: 'A 9 euro fino a domenica' });
    assertEquals(m.data, { kind, campaign_id: CID });
  });
  Deno.test(`${kind}: senza PROMO_IMAGES_BASE_URL l'immagine è ignorata (il messaggio parte)`, () => {
    for (const cfg of [undefined, {}, { promoImagesBase: '' }, { promoImagesBase: '  ' }]) {
      const m = buildMessage(camp(kind), 'TOK', NOW, cfg)!;
      assertEquals(m.notification, { title: 'Doppio burger', body: 'A 9 euro fino a domenica' }, JSON.stringify(cfg));
    }
  });
  Deno.test(`${kind}: immagine fuori dalla regola del database -> ignorata`, () => {
    for (const url of ['http://abc.supabase.co/storage/v1/object/public/promo-images/a.png', 'https://evil.example/storage/v1/object/public/promo-images/a.png',
      `${BASE}/../x.png`, `${BASE}//a.png`, `${BASE}/a//b.png`, `${BASE}/a.png?x=1`, `${BASE}/`, `${BASE}X/a.png`, `${BASE}/${'a'.repeat(2048)}.png`]) {
      const m = buildMessage(camp(kind, { image_url: url }), 'TOK', NOW, CFG)!;
      assertEquals(m.notification.image, undefined, url);
      assertEquals(rejectReason(camp(kind, { image_url: url })), null, url);
    }
  });
}
Deno.test('imageAllowed: stessa regola di campaign_image_url_ok (base obbligatoria, barra finale tollerata)', () => {
  assertEquals(imageAllowed(`${BASE}/2026/12/burger_1.jpg`, BASE), true);
  assertEquals(imageAllowed(`${BASE}/a.png`, ` ${BASE}/ `), true);
  assertEquals(imageAllowed(`${BASE}/a.png`, undefined), false);
  assertEquals(imageAllowed(`${BASE}/a.png`, 'http://abc.supabase.co/storage/v1/object/public/promo-images'), false);
  assertEquals(imageAllowed(`${BASE}/.a.png`, BASE), false);
  assertEquals(imageAllowed(`${BASE}/a b.png`, BASE), false);
});
Deno.test('campagna più grande ammessa (titolo 80, testo 500, immagine 2048): sotto i 4 KB di FCM con l\'immagine', () => {
  const img = `${BASE}/${'a'.repeat(2048 - BASE.length - 1)}`;
  assertEquals(img.length, 2048);
  const m = buildMessage(camp('campaign_promotion', { title: 't'.repeat(80), body: 'b'.repeat(500), image_url: img, deep_link: `hamburgeria://menu?location=${OID}` }), 'TOK', NOW, CFG)!;
  assertEquals(m.notification.image, img);
  assert(fcmPayloadBytes(m) < FCM_MAX_BYTES, `${fcmPayloadBytes(m)} byte`);
});
Deno.test('campagna oltre i 4 KB (testo con caratteri di 4 byte): si toglie l\'immagine e il messaggio sta nel limite', () => {
  const img = `${BASE}/${'a'.repeat(2048 - BASE.length - 1)}`;
  const m = buildMessage(camp('campaign_promotion', { title: '🍔'.repeat(80), body: '🍔'.repeat(500), image_url: img }), 'TOK', NOW, CFG)!;
  assertEquals(m.notification.image, undefined);
  assertEquals(m.notification.body, '🍔'.repeat(500));
  assert(fcmPayloadBytes(m) < FCM_MAX_BYTES, `${fcmPayloadBytes(m)} byte`);
});

Deno.test('rejectReason: tipi noti con app e payload giusti -> null', () => {
  const ok = [
    { kind: 'new_order', app: 'staff', payload: { order_id: OID } },
    { kind: 'order_unseen', app: 'staff', payload: { order_id: OID } },
    ...['order_received', 'order_accepted', 'order_time_changed', 'order_status', 'rider_near'].map((kind) => ({ kind, app: 'customer', payload: { order_id: OID } })),
    { kind: 'delivery_available', app: 'rider', payload: { order_id: OID } },
    { kind: 'delivery_cancelled', app: 'rider', payload: { order_id: OID } },
    { kind: 'delivery_released', app: 'rider', payload: { order_id: OID } },
    { kind: 'delivery_waiting', app: 'rider', payload: { order_id: OID } },
    camp('campaign_promotion'), camp('campaign_info'), camp('campaign_info', { image_url: null, deep_link: null }),
    camp('campaign_info', { deep_link: 'hamburgeria://menu' }), camp('campaign_info', { deep_link: `hamburgeria://menu?location=${OID}` }),
  ];
  for (const r of ok) assertEquals(rejectReason(r), null, `${r.kind}/${r.app}`);
});
Deno.test('rejectReason: tipo sconosciuto -> motivo (troncato)', () => {
  assertEquals(rejectReason({ kind: 'boh', app: 'customer', payload: { order_id: OID } }), 'unknown kind boh');
  assertEquals(rejectReason({ kind: 'x'.repeat(100), app: 'customer', payload: {} }), `unknown kind ${'x'.repeat(40)}`);
});
Deno.test('rejectReason: app sbagliata per il tipo', () => {
  assertEquals(rejectReason({ kind: 'new_order', app: 'customer', payload: { order_id: OID } }), 'app customer not allowed for new_order');
  assertEquals(rejectReason({ kind: 'rider_near', app: 'rider', payload: { order_id: OID } }), 'app rider not allowed for rider_near');
  assertEquals(rejectReason({ kind: 'delivery_available', app: 'staff', payload: { order_id: OID } }), 'app staff not allowed for delivery_available');
  assertEquals(rejectReason({ kind: 'delivery_released', app: 'customer', payload: { order_id: OID } }), 'app customer not allowed for delivery_released');
  for (const app of ['customer', 'staff']) {
    assertEquals(rejectReason({ kind: 'delivery_waiting', app, payload: { order_id: OID } }), `app ${app} not allowed for delivery_waiting`);
  }
  assertEquals(rejectReason({ ...camp('campaign_promotion'), app: 'staff' }), 'app staff not allowed for campaign_promotion');
});
Deno.test('rejectReason: payload non valido', () => {
  for (const r of [
    { kind: 'order_status', app: 'customer', payload: {} },
    { kind: 'delivery_cancelled', app: 'rider', payload: { order_id: 5 } },
    { kind: 'delivery_waiting', app: 'rider', payload: { location_id: 'l' } },
    { kind: 'rider_near', app: 'customer', payload: null as unknown as Record<string, unknown> },
    camp('campaign_info', { campaign_id: undefined }),
    camp('campaign_info', { title: '' }),
    camp('campaign_info', { body: 3 }),
    camp('campaign_info', { image_url: 5 }),
    camp('campaign_info', { deep_link: 'https://evil.example' }),
    camp('campaign_info', { deep_link: 'hamburgeria://admin' }),
  ]) assertEquals(rejectReason(r), 'invalid payload', JSON.stringify(r.payload));
});
Deno.test('kind × app (Blocco C): rider_near solo clienti, consegne solo rider, campagne solo clienti', () => {
  for (const app of ['staff', 'rider']) assertEquals(buildMessage({ kind: 'rider_near', app, payload: { order_id: OID } }, 'T', NOW), null);
  for (const app of ['staff', 'customer']) {
    assertEquals(buildMessage({ kind: 'delivery_available', app, payload: { order_id: OID } }, 'T', NOW), null);
    assertEquals(buildMessage({ kind: 'delivery_cancelled', app, payload: { order_id: OID } }, 'T', NOW), null);
    assertEquals(buildMessage({ kind: 'delivery_released', app, payload: { order_id: OID } }, 'T', NOW), null);
    assertEquals(buildMessage({ kind: 'delivery_waiting', app, payload: { order_id: OID } }, 'T', NOW), null);
  }
  for (const app of ['staff', 'rider']) assertEquals(buildMessage({ ...camp('campaign_info'), app }, 'T', NOW), null);
});
Deno.test('Blocco C: dati solo stringhe, nessun dato personale nei messaggi', () => {
  const pii = { customer_name: 'Mario Rossi', phone: '+39333', email: 'm@x.it', address: 'Via Roma 1', address_notes: 'citofono' };
  const rows = [
    { kind: 'rider_near', app: 'customer', payload: { order_id: OID, ...pii } },
    { kind: 'delivery_available', app: 'rider', payload: { order_id: OID, location_id: 'l', ...pii } },
    { kind: 'delivery_cancelled', app: 'rider', payload: { order_id: OID, ...pii } },
    { kind: 'delivery_released', app: 'rider', payload: { order_id: OID, ...pii } },
    { kind: 'delivery_waiting', app: 'rider', payload: { order_id: OID, location_id: 'l', minutes_waiting: 4, ...pii } },
    camp('campaign_promotion', pii), camp('campaign_info', pii),
  ];
  for (const r of rows) {
    const m = buildMessage(r, 'T', NOW)!;
    assert(m, r.kind);
    for (const v of Object.values(m.data)) assertEquals(typeof v, 'string');
    const dump = JSON.stringify(m);
    for (const v of Object.values(pii)) assertEquals(dump.includes(v), false, `PII ${v} in ${r.kind}`);
  }
});

Deno.test('test_push: testo fisso, canale orders, priorità alta, solo app customer', () => {
  const m = buildMessage({ kind: 'test_push', app: 'customer', payload: { title: 'altro' } }, 'TOK', NOW)!;
  assertEquals(m.notification, { title: 'Notifica di prova', body: 'Le notifiche funzionano su questo telefono' });
  assertEquals(m.data, { kind: 'test_push' });
  assertEquals(m.android, { priority: 'HIGH', ttl: '600s', collapse_key: 'test_push', notification: { channel_id: 'orders', tag: 'test_push' } });
  assertEquals(rejectReason({ kind: 'test_push', app: 'customer', payload: {} }), null);
  for (const app of ['staff', 'rider']) {
    assertEquals(buildMessage({ kind: 'test_push', app, payload: {} }, 'T', NOW), null);
    assertEquals(rejectReason({ kind: 'test_push', app, payload: {} }), `app ${app} not allowed for test_push`);
  }
});
