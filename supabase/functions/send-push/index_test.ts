import { assert, assertEquals } from 'jsr:@std/assert@1';
import { createHandler, type Deps } from './index.ts';
import type { FcmClient, FcmMessage, SendOutcome, ServiceAccount } from '../_shared/fcm.ts';
import type { OutboxRow, PushRepo } from '../_shared/push_repo.ts';

const SECRET = 'whsec-test-123';
const SA = JSON.stringify({ client_email: 'svc@p.iam', private_key: 'PRIVATE-KEY-MATERIAL', project_id: 'p' });
const OID = 'aaaaaaaa-0000-0000-0000-000000000001';

const row = (id: string, over: Partial<OutboxRow> = {}): OutboxRow => ({
  id, user_id: 'u-' + id, app: 'staff', kind: 'new_order', attempts: 1,
  payload: { order_id: OID, location_id: 'l1', location_name: 'Centro', type: 'delivery', items_count: 2, time_mode: 'asap', requested_time: null, total: 10 },
  ...over,
});

interface Fakes {
  batches: OutboxRow[][];
  tokens: Record<string, string[] | Error>;
  finishResult: (id: string) => boolean | Error;
  outcomes: (m: FcmMessage) => SendOutcome | Promise<SendOutcome>;
  claimHook?: () => void;
  deleteError?: Error;
  onDelete?: () => void;
  /** Stato per order_id (default 'nuovo'); null = ordine inesistente. */
  status: Record<string, string | null | Error>;
  failResult?: (id: string) => boolean | Error;
}
function setup(over: Partial<Fakes> = {}, depOver: Partial<Deps> = {}) {
  const f: Fakes = { batches: [], tokens: {}, finishResult: () => true, outcomes: () => ({ kind: 'ok' }), status: {}, ...over };
  const log = {
    claims: [] as number[],
    finishes: [] as Array<{ id: string; attempts: number; ok: boolean; error: string | null; retryIn: number }>,
    deleted: [] as string[][],
    sent: [] as FcmMessage[],
    tokensFor: [] as Array<[string, string, boolean]>,
    fails: [] as Array<{ id: string; attempts: number; error: string }>,
    createFcm: 0,
    statusReads: [] as string[],
  };
  const repo: PushRepo = {
    claim: (limit) => {
      log.claims.push(limit);
      f.claimHook?.();
      return Promise.resolve(f.batches.shift() ?? []);
    },
    finish: (id, attempts, ok, error, retryIn) => {
      log.finishes.push({ id, attempts, ok, error, retryIn });
      const r = f.finishResult(id);
      return r instanceof Error ? Promise.reject(r) : Promise.resolve(r);
    },
    failPermanently: (id, attempts, error) => {
      log.fails.push({ id, attempts, error });
      const r = f.failResult ? f.failResult(id) : true;
      return r instanceof Error ? Promise.reject(r) : Promise.resolve(r);
    },
    tokensFor: (u, a, marketingOnly) => {
      log.tokensFor.push([u, a, marketingOnly]);
      const t = f.tokens[u] ?? ['tok-' + u];
      return t instanceof Error ? Promise.reject(t) : Promise.resolve(t);
    },
    orderStatus: (oid) => {
      log.statusReads.push(oid);
      const st = oid in f.status ? f.status[oid] : 'nuovo';
      return st instanceof Error ? Promise.reject(st) : Promise.resolve(st);
    },
    deleteTokens: (t) => {
      log.deleted.push(t);
      f.onDelete?.();
      return f.deleteError ? Promise.reject(f.deleteError) : Promise.resolve();
    },
  };
  const fcm: FcmClient = {
    getAccessToken: () => Promise.resolve('x'),
    send: (m) => {
      log.sent.push(m);
      return Promise.resolve(f.outcomes(m));
    },
  };
  const env = (k: string) => ({ WEBHOOK_SECRET: SECRET, FIREBASE_SERVICE_ACCOUNT: SA } as Record<string, string>)[k];
  const deps: Deps = {
    env, repo,
    createFcm: (_sa: ServiceAccount) => { log.createFcm++; return fcm; },
    now: () => 0,
    ...depOver,
  };
  return { handler: createHandler(deps), log, f };
}
const call = (h: (r: Request) => Promise<Response>, headers: Record<string, string> = { 'x-webhook-secret': SECRET }) =>
  h(new Request('https://x.test/send-push', { method: 'POST', headers, body: '{}' }));

// ---- guardia ----
for (const [label, secret] of [['non impostato', undefined], ['vuoto', '']] as const) {
  for (const [hl, headers] of [['mancante', {}], ['vuoto', { 'x-webhook-secret': '' }], ['valorizzato', { 'x-webhook-secret': 'x' }]] as const) {
    Deno.test(`guardia: WEBHOOK_SECRET ${label}, header ${hl} -> 401, niente claim/fcm`, async () => {
      const s = setup({ batches: [[row('1')]] }, {
        env: (k) => (k === 'WEBHOOK_SECRET' ? secret : k === 'FIREBASE_SERVICE_ACCOUNT' ? SA : undefined),
      });
      const r = await call(s.handler, headers);
      assertEquals(r.status, 401);
      await r.body?.cancel();
      assertEquals(s.log.claims.length, 0);
      assertEquals(s.log.createFcm, 0);
      assertEquals(s.log.sent.length, 0);
    });
  }
}
Deno.test('guardia: segreto sbagliato -> 401; GET -> 405; nessun accesso a repo/fcm', async () => {
  const s = setup({ batches: [[row('1')]] });
  const r1 = await call(s.handler, { 'x-webhook-secret': 'nope' });
  assertEquals(r1.status, 401);
  await r1.body?.cancel();
  const r2 = await s.handler(new Request('https://x.test/', { method: 'GET', headers: { 'x-webhook-secret': SECRET } }));
  assertEquals(r2.status, 405);
  await r2.body?.cancel();
  assertEquals(s.log.claims.length + s.log.createFcm, 0);
});

