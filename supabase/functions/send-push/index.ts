// Edge Function send-push: svuota notifications_outbox e invia con FCM HTTP v1.
// Chiamata dal database (trigger/cron via pg_net) con l'header x-webhook-secret.
import { guardRequest } from '../_shared/webhook_guard.ts';
import { createFcmClient, type FcmClient, type FcmMessage, loadServiceAccount, type SendOutcome, type ServiceAccount } from '../_shared/fcm.ts';
import { buildMessage, rejectReason } from '../_shared/push_templates.ts';
import { createSupabasePushRepo, type OutboxRow, type PushRepo } from '../_shared/push_repo.ts';

export interface Deps {
  env: (k: string) => string | undefined;
  repo: PushRepo;
  createFcm: (sa: ServiceAccount) => FcmClient;
  /** Orologio in millisecondi. */
  now: () => number;
  /** Tempo massimo per svuotare la coda in una chiamata (default 20 s). */
  budgetMs?: number;
  batchSize?: number;
}

// Tempi: la presa (lease) dura 2 minuti. Il budget (20 s) è controllato prima di OGNI riga e ogni chiamata
// in uscita ha timeout di 10 s (fcm.ts): budget + il caso peggiore di una riga (~20 s) resta ben sotto i 120 s.
// Le righe prese ma non inviate per budget esaurito restano senza finish: la presa scade e vengono riprese.

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });

const MAX_RETRY_S = 900;
const FAIL_RETRY_S = 3600;
const MAX_DB_RETRY_S = 86400;

export function backoffSeconds(attempts: number): number {
  return Math.min(MAX_RETRY_S, 30 * 2 ** Math.max(0, attempts - 1));
}

// 'ok' con onlyInvalid: tutti i token erano non validi (niente da consegnare): la chiusura aspetta la fine
// del lotto, perché se l'interruttore scatta la riga va ritentata invece di chiudersi ok.
type RowResult =
  | { kind: 'ok'; invalidTokens: string[]; attempted: number; onlyInvalid?: boolean }
  | { kind: 'skipped' }
  | { kind: 'retry'; invalidTokens: string[]; attempted: number; error: string; retryIn: number }
  | { kind: 'fail'; invalidTokens: string[]; attempted: number; error: string }
  // Riga che non potrà mai essere consegnata (tipo sconosciuto, app/payload incoerenti): fallita subito.
  | { kind: 'invalid'; error: string };

const cap = (s: string) => s.slice(0, 200);

/** Avvisi che perdono senso se l'ordine non è più nello stato atteso o se sono vecchi (staff: 'nuovo'; rider: 'pronto'). */
const STALE_CHECK: Record<string, string> = {
  new_order: 'nuovo', order_unseen: 'nuovo', delivery_available: 'pronto', delivery_waiting: 'pronto',
};
const STALE_AFTER_MS = 10 * 60_000;
/** Età massima per tipo (default STALE_AFTER_MS): un rinvio ai rider di oltre 2 minuti è superato dal successivo (ogni 40 s). */
const STALE_AFTER_MS_BY_KIND: Record<string, number> = { delivery_waiting: 2 * 60_000 };
/** Interruttore: almeno 4 token tentati nel lotto e più della metà non validi -> non si cancella nulla. */
const BREAKER_MIN_ATTEMPTS = 4;
const BREAKER_RATIO = 0.5;
const BREAKER_RETRY_S = 300;

