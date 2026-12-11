// Client FCM HTTP v1 (service account -> JWT RS256 -> access token OAuth2 -> messages:send).
// Non registra mai token, chiavi o header Authorization; send() non lancia mai.

export interface ServiceAccount {
  client_email: string;
  private_key: string;
  project_id: string;
}

export interface FcmMessage {
  token: string;
  notification: { title: string; body: string; image?: string };
  data: Record<string, string>;
  android: {
    priority: 'HIGH' | 'NORMAL';
    ttl: string;
    collapse_key?: string;
    notification: { channel_id: string; sound?: string; tag?: string };
  };
}

export type SendOutcome =
  | { kind: 'ok' }
  | { kind: 'invalid_token'; detail?: string }
  | { kind: 'retry'; afterSeconds?: number; detail?: string }
  | { kind: 'auth'; detail?: string }
  | { kind: 'fail'; detail?: string };

export interface FcmClient {
  getAccessToken(): Promise<string>;
  send(message: FcmMessage): Promise<SendOutcome>;
}

export interface FcmClientOptions {
  serviceAccount: ServiceAccount;
  fetchFn: typeof fetch;
  /** Orologio in millisecondi. */
  now: () => number;
  cryptoImpl?: Crypto;
  /** Timeout di ogni chiamata in uscita (OAuth e FCM); default 10 s. */
  timeoutMs?: number;
}

const TOKEN_URL = 'https://oauth2.googleapis.com/token';
const SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';
const REFRESH_MARGIN_MS = 60_000;
const DEFAULT_TIMEOUT_MS = 10_000;
const TOKEN_FAILURE_BACKOFF_MS = 30_000;

/** Errori con messaggi fissi: mai il contenuto del secret. */
export function loadServiceAccount(raw: string | undefined): ServiceAccount {
  if (!raw || !raw.trim()) throw new Error('FIREBASE_SERVICE_ACCOUNT mancante');
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    throw new Error('FIREBASE_SERVICE_ACCOUNT non è un JSON valido');
  }
  const o = (parsed && typeof parsed === 'object' ? parsed : {}) as Record<string, unknown>;
  for (const k of ['client_email', 'private_key', 'project_id'] as const) {
    if (typeof o[k] !== 'string' || !(o[k] as string).trim()) {
      throw new Error(`FIREBASE_SERVICE_ACCOUNT: campo ${k} mancante o non valido`);
    }
  }
  return { client_email: o.client_email as string, private_key: o.private_key as string, project_id: o.project_id as string };
}

function b64url(bytes: Uint8Array): string {
  let s = '';
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}
const utf8 = new TextEncoder();
const b64urlText = (t: string) => b64url(utf8.encode(t));

function pemToDer(pem: string): Uint8Array<ArrayBuffer> {
  const body = pem
    .replace(/\\n/g, '\n')
    .replace(/-----BEGIN [^-]+-----/, '')
    .replace(/-----END [^-]+-----/, '')
    .replace(/\s+/g, '');
  const bin = atob(body);
  return Uint8Array.from(bin, (c) => c.charCodeAt(0)) as Uint8Array<ArrayBuffer>;
}

interface FcmErrorInfo {
  status: string;
  codes: string[];
  tokenRelated: boolean;
}

function parseError(text: string): FcmErrorInfo {
  const info: FcmErrorInfo = { status: '', codes: [], tokenRelated: false };
  try {
    const e = (JSON.parse(text) as { error?: Record<string, unknown> }).error;
    if (!e || typeof e !== 'object') return info;
    if (typeof e.status === 'string') info.status = e.status;
    if (e.message === 'The registration token is not a valid FCM registration token') info.tokenRelated = true;
    if (Array.isArray(e.details)) {
      for (const d of e.details as Array<Record<string, unknown>>) {
        if (typeof d?.errorCode === 'string') info.codes.push(d.errorCode);
        if (Array.isArray(d?.fieldViolations)) {
          for (const v of d.fieldViolations as Array<Record<string, unknown>>) {
            if (typeof v?.field === 'string' && /(^|\.)(registration_)?token$/i.test(v.field)) info.tokenRelated = true;
          }
        }
      }
    }
  } catch { /* corpo non JSON */ }
  return info;
}