// ---- configurazione ----
for (const [label, sa] of [['assente', undefined], ['vuoto', ''], ['non JSON', 'zzz'], ['incompleto', '{"client_email":"a"}']] as const) {
  Deno.test(`service account ${label} -> 500 server_misconfigured, nessun claim`, async () => {
    const s = setup({ batches: [[row('1')]] }, { env: (k) => (k === 'WEBHOOK_SECRET' ? SECRET : k === 'FIREBASE_SERVICE_ACCOUNT' ? sa : undefined) });
    const r = await call(s.handler);
    assertEquals(r.status, 500);
    assertEquals(await r.json(), { error: 'server_misconfigured' });
    assertEquals(s.log.claims.length, 0);
  });
}
Deno.test('claim che fallisce al primo giro -> 500 claim_failed senza dettagli', async () => {
  const h = createHandler({
    env: (k) => ({ WEBHOOK_SECRET: SECRET, FIREBASE_SERVICE_ACCOUNT: SA } as Record<string, string>)[k],
    repo: { claim: () => Promise.reject(new Error('db password=hunter2')), finish: () => Promise.resolve(true), failPermanently: () => Promise.resolve(true), tokensFor: () => Promise.resolve([]), deleteTokens: () => Promise.resolve(), orderStatus: () => Promise.resolve('nuovo') },
    createFcm: () => ({ getAccessToken: () => Promise.resolve(''), send: () => Promise.resolve({ kind: 'ok' }) }),
    now: () => 0,
  });
  const r = await call(h);
  assertEquals(r.status, 500);
  const t = await r.text();
  assertEquals(t.includes('hunter2'), false);
});

