import { assert, assertEquals, assertRejects, assertStringIncludes } from 'jsr:@std/assert@1';
import { createFcmClient, type FcmMessage, loadServiceAccount } from './fcm.ts';
import { makeServiceAccount } from './test_util.ts';

const b64uDecode = (s: string) => {
  const p = s.replace(/-/g, '+').replace(/_/g, '/') + '='.repeat((4 - (s.length % 4)) % 4);
  return Uint8Array.from(atob(p), (c) => c.charCodeAt(0));
};
const dec = new TextDecoder();
const parseJwtPart = (s: string) => JSON.parse(dec.decode(b64uDecode(s)));

type Call = { url: string; init: RequestInit };
const tokenResponse = (token = 'ya29.test-access', expiresIn = 3600) =>
  new Response(JSON.stringify({ access_token: token, expires_in: expiresIn, token_type: 'Bearer' }), { status: 200 });
const errBody = (code: number, status: string, extra: Record<string, unknown> = {}) =>
  new Response(JSON.stringify({ error: { code, status, message: 'm', ...extra } }), { status: code });

/** fetch finto: l'endpoint del token risponde con tokenResponse, FCM con la coda di risposte. */
type Reply = Response | Error | 'hang' | Promise<Response>;
/** 'hang': non risponde finché la richiesta non viene annullata (senza signal, dopo 1 s risponde 200: il test fallisce). */
const hang = (init?: RequestInit) =>
  new Promise<Response>((resolve, reject) => {
    const t = setTimeout(() => resolve(new Response('{}', { status: 200 })), 1000);
    init?.signal?.addEventListener('abort', () => {
      clearTimeout(t);
      reject(new DOMException('aborted', 'TimeoutError'));
    });
  });
const settle = (r: Reply, init?: RequestInit) => r === 'hang' ? hang(init) : r instanceof Promise ? r : r instanceof Error ? Promise.reject(r) : Promise.resolve(r);
function fakeFetch(fcmReplies: Reply[], tokenReplies?: Reply[]) {
  const calls: Call[] = [];
  const fn = (input: string | URL | Request, init?: RequestInit) => {
    const url = String(input);
    calls.push({ url, init: init ?? {} });
    if (url === 'https://oauth2.googleapis.com/token') return settle(tokenReplies?.shift() ?? tokenResponse(), init);
    return settle(fcmReplies.shift() ?? new Response('{}', { status: 200 }), init);
  };
  return { fn: fn as typeof fetch, calls, tokenCalls: () => calls.filter((c) => c.url.includes('oauth2')), fcmCalls: () => calls.filter((c) => c.url.includes('fcm.googleapis')) };
}

const msg: FcmMessage = {
  token: 'tok-1',
  notification: { title: 't', body: 'b' },
  data: { kind: 'x' },
  android: { priority: 'HIGH', ttl: '600s', notification: { channel_id: 'c' } },
};

Deno.test('loadServiceAccount: valido', () => {
  const sa = loadServiceAccount(JSON.stringify({ client_email: 'a@b', private_key: 'k', project_id: 'p', extra: 1 }));
  assertEquals(sa.project_id, 'p');
});
for (const [label, raw] of [
  ['assente', undefined],
  ['vuoto', ''],
  ['non JSON', 'not json SECRETVALUE'],
  ['senza private_key', JSON.stringify({ client_email: 'a', project_id: 'p' })],
  ['senza client_email', JSON.stringify({ private_key: 'SECRETKEY', project_id: 'p' })],
  ['senza project_id', JSON.stringify({ client_email: 'a', private_key: 'SECRETKEY' })],
  ['campo non stringa', JSON.stringify({ client_email: 'a', private_key: 5, project_id: 'p' })],
] as const) {
  Deno.test(`loadServiceAccount: ${label} -> errore senza chiave`, () => {
    let msgText = '';
    try {
      loadServiceAccount(raw);
    } catch (e) {
      msgText = (e as Error).message;
    }
    assert(msgText.length > 0, 'deve lanciare');
    assertEquals(msgText.includes('SECRETKEY'), false);
    assertEquals(msgText.includes('SECRETVALUE'), false);
  });
}

