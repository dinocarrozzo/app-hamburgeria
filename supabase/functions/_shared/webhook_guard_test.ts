import { assert, assertEquals } from 'jsr:@std/assert@1';
import { guardRequest, safeEqual } from './webhook_guard.ts';

const post = (headers: Record<string, string> = {}) =>
  new Request('https://x.test/send-push', { method: 'POST', headers });
const envWith = (v: string | undefined) => (k: string) => (k === 'WEBHOOK_SECRET' ? v : undefined);

Deno.test('safeEqual: uguali', () => assert(safeEqual('abc', 'abc')));
Deno.test('safeEqual: vuote uguali', () => assert(safeEqual('', '')));
Deno.test('safeEqual: lunghezza diversa', () => {
  assertEquals(safeEqual('abc', 'abcd'), false);
  assertEquals(safeEqual('abcd', 'abc'), false);
  assertEquals(safeEqual('', 'a'), false);
});
Deno.test('safeEqual: stessa lunghezza, contenuto diverso', () => {
  assertEquals(safeEqual('abc', 'abd'), false);
  assertEquals(safeEqual('xbc', 'abc'), false);
});
Deno.test('safeEqual: prefisso con byte nullo non e uguale', () => {
  assertEquals(safeEqual('a', 'a\u0000'), false);
  assertEquals(safeEqual('a\u0000', 'a'), false);
});
Deno.test('safeEqual: unicode', () => {
  assert(safeEqual('perché', 'perché'));
  assertEquals(safeEqual('perché', 'perche'), false);
});

Deno.test('guard: GET -> 405', async () => {
  const r = guardRequest(new Request('https://x.test/', { method: 'GET', headers: { 'x-webhook-secret': 's' } }), envWith('s'));
  assertEquals(r?.status, 405);
  await r?.body?.cancel();
});
Deno.test('guard: header mancante -> 401', async () => {
  const r = guardRequest(post(), envWith('s3cret'));
  assertEquals(r?.status, 401);
  await r?.body?.cancel();
});
Deno.test('guard: header sbagliato -> 401 e il segreto non compare nella risposta', async () => {
  const r = guardRequest(post({ 'x-webhook-secret': 'wrong' }), envWith('s3cret'));
  assertEquals(r?.status, 401);
  const text = await r!.text();
  assertEquals(text.includes('s3cret'), false);
  assertEquals(text.includes('wrong'), false);
});
Deno.test('guard: segreto giusto -> null', () => {
  assertEquals(guardRequest(post({ 'x-webhook-secret': 's3cret' }), envWith('s3cret')), null);
});

for (const [label, secret] of [['non impostato', undefined], ['stringa vuota', '']] as const) {
  for (const [hl, headers] of [
    ['header mancante', {}],
    ['header vuoto', { 'x-webhook-secret': '' }],
    ['header valorizzato', { 'x-webhook-secret': 'qualcosa' }],
    ['header "undefined"', { 'x-webhook-secret': 'undefined' }],
  ] as const) {
    Deno.test(`guard: WEBHOOK_SECRET ${label} + ${hl} -> 401`, async () => {
      const r = guardRequest(post(headers), envWith(secret));
      assertEquals(r?.status, 401);
      await r?.body?.cancel();
    });
  }
}