// ---- flusso ----
Deno.test('percorso felice: righe -> messaggi -> finish ok con il gettone attempts', async () => {
  const s = setup({ batches: [[row('1', { attempts: 1 }), row('2', { attempts: 3 })]] });
  const r = await call(s.handler);
  assertEquals(r.status, 200);
  assertEquals(await r.json(), { claimed: 2, sent: 2, retried: 0, failed: 0, leaseLost: 0, invalidTokens: 0 });
  assertEquals(s.log.claims, [25, 25]);
  assertEquals(s.log.sent.map((m) => m.token), ['tok-u-1', 'tok-u-2']);
  assertEquals(s.log.sent[0].notification.title, 'Nuovo ordine — Centro');
  assertEquals(s.log.tokensFor, [['u-1', 'staff', false], ['u-2', 'staff', false]]);
  assertEquals(s.log.finishes, [
    { id: '1', attempts: 1, ok: true, error: null, retryIn: 0 },
    { id: '2', attempts: 3, ok: true, error: null, retryIn: 0 },
  ]);
});
Deno.test('nessun token -> finish ok senza errore', async () => {
  const s = setup({ batches: [[row('1')]], tokens: { 'u-1': [] } });
  const r = await call(s.handler);
  assertEquals((await r.json()).sent, 1);
  assertEquals(s.log.sent.length, 0);
  assertEquals(s.log.finishes, [{ id: '1', attempts: 1, ok: true, error: null, retryIn: 0 }]);
});
Deno.test('user_id nullo -> finish ok, nessuna ricerca token', async () => {
  const s = setup({ batches: [[row('1', { user_id: null })]] });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.tokensFor.length, 0);
  assertEquals(s.log.finishes, [{ id: '1', attempts: 1, ok: true, error: null, retryIn: 0 }]);
});
Deno.test('kind sconosciuto -> errore definitivo con motivo (fail_outbox), niente invio né token', async () => {
  const s = setup({ batches: [[row('1', { kind: 'boh', attempts: 2 })]] });
  const body = await (await call(s.handler)).json();
  assertEquals(s.log.sent.length, 0);
  assertEquals(s.log.tokensFor.length, 0);
  assertEquals(s.log.finishes, []);
  assertEquals(s.log.fails, [{ id: '1', attempts: 2, error: 'permanent: unknown kind boh' }]);
  assertEquals([body.sent, body.failed, body.rejected], [0, 1, 1]);
});
Deno.test('app sbagliata o payload non valido -> errore definitivo con motivo', async () => {
  const s = setup({ batches: [[row('1', { app: 'customer' }), row('2', { kind: 'order_status', app: 'customer', payload: {} })]] });
  const body = await (await call(s.handler)).json();
  assertEquals(s.log.sent.length, 0);
  assertEquals(s.log.fails.map((f) => f.error), ['permanent: app customer not allowed for new_order', 'permanent: invalid payload']);
  assertEquals(body.rejected, 2);
});
Deno.test('errore definitivo: fail_outbox false (presa persa) -> leaseLost; se lancia due volte la riga resta presa', async () => {
  const s = setup({ batches: [[row('1', { kind: 'boh' }), row('2', { kind: 'boh' })]], failResult: (id) => (id === '1' ? false : new Error('x')) });
  const body = await (await call(s.handler)).json();
  assertEquals(s.log.fails.map((f) => f.id), ['1', '2', '2']);
  assertEquals([body.leaseLost, body.failed, body.rejected], [1, 0, undefined]);
});
Deno.test('stato senza notifica (order_status accettato) -> ancora finish ok senza invio (non è un errore)', async () => {
  const s = setup({ batches: [[row('1', { kind: 'order_status', app: 'customer', payload: { order_id: OID, status: 'accettato' } })]] });
  const body = await (await call(s.handler)).json();
  assertEquals(s.log.sent.length, 0);
  assertEquals(s.log.fails, []);
  assertEquals(s.log.finishes[0].ok, true);
  assertEquals(body.sent, 1);
});
Deno.test('campaign_promotion: solo i token con consenso marketing', async () => {
  const s = setup({ batches: [[row('1', { kind: 'campaign_promotion', app: 'customer', payload: { campaign_id: 'c1', title: 'T', body: 'B', image_url: null, deep_link: null } })]] });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.tokensFor, [['u-1', 'customer', true]]);
  assertEquals(s.log.sent.map((m) => m.android.notification.channel_id), ['promotions']);
});
Deno.test('campagne: l\'immagine passa solo con PROMO_IMAGES_BASE_URL configurata e coerente', async () => {
  const BASE = 'https://abc.supabase.co/storage/v1/object/public/promo-images';
  const img = `${BASE}/a.png`;
  const campRow = (id: string) => row(id, { kind: 'campaign_info', app: 'customer', payload: { campaign_id: 'c1', title: 'T', body: 'B', image_url: img, deep_link: null } });
  const envWith = (base?: string) => (k: string) => ({ WEBHOOK_SECRET: SECRET, FIREBASE_SERVICE_ACCOUNT: SA, ...(base === undefined ? {} : { PROMO_IMAGES_BASE_URL: base }) } as Record<string, string>)[k];
  const a = setup({ batches: [[campRow('1')]] }, { env: envWith(BASE) });
  await (await call(a.handler)).body?.cancel();
  assertEquals(a.log.sent.map((m) => m.notification.image), [img]);
  assertEquals(a.log.sent.map((m) => m.android.notification.channel_id), ['info']);
  const b = setup({ batches: [[campRow('1')]] }, { env: envWith(undefined) });
  await (await call(b.handler)).body?.cancel();
  assertEquals(b.log.sent.map((m) => m.notification.image), [undefined]);
  const c = setup({ batches: [[campRow('1')]] }, { env: envWith('https://altro.supabase.co/storage/v1/object/public/promo-images') });
  await (await call(c.handler)).body?.cancel();
  assertEquals(c.log.sent.map((m) => m.notification.image), [undefined]);
});
Deno.test('delivery_released: rider, nessun controllo di stato (avviso del rilascio)', async () => {
  const s = setup({ batches: [[row('1', { kind: 'delivery_released', app: 'rider', payload: { order_id: OID } })]] });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.tokensFor, [['u-1', 'rider', false]]);
  assertEquals(s.log.statusReads, []);
  assertEquals(s.log.sent.map((m) => m.notification.title), ['Consegna riassegnata']);
});
Deno.test('campaign_info e altri tipi: tutti i token dell\'app', async () => {
  const s = setup({ batches: [[
    row('1', { kind: 'campaign_info', app: 'customer', payload: { campaign_id: 'c1', title: 'T', body: 'B', image_url: null, deep_link: null } }),
    row('2', { kind: 'rider_near', app: 'customer', payload: { order_id: OID } }),
  ]] });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.tokensFor, [['u-1', 'customer', false], ['u-2', 'customer', false]]);
  assertEquals(s.log.statusReads, []);
});
Deno.test('più token: successo parziale -> ok e token non validi cancellati', async () => {
  const s = setup({
    batches: [[row('1')]],
    tokens: { 'u-1': ['good', 'dead', 'good2', 'dead2'] },
    outcomes: (m) => (m.token.startsWith('dead') ? { kind: 'invalid_token' } : { kind: 'ok' }),
  });
  const r = await call(s.handler);
  assertEquals(await r.json(), { claimed: 1, sent: 1, retried: 0, failed: 0, leaseLost: 0, invalidTokens: 2 });
  assertEquals(s.log.deleted, [['dead', 'dead2']]);
  assertEquals(s.log.finishes[0].ok, true);
});
Deno.test('token non valido cancellato anche se gli altri sono in errore transitorio', async () => {
  const s = setup({
    batches: [[row('1')]], tokens: { 'u-1': ['a', 'dead'] },
    outcomes: (m) => (m.token === 'dead' ? { kind: 'invalid_token' } : { kind: 'retry' }),
  });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.deleted, [['dead']]);
  assertEquals(s.log.finishes[0].ok, false);
});
Deno.test('tutti i token non validi -> cancellati, riga chiusa ok (niente da consegnare)', async () => {
  const s = setup({ batches: [[row('1')]], tokens: { 'u-1': ['d1', 'd2'] }, outcomes: () => ({ kind: 'invalid_token' }) });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.deleted, [['d1', 'd2']]);
  assertEquals(s.log.finishes[0].ok, true);
});
Deno.test('token duplicati inviati una volta sola', async () => {
  const s = setup({ batches: [[row('1')]], tokens: { 'u-1': ['a', 'a'] } });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.sent.length, 1);
});