Deno.test('getAccessToken: JWT RS256 firmato correttamente, claims e body form-encoded', async () => {
  const { serviceAccount, publicKey } = await makeServiceAccount();
  const f = fakeFetch([]);
  const nowMs = 1_800_000_000_000;
  const c = createFcmClient({ serviceAccount, fetchFn: f.fn, now: () => nowMs });
  const token = await c.getAccessToken();
  assertEquals(token, 'ya29.test-access');
  const [call] = f.tokenCalls();
  assertEquals(call.init.method, 'POST');
  const headers = new Headers(call.init.headers);
  assertStringIncludes(headers.get('content-type') ?? '', 'application/x-www-form-urlencoded');
  const form = new URLSearchParams(String(call.init.body));
  assertEquals(form.get('grant_type'), 'urn:ietf:params:oauth:grant-type:jwt-bearer');
  const jwt = form.get('assertion')!;
  const [h, p, s] = jwt.split('.');
  assertEquals(parseJwtPart(h), { alg: 'RS256', typ: 'JWT' });
  assertEquals(parseJwtPart(p), {
    iss: serviceAccount.client_email,
    scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: 'https://oauth2.googleapis.com/token',
    iat: 1_800_000_000,
    exp: 1_800_003_600,
  });
  assert(/^[A-Za-z0-9_-]+$/.test(jwt.replaceAll('.', '')), 'base64url senza padding');
  const ok = await crypto.subtle.verify('RSASSA-PKCS1-v1_5', publicKey, b64uDecode(s), new TextEncoder().encode(`${h}.${p}`));
  assert(ok, 'firma verificabile con la chiave pubblica');
  // una firma su un contenuto alterato non deve verificare
  const bad = await crypto.subtle.verify('RSASSA-PKCS1-v1_5', publicKey, b64uDecode(s), new TextEncoder().encode(`${h}.${p}x`));
  assertEquals(bad, false);
});

Deno.test('getAccessToken: cache, rinnovo a 60 s dalla scadenza', async () => {
  const { serviceAccount } = await makeServiceAccount();
  const f = fakeFetch([], [tokenResponse('A', 3600), tokenResponse('B', 3600)]);
  let nowMs = 1_800_000_000_000;
  const c = createFcmClient({ serviceAccount, fetchFn: f.fn, now: () => nowMs });
  assertEquals(await c.getAccessToken(), 'A');
  nowMs += 3_000_000; // 3000 s: ancora valido
  assertEquals(await c.getAccessToken(), 'A');
  assertEquals(f.tokenCalls().length, 1);
  nowMs = 1_800_000_000_000 + (3600 - 60) * 1000 - 1; // 1 ms prima della soglia
  assertEquals(await c.getAccessToken(), 'A');
  assertEquals(f.tokenCalls().length, 1);
  nowMs = 1_800_000_000_000 + (3600 - 60) * 1000; // alla soglia: rinnova
  assertEquals(await c.getAccessToken(), 'B');
  assertEquals(f.tokenCalls().length, 2);
});

Deno.test('getAccessToken: errore dell endpoint -> lancia senza dati sensibili', async () => {
  const { serviceAccount } = await makeServiceAccount();
  const f = fakeFetch([], [new Response('{"error":"invalid_grant","secret":"LEAK"}', { status: 400 })]);
  const c = createFcmClient({ serviceAccount, fetchFn: f.fn, now: () => 0 });
  const e = await assertRejects(() => c.getAccessToken());
  assertEquals((e as Error).message.includes('LEAK'), false);
});

Deno.test('send: richiesta (url, metodo, header, corpo)', async () => {
  const { serviceAccount } = await makeServiceAccount();
  const f = fakeFetch([new Response('{"name":"projects/p/messages/1"}', { status: 200 })]);
  const c = createFcmClient({ serviceAccount, fetchFn: f.fn, now: () => 1_800_000_000_000 });
  assertEquals(await c.send(msg), { kind: 'ok' });
  const [call] = f.fcmCalls();
  assertEquals(call.url, 'https://fcm.googleapis.com/v1/projects/proj-test/messages:send');
  assertEquals(call.init.method, 'POST');
  const h = new Headers(call.init.headers);
  assertEquals(h.get('authorization'), 'Bearer ya29.test-access');
  assertStringIncludes(h.get('content-type') ?? '', 'application/json');
  assertEquals(JSON.parse(String(call.init.body)), { message: msg });
});

