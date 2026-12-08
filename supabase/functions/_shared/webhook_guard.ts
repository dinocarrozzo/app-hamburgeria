// Guardia per le Edge Function chiamate dal database (non dai client): header x-webhook-secret.
const enc = new TextEncoder();

/** Confronto a tempo costante sui byte; la differenza di lunghezza entra nel risultato senza uscite anticipate. */
export function safeEqual(a: string, b: string): boolean {
  const ea = enc.encode(a);
  const eb = enc.encode(b);
  let diff = ea.length ^ eb.length;
  const n = Math.max(ea.length, eb.length);
  for (let i = 0; i < n; i++) diff |= (ea[i] ?? 0) ^ (eb[i] ?? 0);
  return diff === 0;
}

const json = (status: number, body: unknown, extra: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', ...extra } });

/** null se autorizzata; altrimenti la risposta da restituire. Segreto non impostato o vuoto: sempre 401. */
export function guardRequest(req: Request, env: (k: string) => string | undefined): Response | null {
  if (req.method !== 'POST') return json(405, { error: 'method_not_allowed' }, { allow: 'POST' });
  const expected = env('WEBHOOK_SECRET');
  const got = req.headers.get('x-webhook-secret') ?? '';
  if (!expected || !safeEqual(got, expected)) return json(401, { error: 'unauthorized' });
  return null;
}