// ---- ritenti ----
for (const [attempts, expected] of [[1, 30], [2, 60], [3, 120], [4, 240], [5, 480], [6, 900], [7, 900], [40, 900], [2000, 900]] as const) {
  Deno.test(`transitorio: attempts ${attempts} -> ${expected} s`, async () => {
    const s = setup({ batches: [[row('1', { attempts })]], outcomes: () => ({ kind: 'retry' }) });
    const r = await call(s.handler);
    assertEquals(await r.json(), { claimed: 1, sent: 0, retried: 1, failed: 0, leaseLost: 0, invalidTokens: 0 });
    const f = s.log.finishes[0];
    assertEquals(f.ok, false);
    assertEquals(f.retryIn, expected);
    assertEquals(f.attempts, attempts);
    assert(f.error!.startsWith('transient: '));
    assert(f.error!.length <= 200);
  });
}
Deno.test('auth e retry sono entrambi transitori', async () => {
  const s = setup({ batches: [[row('1')]], tokens: { 'u-1': ['a', 'b'] }, outcomes: (m) => (m.token === 'a' ? { kind: 'auth' } : { kind: 'retry' }) });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.finishes[0].ok, false);
  assertEquals(s.log.finishes[0].retryIn, 30);
});
Deno.test('afterSeconds maggiore del backoff è rispettato; minore no', async () => {
  const s1 = setup({ batches: [[row('1', { attempts: 1 })]], outcomes: () => ({ kind: 'retry', afterSeconds: 300 }) });
  await (await call(s1.handler)).body?.cancel();
  assertEquals(s1.log.finishes[0].retryIn, 300);
  const s2 = setup({ batches: [[row('1', { attempts: 3 })]], outcomes: () => ({ kind: 'retry', afterSeconds: 10 }) });
  await (await call(s2.handler)).body?.cancel();
  assertEquals(s2.log.finishes[0].retryIn, 120);
});
Deno.test('solo errori definitivi -> finish false, 3600 s, contati come failed', async () => {
  const s = setup({ batches: [[row('1', { attempts: 2 })]], outcomes: () => ({ kind: 'fail', detail: 'HTTP 400' }) });
  const r = await call(s.handler);
  assertEquals((await r.json()).failed, 1);
  const f = s.log.finishes[0];
  assertEquals([f.ok, f.retryIn, f.attempts], [false, 3600, 2]);
  assert(f.error && !f.error.startsWith('transient'));
});
Deno.test('mix fail + retry (nessun ok) -> transitorio', async () => {
  const s = setup({ batches: [[row('1')]], tokens: { 'u-1': ['a', 'b'] }, outcomes: (m) => (m.token === 'a' ? { kind: 'fail' } : { kind: 'retry' }) });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.finishes[0].retryIn, 30);
});
Deno.test('fail + ok -> ok', async () => {
  const s = setup({ batches: [[row('1')]], tokens: { 'u-1': ['a', 'b'] }, outcomes: (m) => (m.token === 'a' ? { kind: 'fail' } : { kind: 'ok' }) });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.finishes[0].ok, true);
});
Deno.test('retry + ok -> ok (nessun reinvio)', async () => {
  const s = setup({ batches: [[row('1')]], tokens: { 'u-1': ['a', 'b'] }, outcomes: (m) => (m.token === 'a' ? { kind: 'retry' } : { kind: 'ok' }) });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.finishes[0].ok, true);
});
Deno.test('presa persa (finish false): contata, non ritentata', async () => {
  const s = setup({ batches: [[row('1'), row('2')]], finishResult: (id) => id !== '1' });
  const r = await call(s.handler);
  assertEquals(await r.json(), { claimed: 2, sent: 1, retried: 0, failed: 0, leaseLost: 1, invalidTokens: 0 });
  assertEquals(s.log.finishes.filter((f) => f.id === '1').length, 1);
});
Deno.test('una riga che lancia non ferma le altre: finish con ritento', async () => {
  const s = setup({ batches: [[row('1', { attempts: 2 }), row('2')]], tokens: { 'u-1': new Error('db down token=SECRET') } });
  const r = await call(s.handler);
  assertEquals(await r.json(), { claimed: 2, sent: 1, retried: 1, failed: 0, leaseLost: 0, invalidTokens: 0 });
  assertEquals(s.log.finishes.length, 2);
  const f = s.log.finishes[0];
  assertEquals([f.id, f.ok, f.attempts, f.retryIn], ['1', false, 2, 60]);
  assert(f.error!.startsWith('transient: '));
  assertEquals(f.error!.includes('SECRET'), false);
  assertEquals(s.log.finishes[1].ok, true);
});
Deno.test('se anche finish lancia, il giro continua', async () => {
  const s = setup({ batches: [[row('1'), row('2')]], finishResult: (id) => (id === '1' ? new Error('x') : true) });
  const r = await call(s.handler);
  assertEquals(r.status, 200);
  // riga 1: finish ok (lancia) + stesso finish ok riprovato una volta (lancia): niente conversione in ritento; riga 2: ok
  assertEquals(s.log.finishes.map((f) => [f.id, f.ok]), [['1', true], ['1', true], ['2', true]]);
});