type Expect = { kind: string; afterSeconds?: number };
const table: Array<[string, () => Response | Error, Expect]> = [
  ['404', () => errBody(404, 'NOT_FOUND'), { kind: 'invalid_token' }],
  ['UNREGISTERED (404 con details)', () => errBody(404, 'NOT_FOUND', { details: [{ '@type': 'type.googleapis.com/google.firebase.fcm.v1.FcmError', errorCode: 'UNREGISTERED' }] }), { kind: 'invalid_token' }],
  ['status UNREGISTERED su 200-like 410', () => errBody(410, 'UNREGISTERED'), { kind: 'invalid_token' }],
  ['400 UNREGISTERED', () => errBody(400, 'INVALID_ARGUMENT', { details: [{ errorCode: 'UNREGISTERED' }] }), { kind: 'invalid_token' }],
  ['400 INVALID_ARGUMENT riferito al token (fieldViolations)', () => errBody(400, 'INVALID_ARGUMENT', { details: [{ '@type': 'type.googleapis.com/google.rpc.BadRequest', fieldViolations: [{ field: 'message.token', description: 'The registration token is not a valid FCM registration token' }] }] }), { kind: 'invalid_token' }],
  ['400 INVALID_ARGUMENT riferito al token (messaggio)', () => new Response(JSON.stringify({ error: { code: 400, status: 'INVALID_ARGUMENT', message: 'The registration token is not a valid FCM registration token' } }), { status: 400 }), { kind: 'invalid_token' }],
  ['400 INVALID_ARGUMENT non sul token', () => errBody(400, 'INVALID_ARGUMENT', { message: 'Invalid JSON payload', details: [{ errorCode: 'INVALID_ARGUMENT' }] }), { kind: 'fail' }],
  ['429', () => errBody(429, 'RESOURCE_EXHAUSTED'), { kind: 'retry' }],
  ['429 + Retry-After', () => new Response('{}', { status: 429, headers: { 'retry-after': '120' } }), { kind: 'retry', afterSeconds: 120 }],
  ['503 + Retry-After data (non numerica) ignorata', () => new Response('{}', { status: 503, headers: { 'retry-after': 'Wed, 21 Oct 2015 07:28:00 GMT' } }), { kind: 'retry' }],
  ['500', () => errBody(500, 'INTERNAL'), { kind: 'retry' }],
  ['503', () => errBody(503, 'UNAVAILABLE'), { kind: 'retry' }],
  ['QUOTA_EXCEEDED', () => errBody(429, 'RESOURCE_EXHAUSTED', { details: [{ errorCode: 'QUOTA_EXCEEDED' }] }), { kind: 'retry' }],
  ['errore di rete', () => new TypeError('network down'), { kind: 'retry' }],
  ['400 generico senza corpo JSON', () => new Response('<html>bad</html>', { status: 400 }), { kind: 'fail' }],
  ['403 SENDER_ID_MISMATCH (progetto Firebase sbagliato: fail, mai cancellare)', () => errBody(403, 'PERMISSION_DENIED', { details: [{ errorCode: 'SENDER_ID_MISMATCH' }] }), { kind: 'fail' }],
  ['SENDER_ID_MISMATCH come status', () => errBody(403, 'SENDER_ID_MISMATCH'), { kind: 'fail' }],
  ['404 con corpo HTML (proxy) -> retry', () => new Response('<html>not found</html>', { status: 404 }), { kind: 'retry' }],
  ['404 con corpo vuoto -> retry', () => new Response('', { status: 404 }), { kind: 'retry' }],
  ['404 JSON con altro status -> retry', () => errBody(404, 'SOMETHING_ELSE'), { kind: 'retry' }],
  ['400 INVALID_ARGUMENT con "token" solo nel messaggio -> fail', () => errBody(400, 'INVALID_ARGUMENT', { message: 'Invalid value at message.data: token is reserved' }), { kind: 'fail' }],
  ['400 INVALID_ARGUMENT, fieldViolation su campo non token -> fail', () => errBody(400, 'INVALID_ARGUMENT', { details: [{ fieldViolations: [{ field: 'message.android.ttl', description: 'bad' }] }] }), { kind: 'fail' }],
  ['422', () => errBody(422, 'X'), { kind: 'fail' }],
];
for (const [label, mk, expected] of table) {
  Deno.test(`send: classificazione ${label}`, async () => {
    const { serviceAccount } = await makeServiceAccount();
    // le risposte "auth" vengono ripetute: il secondo tentativo dopo il refresh deve dare lo stesso esito
    const f = fakeFetch([mk(), mk()]);
    const c = createFcmClient({ serviceAccount, fetchFn: f.fn, now: () => 1_800_000_000_000 });
    const r = await c.send(msg);
    assertEquals(r.kind, expected.kind);
    if (expected.afterSeconds !== undefined) assertEquals((r as { afterSeconds?: number }).afterSeconds, expected.afterSeconds);
    else assertEquals((r as { afterSeconds?: number }).afterSeconds, undefined);
  });
}

