// Edge Function send-push: svuota notifications_outbox e invia con FCM HTTP v1.
// Chiamata dal database (trigger/cron via pg_net) con l'header x-webhook-secret.
import { guardRequest } from '../_shared/webhook_guard.ts';
import { createFcmClient, type FcmClient, type FcmMessage, loadServiceAccount, type SendOutcome, type ServiceAccount } from '../_shared/fcm.ts';
import { buildMessage } from '../_shared/push_templates.ts';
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

type RowResult =
  | { kind: 'ok'; invalid: number; deleteFailed?: boolean }
  | { kind: 'retry'; invalid: number; error: string; retryIn: number; deleteFailed?: boolean }
  | { kind: 'fail'; invalid: number; error: string; deleteFailed?: boolean };

const cap = (s: string) => s.slice(0, 200);

export function createHandler(deps: Deps): (req: Request) => Promise<Response> {
  const budgetMs = deps.budgetMs ?? 20_000;
  const batchSize = deps.batchSize ?? 25;

  async function deliver(row: OutboxRow, fcm: FcmClient): Promise<RowResult> {
    if (!row.user_id) return { kind: 'ok', invalid: 0 };
    const tokens = [...new Set(await deps.repo.tokensFor(row.user_id, row.app))];
    if (tokens.length === 0) return { kind: 'ok', invalid: 0 };

    const jobs: Array<{ token: string; message: FcmMessage }> = [];
    for (const token of tokens) {
      const message = buildMessage(row, token);
      if (!message) return { kind: 'ok', invalid: 0 }; // niente da inviare per questo tipo/stato
      jobs.push({ token, message });
    }
    const outcomes: Array<{ token: string; out: SendOutcome }> = await Promise.all(
      jobs.map(async (j) => ({ token: j.token, out: await fcm.send(j.message) })),
    );

    const invalidTokens = outcomes.filter((o) => o.out.kind === 'invalid_token').map((o) => o.token);
    // La cancellazione non decide l'esito della riga: se fallisce, i token non validi verranno ritrovati al prossimo invio.
    let deleteFailed = false;
    if (invalidTokens.length > 0) {
      try {
        await deps.repo.deleteTokens(invalidTokens);
      } catch {
        deleteFailed = true;
      }
    }
    const invalid = invalidTokens.length;

    if (outcomes.some((o) => o.out.kind === 'ok')) return { kind: 'ok', invalid, deleteFailed };
    const transient = outcomes.filter((o) => o.out.kind === 'retry' || o.out.kind === 'auth');
    if (transient.length > 0) {
      let retryIn = backoffSeconds(row.attempts);
      for (const o of transient) {
        if (o.out.kind === 'retry' && o.out.afterSeconds !== undefined) retryIn = Math.max(retryIn, Math.ceil(o.out.afterSeconds));
      }
      const details = [...new Set(transient.map((o) => (o.out as { detail?: string }).detail ?? o.out.kind))].join('; ');
      return { kind: 'retry', invalid, deleteFailed, retryIn: Math.min(MAX_DB_RETRY_S, retryIn), error: cap(`transient: ${details}`) };
    }
    const fails = outcomes.filter((o) => o.out.kind === 'fail');
    if (fails.length > 0) {
      const details = [...new Set(fails.map((o) => (o.out as { detail?: string }).detail ?? 'fail'))].join('; ');
      return { kind: 'fail', invalid, deleteFailed, error: cap(`permanent: ${details}`) };
    }
    return { kind: 'ok', invalid, deleteFailed }; // solo token non validi: nulla da consegnare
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
    let deleteFailures = 0;
    let outOfBudget = false;
    const start = deps.now();
    let first = true;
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
            kind: 'retry', invalid: 0, retryIn: backoffSeconds(row.attempts),
            error: cap(`transient: exception ${e instanceof Error ? e.name : 'unknown'}`),
          };
        }
        counts.invalidTokens += result.invalid;
        if (result.deleteFailed) deleteFailures++;
        const finishOnce = () =>
          result.kind === 'ok'
            ? deps.repo.finish(row.id, row.attempts, true, null, 0)
            : result.kind === 'retry'
            ? deps.repo.finish(row.id, row.attempts, false, result.error, result.retryIn)
            : deps.repo.finish(row.id, row.attempts, false, result.error, FAIL_RETRY_S);
        let closed: boolean;
        try {
          closed = await finishOnce();
        } catch {
          try {
            closed = await finishOnce(); // stesso finish, una sola volta; mai convertito in ritento
          } catch {
            continue; // la presa scade e la riga viene ripresa
          }
        }
        if (!closed) counts.leaseLost++;
        else if (result.kind === 'ok') counts.sent++;
        else if (result.kind === 'retry') counts.retried++;
        else counts.failed++;
      }
    }
    return json(200, deleteFailures > 0 ? { ...counts, tokenDeleteFailures: deleteFailures } : counts);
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