// ---- batch e budget ----
Deno.test('ciclo di claim fino al batch vuoto', async () => {
  const s = setup({ batches: [[row('1')], [row('2')], [row('3')], []] });
  const r = await call(s.handler);
  assertEquals((await r.json()).claimed, 3);
  assertEquals(s.log.claims.length, 4);
});
Deno.test('budget di tempo: si ferma anche se i batch non finiscono', async () => {
  let t = 0;
  const batches = Array.from({ length: 10 }, (_, i) => [row(`r${i}`)]);
  const s = setup({ batches, claimHook: () => { t += 15_000; } }, { now: () => t });
  const r = await call(s.handler);
  assertEquals(s.log.claims.length, 2); // t=0 -> claim (15s), 15s<20s -> claim (30s), 30s>=20s -> stop
  assertEquals((await r.json()).claimed, 2);
});
Deno.test('budget configurabile', async () => {
  let t = 0;
  const s = setup({ batches: Array.from({ length: 10 }, (_, i) => [row(`r${i}`)]), claimHook: () => { t += 1000; } }, { now: () => t, budgetMs: 3000 });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.claims.length, 3);
});

// ---- segreti ----
Deno.test('nessun segreto, token o testo di messaggio nei log o nella risposta', async () => {
  const logged: string[] = [];
  const orig = { log: console.log, warn: console.warn, error: console.error, info: console.info, debug: console.debug };
  for (const k of Object.keys(orig) as Array<keyof typeof orig>) console[k] = (...a: unknown[]) => void logged.push(a.map(String).join(' '));
  let body = '';
  try {
    const s = setup({
      batches: [[row('1'), row('2', { attempts: 2 }), row('3')]],
      tokens: { 'u-1': ['TOKEN-A'], 'u-2': ['TOKEN-B'], 'u-3': new Error('boom TOKEN-C') },
      outcomes: (m) => (m.token === 'TOKEN-A' ? { kind: 'invalid_token' } : { kind: 'retry', detail: 'HTTP 503' }),
    });
    const r = await call(s.handler);
    body = await r.text();
    for (const f of s.log.finishes) {
      for (const secret of ['TOKEN-A', 'TOKEN-B', 'TOKEN-C', SECRET, 'PRIVATE-KEY-MATERIAL']) assertEquals((f.error ?? '').includes(secret), false);
    }
  } finally {
    Object.assign(console, orig);
  }
  const all = logged.join('\n') + body;
  for (const secret of ['TOKEN-A', 'TOKEN-B', 'TOKEN-C', SECRET, 'PRIVATE-KEY-MATERIAL', 'Nuovo ordine', 'Centro']) {
    assertEquals(all.includes(secret), false, secret);
  }
});

// ---- fix round 1 ----
Deno.test('deleteTokens che lancia dopo un invio riuscito: finish ok, nessun reinvio, conteggi corretti', async () => {
  const s = setup({
    batches: [[row('1')]], tokens: { 'u-1': ['good', 'dead'] }, deleteError: new Error('db down'),
    outcomes: (m) => (m.token === 'dead' ? { kind: 'invalid_token' } : { kind: 'ok' }),
  });
  const r = await call(s.handler);
  assertEquals(r.status, 200);
  const body = await r.json();
  assertEquals([body.claimed, body.sent, body.retried, body.invalidTokens], [1, 1, 0, 1]);
  assertEquals(body.tokenDeleteFailures, 1);
  assertEquals(s.log.finishes, [{ id: '1', attempts: 1, ok: true, error: null, retryIn: 0 }]);
  assertEquals(s.log.sent.length, 2, 'nessun secondo giro di invii');
});
Deno.test('deleteTokens che lancia con soli esiti transitori: ritento come prima', async () => {
  const s = setup({
    batches: [[row('1', { attempts: 2 })]], tokens: { 'u-1': ['a', 'dead'] }, deleteError: new Error('db down'),
    outcomes: (m) => (m.token === 'dead' ? { kind: 'invalid_token' } : { kind: 'retry' }),
  });
  const body = await (await call(s.handler)).json();
  assertEquals([body.sent, body.retried], [0, 1]);
  assertEquals([s.log.finishes[0].ok, s.log.finishes[0].retryIn], [false, 60]);
});
Deno.test('budget per riga: si ferma a metà batch, le righe non inviate non vengono chiuse né contate come fallite', async () => {
  let t = 0;
  const s = setup({
    batches: [[row('1'), row('2'), row('3'), row('4')], [row('5')]],
    outcomes: () => { t += 15_000; return { kind: 'ok' }; },
  }, { now: () => t });
  const r = await call(s.handler);
  const body = await r.json();
  assertEquals(s.log.finishes.map((f) => f.id), ['1', '2']); // 0s e 15s < 20s; a 30s stop
  assertEquals(s.log.claims.length, 1, 'non si reclama più dopo il budget');
  assertEquals([body.sent, body.retried, body.failed, body.leaseLost], [2, 0, 0, 0]);
  assertEquals(body.claimed, 4);
});
Deno.test('finish ok fallisce una volta: stesso finish ok riprovato e contato come inviato', async () => {
  let n = 0;
  const s = setup({ batches: [[row('1')]], finishResult: () => (++n === 1 ? new Error('blip') : true) });
  const body = await (await call(s.handler)).json();
  assertEquals(s.log.finishes.map((f) => f.ok), [true, true]);
  assertEquals([body.sent, body.retried], [1, 0]);
});