Deno.test('send: 401 -> invalida il token, rinnova una volta e riprova una volta (poi ok)', async () => {
  const { serviceAccount } = await makeServiceAccount();
  const f = fakeFetch([errBody(401, 'UNAUTHENTICATED'), new Response('{}', { status: 200 })], [tokenResponse('OLD'), tokenResponse('NEW')]);
  const c = createFcmClient({ serviceAccount, fetchFn: f.fn, now: () => 1_800_000_000_000 });
  assertEquals(await c.send(msg), { kind: 'ok' });
  assertEquals(f.tokenCalls().length, 2);
  assertEquals(f.fcmCalls().length, 2);
  assertEquals(new Headers(f.fcmCalls()[0].init.headers).get('authorization'), 'Bearer OLD');
  assertEquals(new Headers(f.fcmCalls()[1].init.headers).get('authorization'), 'Bearer NEW');
});

Deno.test('send: due 401 consecutivi -> retry, niente ulteriori tentativi', async () => {
  const { serviceAccount } = await makeServiceAccount();
  const f = fakeFetch([errBody(401, 'UNAUTHENTICATED'), errBody(401, 'UNAUTHENTICATED'), new Response('{}', { status: 200 })]);
  const c = createFcmClient({ serviceAccount, fetchFn: f.fn, now: () => 1_800_000_000_000 });
  assertEquals((await c.send(msg)).kind, 'retry');
  assertEquals(f.fcmCalls().length, 2);
  assertEquals(f.tokenCalls().length, 2);
});

Deno.test('send: 403 PERMISSION_DENIED generico resta auth (rinnovo del token e secondo tentativo)', async () => {
  const { serviceAccount } = await makeServiceAccount();
  const f = fakeFetch([errBody(403, 'PERMISSION_DENIED'), new Response('{}', { status: 200 })]);
  const c = createFcmClient({ serviceAccount, fetchFn: f.fn, now: () => 1_800_000_000_000 });
  assertEquals(await c.send(msg), { kind: 'ok' });
  assertEquals(f.tokenCalls().length, 2);
  assertEquals(f.fcmCalls().length, 2);
});

Deno.test('timeout: signal su entrambe le chiamate; FCM che non risponde -> retry', async () => {
  const { serviceAccount } = await makeServiceAccount();
  const f = fakeFetch([]);
  const c = createFcmClient({ serviceAccount, fetchFn: f.fn, now: () => 1_800_000_000_000 });
  assertEquals(await c.send(msg), { kind: 'ok' });
  assert(f.tokenCalls()[0].init.signal instanceof AbortSignal, 'signal sul token endpoint');
  assert(f.fcmCalls()[0].init.signal instanceof AbortSignal, 'signal su FCM');
  const f2 = fakeFetch(['hang']);
  const c2 = createFcmClient({ serviceAccount, fetchFn: f2.fn, now: () => 1_800_000_000_000, timeoutMs: 30 });
  assertEquals((await c2.send(msg)).kind, 'retry');
});
Deno.test('timeout: endpoint OAuth che non risponde -> retry', async () => {
  const { serviceAccount } = await makeServiceAccount();
  const f = fakeFetch([], ['hang']);
  const c = createFcmClient({ serviceAccount, fetchFn: f.fn, now: () => 1_800_000_000_000, timeoutMs: 30 });
  assertEquals((await c.send(msg)).kind, 'retry');
  assertEquals(f.fcmCalls().length, 0);
});

