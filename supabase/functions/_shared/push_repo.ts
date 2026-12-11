// Accesso ai dati per send-push. Solo service_role (grant minimi: 0007 e 0016 — push_tokens, coda, id/stato degli ordini).
import { createClient } from 'npm:@supabase/supabase-js@2';

export interface OutboxRow {
  id: string;
  user_id: string | null;
  app: string;
  kind: string;
  payload: Record<string, unknown>;
  /** Già incrementato dal claim: è il gettone da restituire a finish(). */
  attempts: number;
  /** Istante di accodamento (ISO), come restituito dal claim. */
  created_at?: string;
}

export interface PushRepo {
  claim(limit: number): Promise<OutboxRow[]>;
  finish(id: string, attempts: number, ok: boolean, error: string | null, retryInSeconds: number): Promise<boolean>;
  /** Token dell'utente per l'app; marketingOnly: solo quelli con consenso marketing (promozioni). */
  tokensFor(userId: string, app: string, marketingOnly: boolean): Promise<string[]>;
  /** Chiude la riga come fallita subito (fail_outbox), con lo stesso gettone di finish. */
  failPermanently(id: string, attempts: number, error: string): Promise<boolean>;
  deleteTokens(tokens: string[]): Promise<void>;
  /** Stato dell'ordine, o null se l'ordine non esiste. Lancia se la lettura fallisce. */
  orderStatus(orderId: string): Promise<string | null>;
}

/** Il client si crea alla prima chiamata: variabili mancanti -> errore esplicito (mai il valore). */
export function createSupabasePushRepo(env: (k: string) => string | undefined): PushRepo {
  // Schema non generato: client senza tipi di tabella.
  // deno-lint-ignore no-explicit-any
  let client: any = null;
  const db = () => {
    if (client) return client;
    const url = env('SUPABASE_URL');
    const key = env('SUPABASE_SERVICE_ROLE_KEY');
    if (!url) throw new Error('SUPABASE_URL non impostata');
    if (!key) throw new Error('SUPABASE_SERVICE_ROLE_KEY non impostata');
    client = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
    return client;
  };

  return {
    async claim(limit) {
      const { data, error } = await db().rpc('claim_outbox_batch', { p_limit: limit });
      if (error) throw new Error(`claim_outbox_batch: ${error.code ?? 'errore'}`);
      return (data ?? []) as OutboxRow[];
    },
    async finish(id, attempts, ok, error, retryInSeconds) {
      const { data, error: e } = await db().rpc('finish_outbox', {
        p_id: id,
        p_attempts: attempts,
        p_ok: ok,
        p_error: error,
        p_retry_in_seconds: retryInSeconds,
      });
      if (e) throw new Error(`finish_outbox: ${e.code ?? 'errore'}`);
      return data === true;
    },
    async failPermanently(id, attempts, error) {
      const { data, error: e } = await db().rpc('fail_outbox', { p_id: id, p_attempts: attempts, p_error: error });
      if (e) throw new Error(`fail_outbox: ${e.code ?? 'errore'}`);
      return data === true;
    },
    async tokensFor(userId, app, marketingOnly) {
      let q = db().from('push_tokens').select('token').eq('user_id', userId).eq('app', app);
      if (marketingOnly) q = q.eq('marketing_consent', true);
      const { data, error } = await q;
      if (error) throw new Error(`push_tokens: ${error.code ?? 'errore'}`);
      return ((data ?? []) as Array<{ token: string }>).map((r) => r.token);
    },
    async orderStatus(orderId) {
      const { data, error } = await db().from('orders').select('status').eq('id', orderId).maybeSingle();
      if (error) throw new Error(`orders: ${error.code ?? 'errore'}`);
      return data ? String((data as { status: unknown }).status) : null;
    },
    async deleteTokens(tokens) {
      if (tokens.length === 0) return;
      const { error } = await db().from('push_tokens').delete().in('token', tokens);
      if (error) throw new Error(`push_tokens delete: ${error.code ?? 'errore'}`);
    },
  };
}