export function createHandler(deps: Deps): (req: Request) => Promise<Response> {
  const budgetMs = deps.budgetMs ?? 20_000;
  const batchSize = deps.batchSize ?? 25;
  // Immagini delle campagne: solo sotto PROMO_IMAGES_BASE_URL (stessa regola del database); senza, ignorate.
  const pushConfig = { promoImagesBase: deps.env('PROMO_IMAGES_BASE_URL') };

  async function deliver(row: OutboxRow, fcm: FcmClient): Promise<RowResult> {
    const nothing: RowResult = { kind: 'ok', invalidTokens: [], attempted: 0 };
    const reason = rejectReason(row);
    if (reason) return { kind: 'invalid', error: cap(`permanent: ${reason}`) };
    if (!row.user_id) return nothing;

    const expected = STALE_CHECK[row.kind];
    if (expected) {
      const created = row.created_at ? Date.parse(row.created_at) : NaN;
      const maxAge = STALE_AFTER_MS_BY_KIND[row.kind] ?? STALE_AFTER_MS;
      if (Number.isFinite(created) && deps.now() - created > maxAge) return { kind: 'skipped' };
      const orderId = row.payload?.order_id;
      if (typeof orderId === 'string') {
        // Se la lettura fallisce l'eccezione porta al ritento: un ordine forse nuovo non si scarta.
        const status = await deps.repo.orderStatus(orderId);
        if (status !== expected) return { kind: 'skipped' };
      }
    }

    // Le promozioni vanno solo ai dispositivi con consenso marketing (il consenso è per token).
    const tokens = [...new Set(await deps.repo.tokensFor(row.user_id, row.app, row.kind === 'campaign_promotion'))];
    if (tokens.length === 0) return nothing;

    const jobs: Array<{ token: string; message: FcmMessage }> = [];
    for (const token of tokens) {
      const message = buildMessage(row, token, undefined, pushConfig);
      if (!message) return nothing; // niente da inviare per questo tipo/stato
      jobs.push({ token, message });
    }
    const outcomes: Array<{ token: string; out: SendOutcome }> = await Promise.all(
      jobs.map(async (j) => ({ token: j.token, out: await fcm.send(j.message) })),
    );

    // La cancellazione dei token non si fa qui: la decide il lotto (interruttore) dopo l'elaborazione.
    const invalidTokens = outcomes.filter((o) => o.out.kind === 'invalid_token').map((o) => o.token);
    const attempted = outcomes.length;

    if (outcomes.some((o) => o.out.kind === 'ok')) return { kind: 'ok', invalidTokens, attempted };
    const transient = outcomes.filter((o) => o.out.kind === 'retry' || o.out.kind === 'auth');
    if (transient.length > 0) {
      let retryIn = backoffSeconds(row.attempts);
      for (const o of transient) {
        if (o.out.kind === 'retry' && o.out.afterSeconds !== undefined) retryIn = Math.max(retryIn, Math.ceil(o.out.afterSeconds));
      }
      const details = [...new Set(transient.map((o) => (o.out as { detail?: string }).detail ?? o.out.kind))].join('; ');
      return { kind: 'retry', invalidTokens, attempted, retryIn: Math.min(MAX_DB_RETRY_S, retryIn), error: cap(`transient: ${details}`) };
    }
    const fails = outcomes.filter((o) => o.out.kind === 'fail');
    if (fails.length > 0) {
      const details = [...new Set(fails.map((o) => (o.out as { detail?: string }).detail ?? 'fail'))].join('; ');
      return { kind: 'fail', invalidTokens, attempted, error: cap(`permanent: ${details}`) };
    }
    return { kind: 'ok', invalidTokens, attempted, onlyInvalid: true }; // solo token non validi: nulla da consegnare
  }

  return async (req) => {
    const denied = guardRequest(req, deps.env);
    if (denied) return denied;

    let fcm: FcmClient;
    try {
      fcm = deps.createFcm(loadServiceAccount(deps.env('FIREBASE_SERVICE_ACCOUNT')));
    } catch {
      return json(500, { error: 'server_misconfigured' });
    }

    const counts = { claimed: 0, sent: 0, retried: 0, failed: 0, leaseLost: 0, invalidTokens: 0 };
    let skipped = 0;
    let rejected = 0;
    let deleteFailures = 0;
    let circuitOpen = false;
    let tokensAttempted = 0;
    let outOfBudget = false;
    const start = deps.now();
    let first = true;

    // Chiude una riga: lo stesso finish una sola volta in più se il primo lancia; mai convertito in ritento.
    async function finishRow(row: OutboxRow, result: RowResult): Promise<void> {
      const finishOnce = () =>
        result.kind === 'invalid'
          ? deps.repo.failPermanently(row.id, row.attempts, result.error)
          : result.kind === 'ok' || result.kind === 'skipped'
          ? deps.repo.finish(row.id, row.attempts, true, null, 0)
          : result.kind === 'retry'
          ? deps.repo.finish(row.id, row.attempts, false, result.error, result.retryIn)
          : deps.repo.finish(row.id, row.attempts, false, result.error, FAIL_RETRY_S);
      let closed: boolean;
      try {
        closed = await finishOnce();
      } catch {
        try {
          closed = await finishOnce();
        } catch {
          return; // la presa scade e la riga viene ripresa
        }
      }
      if (!closed) counts.leaseLost++;
      else if (result.kind === 'skipped') skipped++;
      else if (result.kind === 'invalid') {
        counts.failed++;
        rejected++;
      }
      else if (result.kind === 'ok') counts.sent++;
      else if (result.kind === 'retry') counts.retried++;
      else counts.failed++;
    }

    while (!outOfBudget && deps.now() - start < budgetMs) {
      let rows: OutboxRow[];
      try {
        rows = await deps.repo.claim(batchSize);
      } catch {
        if (first) return json(500, { error: 'claim_failed' });
        break;
      }
      first = false;
      if (rows.length === 0) break;
      counts.claimed += rows.length;

      const batchInvalid: string[] = [];
      let batchAttempted = 0;
      const deferred: OutboxRow[] = [];
      const deferredResults = new Map<string, RowResult>();

      for (const row of rows) {
        if (deps.now() - start >= budgetMs) {
          outOfBudget = true; // le righe restanti non si chiudono: la presa scade e vengono riprese
          break;
        }
        let result: RowResult;
        try {
          result = await deliver(row, fcm);
        } catch (e) {
          result = {
            kind: 'retry', invalidTokens: [], attempted: 0, retryIn: backoffSeconds(row.attempts),
            error: cap(`transient: exception ${e instanceof Error ? e.name : 'unknown'}`),
          };
        }
        if (result.kind !== 'skipped' && result.kind !== 'invalid') {
          batchInvalid.push(...result.invalidTokens);
          batchAttempted += result.attempted;
        }
        if (result.kind === 'ok' && result.onlyInvalid) {
          deferred.push(row);
          deferredResults.set(row.id, result);
          continue;
        }
        await finishRow(row, result);
      }

      // Interruttore: un token non valido è normale, la maggioranza dei token non validi in un lotto no
      // (progetto/credenziali sbagliati): in quel caso non si cancella nulla e si ritenta.
      const tripped = batchAttempted >= BREAKER_MIN_ATTEMPTS && batchInvalid.length / batchAttempted > BREAKER_RATIO;
      counts.invalidTokens += batchInvalid.length;
      tokensAttempted += batchAttempted;
      if (tripped) {
        circuitOpen = true;
        // La risposta (circuitOpen) non la legge nessuno (pg_net): lo segnaliamo nei log. Solo conteggi, mai token.
        console.warn(
          `send-push: circuit breaker open (invalid=${batchInvalid.length} attempted=${batchAttempted} rows=${rows.length}); ` +
            'no tokens deleted, rows retried in 300 s. Check the Firebase project / FIREBASE_SERVICE_ACCOUNT.',
        );
      } else if (batchInvalid.length > 0) {
        // La cancellazione non decide l'esito delle righe: se fallisce, i token si ritrovano al prossimo invio.
        try {
          await deps.repo.deleteTokens([...new Set(batchInvalid)]);
        } catch {
          deleteFailures++;
        }
      }
      for (const row of deferred) {
        const r = deferredResults.get(row.id)!;
        await finishRow(row, tripped ? { kind: 'retry', invalidTokens: [], attempted: 0, error: 'circuit open', retryIn: BREAKER_RETRY_S } : r);
      }
    }
    const extra = {
      ...(skipped > 0 ? { skipped } : {}),
      ...(rejected > 0 ? { rejected } : {}),
      ...(deleteFailures > 0 ? { tokenDeleteFailures: deleteFailures } : {}),
      ...(circuitOpen ? { circuitOpen: true, tokensAttempted } : {}),
    };
    return json(200, { ...counts, ...extra });
  };
}

if (import.meta.main) {
  const env = (k: string) => Deno.env.get(k);
  Deno.serve(createHandler({
    env,
    repo: createSupabasePushRepo(env),
    createFcm: (serviceAccount) => createFcmClient({ serviceAccount, fetchFn: fetch, now: () => Date.now() }),
    now: () => Date.now(),
  }));
}