Deno.test('refresh condiviso: 4 send concorrenti a cache fredda -> una sola chiamata OAuth', async () => {
  const { serviceAccount } = await makeServiceAccount();
  const f = fakeFetch([]);
  const c = createFcmClient({ serviceAccount, fetchFn: f.fn, now: () => 1_800_000_000_000 });
  const r = await Promise.all([c.send(msg), c.send(msg), c.send(msg), c.send(msg)]);
  assertEquals(r.map((x) => x.kind), ['ok', 'ok', 'ok', 'ok']);
  assertEquals(f.tokenCalls().length, 1);
});
Deno.test('401 concorrenti: la cache si invalida una volta sola (2 chiamate OAuth in tutto)', async () => {
  const { serviceAccount } = await makeServiceAccount();
  const f = fakeFetch(
    [1, 2, 3, 4].map(() => errBody(401, 'UNAUTHENTICATED')),
    [tokenResponse('OLD'), tokenResponse('NEW'), tokenResponse('NEWER')],
  );
  const c = createFcmClient({ serviceAccount, fetchFn: f.fn, now: () => 1_800_000_000_000 });
  const r = await Promise.all([c.send(msg), c.send(msg), c.send(msg), c.send(msg)]);
  assertEquals(r.map((x) => x.kind), ['ok', 'ok', 'ok', 'ok']);
  assertEquals(f.tokenCalls().length, 2);
});
Deno.test('401 in ritardo con il vecchio token non invalida il token già rinnovato', async () => {
  const { serviceAccount } = await makeServiceAccount();
  const late = new Promise<Response>((r) => setTimeout(() => r(errBody(401, 'UNAUTHENTICATED')), 150));
  const f = fakeFetch([errBody(401, 'UNAUTHENTICATED'), late], [tokenResponse('OLD'), tokenResponse('NEW'), tokenResponse('NEWER')]);
  const c = createFcmClient({ serviceAccount, fetchFn: f.fn, now: () => 1_800_000_000_000 });
  const r = await Promise.all([c.send(msg), c.send(msg)]);
  assertEquals(r.map((x) => x.kind), ['ok', 'ok']);
  assertEquals(f.tokenCalls().length, 2);
});
Deno.test('cache negativa: dopo un fallimento OAuth niente nuove chiamate per 30 s (retry)', async () => {
  const { serviceAccount } = await makeServiceAccount();
  const f = fakeFetch([], [new Response('{}', { status: 500 }), tokenResponse('OK')]);
  let t = 1_800_000_000_000;
  const c = createFcmClient({ serviceAccount, fetchFn: f.fn, now: () => t });
  assertEquals((await c.send(msg)).kind, 'retry');
  assertEquals(f.tokenCalls().length, 1);
  t += 29_999;
  assertEquals((await c.send(msg)).kind, 'retry');
  assertEquals(f.tokenCalls().length, 1, 'nessuna nuova chiamata entro 30 s');
  assertEquals(f.fcmCalls().length, 0);
  t += 1;
  assertEquals(await c.send(msg), { kind: 'ok' });
  assertEquals(f.tokenCalls().length, 2);
});

Deno.test('loadServiceAccount + firma: JSON con \\n codificati e con backslash-n letterali', async () => {
  const { serviceAccount, publicKey } = await makeServiceAccount();
  for (const key of [serviceAccount.private_key, serviceAccount.private_key.replaceAll('\n', '\\n')]) {
    const sa = loadServiceAccount(JSON.stringify({ ...serviceAccount, private_key: key }));
    const f = fakeFetch([]);
    const c = createFcmClient({ serviceAccount: sa, fetchFn: f.fn, now: () => 1_800_000_000_000 });
    assertEquals(await c.getAccessToken(), 'ya29.test-access');
    const [h, p, sig] = new URLSearchParams(String(f.tokenCalls()[0].init.body)).get('assertion')!.split('.');
    assert(await crypto.subtle.verify('RSASSA-PKCS1-v1_5', publicKey, b64uDecode(sig), new TextEncoder().encode(`${h}.${p}`)));
  }
});

Deno.test('send: non lancia mai (token endpoint in errore -> retry)', async () => {
  const { serviceAccount } = await makeServiceAccount();
  const f = fakeFetch([], [new Error('boom')]);
  const c = createFcmClient({ serviceAccount, fetchFn: f.fn, now: () => 0 });
  assertEquals((await c.send(msg)).kind, 'retry');
});

Deno.test('send: chiave privata illeggibile -> retry, non lancia', async () => {
  const f = fakeFetch([]);
  const c = createFcmClient({ serviceAccount: { client_email: 'a', private_key: 'garbage', project_id: 'p' }, fetchFn: f.fn, now: () => 0 });
  assertEquals((await c.send(msg)).kind, 'retry');
});

Deno.test('nessun segreto nei log (token, chiave, Authorization)', async () => {
  const { serviceAccount } = await makeServiceAccount();
  const logged: string[] = [];
  const orig = { log: console.log, warn: console.warn, error: console.error, info: console.info, debug: console.debug };
  for (const k of Object.keys(orig) as Array<keyof typeof orig>) console[k] = (...a: unknown[]) => void logged.push(a.map(String).join(' '));
  try {
    const f = fakeFetch([errBody(401, 'UNAUTHENTICATED'), errBody(500, 'INTERNAL'), errBody(404, 'NOT_FOUND'), new TypeError('net')]);
    const c = createFcmClient({ serviceAccount, fetchFn: f.fn, now: () => 1_800_000_000_000 });
    await c.send(msg);
    await c.send(msg);
    await c.send(msg);
  } finally {
    Object.assign(console, orig);
  }
  const all = logged.join('\n');
  for (const secret of ['tok-1', 'ya29.test-access', 'BEGIN PRIVATE KEY', serviceAccount.private_key.split('\n')[1]]) {
    assertEquals(all.includes(secret), false, `non deve loggare ${secret.slice(0, 8)}`);
  }
});