export function createFcmClient(opts: FcmClientOptions): FcmClient {
  const { serviceAccount, fetchFn, now } = opts;
  const subtle = (opts.cryptoImpl ?? crypto).subtle;
  const timeoutMs = opts.timeoutMs ?? DEFAULT_TIMEOUT_MS;
  let cached: { token: string; expiresAt: number } | null = null;
  let inflight: Promise<string> | null = null;
  let failedUntil = 0;
  let keyPromise: Promise<CryptoKey> | null = null;

  const getKey = () =>
    (keyPromise ??= subtle.importKey(
      'pkcs8',
      pemToDer(serviceAccount.private_key),
      { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
      false,
      ['sign'],
    ).catch((e) => {
      keyPromise = null;
      throw e;
    }));

  async function buildJwt(): Promise<string> {
    const iat = Math.floor(now() / 1000);
    const header = b64urlText(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
    const claims = b64urlText(JSON.stringify({
      iss: serviceAccount.client_email,
      scope: SCOPE,
      aud: TOKEN_URL,
      iat,
      exp: iat + 3600,
    }));
    const input = `${header}.${claims}`;
    const sig = await subtle.sign('RSASSA-PKCS1-v1_5', await getKey(), utf8.encode(input));
    return `${input}.${b64url(new Uint8Array(sig))}`;
  }

  /** Una sola richiesta OAuth in volo, condivisa dai chiamanti concorrenti; dopo un fallimento, 30 s di pausa. */
  function getAccessToken(): Promise<string> {
    if (cached && now() < cached.expiresAt - REFRESH_MARGIN_MS) return Promise.resolve(cached.token);
    if (inflight) return inflight;
    if (now() < failedUntil) return Promise.reject(new Error('token refresh in pausa dopo un errore'));
    const p = fetchAccessToken().catch((e) => {
      failedUntil = now() + TOKEN_FAILURE_BACKOFF_MS;
      throw e;
    }).finally(() => {
      inflight = null;
    });
    inflight = p;
    return p;
  }

  async function fetchAccessToken(): Promise<string> {
    const assertion = await buildJwt();
    const requestedAt = now();
    const res = await fetchFn(TOKEN_URL, {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }).toString(),
      signal: AbortSignal.timeout(timeoutMs),
    });
    if (!res.ok) {
      await res.body?.cancel();
      throw new Error(`token endpoint HTTP ${res.status}`);
    }
    const j = await res.json() as { access_token?: unknown; expires_in?: unknown };
    if (typeof j.access_token !== 'string' || !j.access_token) throw new Error('token endpoint: risposta senza access_token');
    const ttl = typeof j.expires_in === 'number' && j.expires_in > 0 ? j.expires_in : 3600;
    cached = { token: j.access_token, expiresAt: requestedAt + ttl * 1000 };
    return cached.token;
  }

  function retryAfter(res: Response): number | undefined {
    const v = res.headers.get('retry-after');
    if (v && /^\d+$/.test(v.trim())) return Number(v.trim());
    return undefined;
  }

  async function classify(res: Response): Promise<SendOutcome> {
    if (res.ok) {
      await res.body?.cancel();
      return { kind: 'ok' };
    }
    const info = parseError(await res.text().catch(() => ''));
    const s = res.status;
    const detail = `HTTP ${s}${info.status ? ' ' + info.status : ''}${info.codes.length ? ' ' + info.codes.join(',') : ''}`;
    const has = (c: string) => info.status === c || info.codes.includes(c);
    if (has('UNREGISTERED')) return { kind: 'invalid_token', detail };
    // Token di un altro progetto Firebase: NON si cancella (decisions §13). Un progetto/chiave sbagliati
    // darebbero questo errore per TUTTI i token e svuoterebbero la tabella. Va controllato prima del ramo 403/auth.
    if (has('SENDER_ID_MISMATCH')) return { kind: 'fail', detail };
    // Un 404 senza corpo FCM riconoscibile (proxy, HTML, vuoto) non prova che il token sia morto.
    if (s === 404) return info.status === 'NOT_FOUND' ? { kind: 'invalid_token', detail } : { kind: 'retry', detail };
    if (s === 401 || s === 403 || has('UNAUTHENTICATED') || has('PERMISSION_DENIED')) return { kind: 'auth', detail };
    if (s === 429 || s >= 500 || has('UNAVAILABLE') || has('INTERNAL') || has('QUOTA_EXCEEDED')) {
      const afterSeconds = retryAfter(res);
      return afterSeconds === undefined ? { kind: 'retry', detail } : { kind: 'retry', afterSeconds, detail };
    }
    if (s === 400 && has('INVALID_ARGUMENT') && info.tokenRelated) return { kind: 'invalid_token', detail };
    return { kind: 'fail', detail };
  }

  async function send(message: FcmMessage): Promise<SendOutcome> {
    const url = `https://fcm.googleapis.com/v1/projects/${serviceAccount.project_id}/messages:send`;
    let refreshed = false;
    try {
      for (;;) {
        const accessToken = await getAccessToken();
        let res: Response;
        try {
          res = await fetchFn(url, {
            method: 'POST',
            headers: { authorization: `Bearer ${accessToken}`, 'content-type': 'application/json' },
            body: JSON.stringify({ message }),
            signal: AbortSignal.timeout(timeoutMs),
          });
        } catch {
          return { kind: 'retry', detail: 'network error' };
        }
        const out = await classify(res);
        if (out.kind !== 'auth') return out;
        if (refreshed) return { kind: 'retry', detail: out.detail };
        refreshed = true;
        if (cached?.token === accessToken) cached = null; // invalida una volta sola, non per ogni chiamante
      }
    } catch {
      return { kind: 'retry', detail: 'access token unavailable' };
    }
  }

  return { getAccessToken, send };
}