// ---- §13 A: avvisi staff obsoleti ----
const T0 = Date.UTC(2026, 0, 1, 12, 0, 0);
const ago = (min: number) => new Date(T0 - min * 60_000).toISOString();
for (const kind of ['new_order', 'order_unseen']) {
  for (const st of ['accettato', 'annullato', 'consegnato', null]) {
    Deno.test(`obsoleto: ${kind}, ordine ${st ?? 'inesistente'} -> nessun invio, finish ok, contato come saltato`, async () => {
      const s = setup({ batches: [[row('1', { kind, created_at: ago(1) })]], status: { [OID]: st } }, { now: () => T0 });
      const body = await (await call(s.handler)).json();
      assertEquals(s.log.sent.length, 0);
      assertEquals(s.log.tokensFor.length, 0);
      assertEquals(s.log.finishes, [{ id: '1', attempts: 1, ok: true, error: null, retryIn: 0 }]);
      assertEquals([body.sent, body.skipped, body.retried, body.failed], [0, 1, 0, 0]);
    });
  }
  Deno.test(`${kind}: ordine nuovo e riga fresca -> inviato`, async () => {
    const s = setup({ batches: [[row('1', { kind, created_at: ago(9) })]] }, { now: () => T0 });
    const body = await (await call(s.handler)).json();
    assertEquals(s.log.sent.length, 1);
    assertEquals(s.log.statusReads, [OID]);
    assertEquals([body.sent, body.skipped], [1, undefined]);
  });
  Deno.test(`${kind}: riga più vecchia di 10 minuti -> chiusa come saltata, mai ritentata, nessuna lettura`, async () => {
    const s = setup({ batches: [[row('1', { kind, created_at: ago(11) })]] }, { now: () => T0 });
    const body = await (await call(s.handler)).json();
    assertEquals(s.log.sent.length, 0);
    assertEquals(s.log.statusReads.length, 0);
    assertEquals(s.log.finishes, [{ id: '1', attempts: 1, ok: true, error: null, retryIn: 0 }]);
    assertEquals(body.skipped, 1);
  });
  Deno.test(`${kind}: errore nella lettura dello stato -> ritento, nessun invio, nessuna perdita`, async () => {
    const s = setup({ batches: [[row('1', { kind, attempts: 2, created_at: ago(1) })]], status: { [OID]: new Error('db down') } }, { now: () => T0 });
    const body = await (await call(s.handler)).json();
    assertEquals(s.log.sent.length, 0);
    assertEquals([s.log.finishes[0].ok, s.log.finishes[0].retryIn], [false, 60]);
    assertEquals([body.retried, body.skipped], [1, undefined]);
  });
}
// delivery_available: obsoleto se l'ordine non è più 'pronto' (preso, annullato) o se la riga ha oltre 10 minuti
const avail = (over: Partial<OutboxRow> = {}) => row('1', { kind: 'delivery_available', app: 'rider', payload: { order_id: OID, location_id: 'l1' }, ...over });
for (const st of ['in_consegna', 'annullato', 'completato', null]) {
  Deno.test(`delivery_available: ordine ${st ?? 'inesistente'} -> saltato, nessun invio`, async () => {
    const s = setup({ batches: [[avail({ created_at: ago(1) })]], status: { [OID]: st } }, { now: () => T0 });
    const body = await (await call(s.handler)).json();
    assertEquals(s.log.sent.length, 0);
    assertEquals([body.sent, body.skipped], [0, 1]);
  });
}
Deno.test('delivery_available: ordine pronto e riga fresca -> inviato ai token rider', async () => {
  const s = setup({ batches: [[avail({ created_at: ago(9) })]], status: { [OID]: 'pronto' } }, { now: () => T0 });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.statusReads, [OID]);
  assertEquals(s.log.tokensFor, [['u-1', 'rider', false]]);
  assertEquals(s.log.sent.map((m) => m.notification.title), ['Nuova consegna disponibile']);
});
Deno.test('delivery_available: oltre 10 minuti -> saltato senza lettura', async () => {
  const s = setup({ batches: [[avail({ created_at: ago(11) })]], status: { [OID]: 'pronto' } }, { now: () => T0 });
  const body = await (await call(s.handler)).json();
  assertEquals([s.log.statusReads.length, s.log.sent.length, body.skipped], [0, 0, 1]);
});
// delivery_waiting (Fase 3): obsoleto se l'ordine non è più 'pronto' o se la riga ha più di 2 minuti
// (un rinvio vecchio non serve: ne arriva un altro entro 45 s)
const waiting = (over: Partial<OutboxRow> = {}) =>
  row('1', { kind: 'delivery_waiting', app: 'rider', payload: { order_id: OID, location_id: 'l1', minutes_waiting: 2 }, ...over });
