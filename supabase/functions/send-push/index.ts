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

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });

const MAX_RETRY_S = 900;
const FAIL_RETRY_S = 3600;
const MAX_DB_RETRY_S = 86400;

export function backoffSeconds(attempts: number): number {
  return Math.min(MAX_RETRY_S, 30 * 2 ** Math.max(0, attempts - 1));
}

type RowResult =
  | { kind: 'ok'; invalid: number }
  | { kind: 'retry'; invalid: number; error: string; retryIn: number }
  | { kind: 'fail'; invalid: number; error: string };

const cap = (s: string) => s.slice(0, 200);

export function createHandler(deps: Deps): (req: Request) => Promise<Response> {
  const budgetMs = deps.budgetMs ?? 20_000;
  const batchSize = deps.batchSize ?? 50;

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
    if (invalidTokens.length > 0) await deps.repo.deleteTokens(invalidTokens);
    const invalid = invalidTokens.length;

    if (outcomes.some((o) => o.out.kind === 'ok')) return { kind: 'ok', invalid };
    const transient = outcomes.filter((o) => o.out.kind === 'retry' || o.out.kind === 'auth');
    if (transient.length > 0) {
      let retryIn = backoffSeconds(row.attempts);
      for (const o of transient) {
        if (o.out.kind === 'retry' && o.out.afterSeconds !== undefined) retryIn = Math.max(retryIn, Math.ceil(o.out.afterSeconds));
      }
      const details = [...new Set(transient.map((o) => (o.out as { detail?: string }).detail ?? o.out.kind))].join('; ');
      return { kind: 'retry', invalid, retryIn: Math.min(MAX_DB_RETRY_S, retryIn), error: cap(`transient: ${details}`) };
    }
    const fails = outcomes.filter((o) => o.out.kind === 'fail');
    if (fails.length > 0) {
      const details = [...new Set(fails.map((o) => (o.out as { detail?: string }).detail ?? 'fail'))].join('; ');
      return { kind: 'fail', invalid, error: cap(`permanent: ${details}`) };
    }
    return { kind: 'ok', invalid }; // solo token non validi: nulla da consegnare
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
    const start = deps.now();
    let first = true;
    while (deps.now() - start < budgetMs) {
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
        try {
          let closed: boolean;
          if (result.kind === 'ok') closed = await deps.repo.finish(row.id, row.attempts, true, null, 0);
          else if (result.kind === 'retry') closed = await deps.repo.finish(row.id, row.attempts, false, result.error, result.retryIn);
          else closed = await deps.repo.finish(row.id, row.attempts, false, result.error, FAIL_RETRY_S);
          if (!closed) counts.leaseLost++;
          else if (result.kind === 'ok') counts.sent++;
          else if (result.kind === 'retry') counts.retried++;
          else counts.failed++;
        } catch {
          // finish non riuscito: la presa scade e il messaggio viene ripreso; un ultimo tentativo di ritento
          try {
            const closed = await deps.repo.finish(row.id, row.attempts, false, 'transient: finish failed', backoffSeconds(row.attempts));
            if (closed) counts.retried++;
            else counts.leaseLost++;
          } catch { /* lascia scadere la presa */ }
        }
      }
    }
    return json(200, counts);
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