for (const st of ['in_consegna', 'annullato', 'completato', 'accettato', null]) {
  Deno.test(`delivery_waiting: ordine ${st ?? 'inesistente'} -> saltato, nessun invio`, async () => {
    const s = setup({ batches: [[waiting({ created_at: ago(1) })]], status: { [OID]: st } }, { now: () => T0 });
    const body = await (await call(s.handler)).json();
    assertEquals([s.log.sent.length, s.log.tokensFor.length], [0, 0]);
    assertEquals(s.log.finishes, [{ id: '1', attempts: 1, ok: true, error: null, retryIn: 0 }]);
    assertEquals([body.sent, body.skipped], [0, 1]);
  });
}
Deno.test('delivery_waiting: ordine pronto, riga di 2 minuti esatti -> inviata ai token rider con la sirena', async () => {
  const s = setup({ batches: [[waiting({ created_at: ago(2) })]], status: { [OID]: 'pronto' } }, { now: () => T0 });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.statusReads, [OID]);
  assertEquals(s.log.tokensFor, [['u-1', 'rider', false]]);
  assertEquals(s.log.sent.map((m) => [m.notification.title, m.android.notification.channel_id, m.android.notification.sound]),
    [['Consegna ancora libera', 'new_deliveries_v1', 'new_delivery_alarm_v1']]);
});
Deno.test('delivery_waiting: riga di oltre 2 minuti -> saltata senza lettura né invio', async () => {
  const s = setup({ batches: [[waiting({ created_at: new Date(T0 - 2 * 60_000 - 1).toISOString() })]], status: { [OID]: 'pronto' } }, { now: () => T0 });
  const body = await (await call(s.handler)).json();
  assertEquals([s.log.statusReads.length, s.log.sent.length, body.skipped], [0, 0, 1]);
});
Deno.test('delivery_waiting: errore nella lettura dello stato -> ritento', async () => {
  const s = setup({ batches: [[waiting({ attempts: 2, created_at: ago(1) })]], status: { [OID]: new Error('db down') } }, { now: () => T0 });
  const body = await (await call(s.handler)).json();
  assertEquals([s.log.sent.length, body.retried], [0, 1]);
});
Deno.test('delivery_waiting con app diversa da rider -> fallita subito (tipo ammesso solo per i rider)', async () => {
  const s = setup({ batches: [[waiting({ app: 'customer', created_at: ago(1) })]], status: { [OID]: 'pronto' } }, { now: () => T0 });
  const body = await (await call(s.handler)).json();
  assertEquals([s.log.sent.length, s.log.fails.length, body.rejected], [0, 1, 1]);
  assertEquals(s.log.fails[0].error, 'permanent: app customer not allowed for delivery_waiting');
});
Deno.test('delivery_available resta con la soglia di 10 minuti (non quella di 2 dei rinvii)', async () => {
  const s = setup({ batches: [[avail({ created_at: ago(5) })]], status: { [OID]: 'pronto' } }, { now: () => T0 });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.sent.length, 1);
});
Deno.test('delivery_cancelled: nessun controllo di stato (l\'ordine è annullato per definizione)', async () => {
  const s = setup({ batches: [[row('1', { kind: 'delivery_cancelled', app: 'rider', created_at: ago(60), payload: { order_id: OID } })]], status: { [OID]: 'annullato' } }, { now: () => T0 });
  await (await call(s.handler)).body?.cancel();
  assertEquals([s.log.statusReads.length, s.log.sent.length], [0, 1]);
});
Deno.test('riga staff esattamente a 10 minuti -> ancora inviata (soglia: oltre 10 minuti)', async () => {
  const s = setup({ batches: [[row('1', { created_at: ago(10) })]] }, { now: () => T0 });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.sent.length, 1);
});
Deno.test('altri tipi (non staff-alert): nessuna lettura dello stato e nessun controllo dell\'età', async () => {
  const s = setup({ batches: [[row('1', { kind: 'order_status', app: 'customer', created_at: ago(60), payload: { order_id: OID, status: 'accettato' } })]] }, { now: () => T0 });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.statusReads.length, 0);
});

// ---- §13 B: interruttore di sicurezza sui token ----
const manyTokens = (u: string, ...t: string[]) => ({ [u]: t });
const deadOrOk = (m: FcmMessage) => (m.token.startsWith('d') ? { kind: 'invalid_token' as const } : { kind: 'ok' as const });
Deno.test('breaker: 3 tentativi tutti non validi (sotto la soglia di 4) -> cancella, riga ok', async () => {
  const s = setup({ batches: [[row('1')]], tokens: manyTokens('u-1', 'd1', 'd2', 'd3'), outcomes: () => ({ kind: 'invalid_token' }) });
  const body = await (await call(s.handler)).json();
  assertEquals(s.log.deleted, [['d1', 'd2', 'd3']]);
  assertEquals(s.log.finishes[0].ok, true);
  assertEquals(body.circuitOpen, undefined);
});
Deno.test('breaker: esattamente 50% con 4 tentativi -> cancella (soglia: oltre il 50%)', async () => {
  const s = setup({ batches: [[row('1')]], tokens: manyTokens('u-1', 'g1', 'g2', 'd1', 'd2'), outcomes: deadOrOk2 });
  const body = await (await call(s.handler)).json();
  assertEquals(s.log.deleted, [['d1', 'd2']]);
  assertEquals(body.circuitOpen, undefined);
});
function deadOrOk2(m: FcmMessage): SendOutcome { return deadOrOk(m); }
Deno.test('breaker: 4 tentativi e 75% non validi -> nulla cancellato; riga con un ok resta ok', async () => {
  const s = setup({ batches: [[row('1')]], tokens: manyTokens('u-1', 'g1', 'd1', 'd2', 'd3'), outcomes: deadOrOk2 });
  const body = await (await call(s.handler)).json();
  assertEquals(s.log.deleted, []);
  assertEquals(s.log.finishes, [{ id: '1', attempts: 1, ok: true, error: null, retryIn: 0 }]);
  assertEquals([body.circuitOpen, body.tokensAttempted, body.invalidTokens, body.sent], [true, 4, 3, 1]);
});
Deno.test('breaker: righe con soli token non validi -> finish(false, circuit open, 300); mix con ok resta ok', async () => {
  const s = setup({
    batches: [[row('1'), row('2', { attempts: 2 }), row('3')]],
    tokens: { 'u-1': ['g1', 'd0'], 'u-2': ['d1', 'd2'], 'u-3': ['d3', 'd4'] }, outcomes: deadOrOk2,
  });
  const body = await (await call(s.handler)).json();
  assertEquals(s.log.deleted, []);
  const byId = Object.fromEntries(s.log.finishes.map((f) => [f.id, f]));
  assertEquals([byId['1'].ok], [true]);
  for (const id of ['2', '3']) assertEquals([byId[id].ok, byId[id].error, byId[id].retryIn], [false, 'circuit open', 300]);
  assertEquals(byId['2'].attempts, 2);
  assertEquals([body.circuitOpen, body.sent, body.retried, body.tokensAttempted, body.invalidTokens], [true, 1, 2, 6, 5]);
});
Deno.test('breaker: il conteggio è sull\'intero lotto (più righe), non per riga', async () => {
  // ogni riga da sola: 1 su 2 non valido (50%); insieme 4 tentativi, 3 non validi?  r1: g,d  r2: d,d -> 3/4
  const s = setup({ batches: [[row('1'), row('2')]], tokens: { 'u-1': ['g1', 'd1'], 'u-2': ['d2', 'd3'] }, outcomes: deadOrOk2 });
  const body = await (await call(s.handler)).json();
  assertEquals(s.log.deleted, []);
  assertEquals(body.circuitOpen, true);
  assertEquals(s.log.finishes.find((f) => f.id === '2')!.error, 'circuit open');
});
Deno.test('breaker: il lotto successivo è valutato da solo (interruttore per lotto)', async () => {
  const s = setup({
    batches: [[row('1')], [row('2')], []],
    tokens: { 'u-1': ['d1', 'd2', 'd3', 'd4'], 'u-2': ['g1', 'd5'] }, outcomes: deadOrOk2,
  });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.deleted, [['d5']]);
});
Deno.test('breaker chiuso: una sola cancellazione per lotto, dopo che tutte le righe sono state elaborate', async () => {
  const order: string[] = [];
  const s = setup({
    batches: [[row('1'), row('2')]], tokens: { 'u-1': ['g1', 'd1'], 'u-2': ['g2', 'd2'] }, outcomes: deadOrOk2,
    finishResult: () => { order.push('finish'); return true; },
    onDelete: () => order.push('delete'),
  });
  await (await call(s.handler)).body?.cancel();
  assertEquals(s.log.deleted, [['d1', 'd2']]);
  assertEquals(order, ['finish', 'finish', 'delete']);
});
Deno.test('breaker chiuso, delete che lancia: l\'esito delle righe non cambia (solo tokenDeleteFailures)', async () => {
  const s = setup({
    batches: [[row('1'), row('2')]], tokens: { 'u-1': ['g1', 'd1'], 'u-2': ['d2', 'd3'] }, deleteError: new Error('db down'),
    outcomes: (m) => (m.token === 'd3' ? { kind: 'ok' } : deadOrOk(m)),
  });
  // 4 tentativi, 2 non validi (50%) -> cancella; il delete lancia
  const body = await (await call(s.handler)).json();
  assertEquals(s.log.finishes.map((f) => f.ok), [true, true]);
  assertEquals(body.tokenDeleteFailures, 1);
  assertEquals(body.sent, 2);
});
Deno.test('SENDER_ID_MISMATCH (classe fail) non cancella mai, nemmeno in massa', async () => {
  const s = setup({ batches: [[row('1')]], tokens: manyTokens('u-1', 'a', 'b', 'c', 'd'), outcomes: () => ({ kind: 'fail', detail: 'HTTP 403 SENDER_ID_MISMATCH' }) });
  const body = await (await call(s.handler)).json();
  assertEquals(s.log.deleted, []);
  assertEquals([body.failed, body.circuitOpen], [1, undefined]);
});

// ---- §14.2: avviso nei log quando l'interruttore scatta (solo conteggi, mai token) ----
function captureWarn(): { warns: string[]; others: string[]; restore: () => void } {
  const warns: string[] = [];
  const others: string[] = [];
  const orig = { log: console.log, warn: console.warn, error: console.error, info: console.info, debug: console.debug };
  console.warn = (...a: unknown[]) => void warns.push(a.map(String).join(' '));
  for (const k of ['log', 'error', 'info', 'debug'] as const) console[k] = (...a: unknown[]) => void others.push(a.map(String).join(' '));
  return { warns, others, restore: () => Object.assign(console, orig) };
}
Deno.test('breaker scattato: un console.warn con i soli conteggi, nessun token', async () => {
  const c = captureWarn();
  try {
    const s = setup({ batches: [[row('1')]], tokens: manyTokens('u-1', 'g1-SECRET', 'd1-SECRET', 'd2-SECRET', 'd3-SECRET'), outcomes: deadOrOk2 });
    await (await call(s.handler)).body?.cancel();
  } finally {
    c.restore();
  }
  assertEquals(c.warns.length, 1);
  assert(c.warns[0].includes('send-push: circuit breaker open'), c.warns[0]);
  assert(c.warns[0].includes('invalid=3') && c.warns[0].includes('attempted=4'), c.warns[0]);
  assertEquals(c.warns[0].includes('SECRET'), false);
  assertEquals(c.others, []);
});
Deno.test('breaker non scattato: nessun console.warn', async () => {
  const c = captureWarn();
  try {
    const s = setup({ batches: [[row('1')]], tokens: manyTokens('u-1', 'g1', 'g2', 'd1', 'd2'), outcomes: deadOrOk2 });
    await (await call(s.handler)).body?.cancel();
  } finally {
    c.restore();
  }
  assertEquals(c.warns, []);
});
