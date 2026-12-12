-- 0016 notifiche ai rider, chiusura definitiva dei messaggi, indici e cron delle campagne,
-- privilegi minimi di service_role (Fase 1b, Blocco C; decisions §17).
--
--   delivery_available  (app 'rider') quando una consegna diventa 'pronto': ai rider con turno
--                       aperto nella sede dell'ordine e un token 'rider'; UNA sola volta per rider
--                       e ordine (un rilascio che la riporta a 'pronto' avvisa solo i rider in turno
--                       che non l'avevano ancora ricevuta). Payload {order_id, location_id}.
--   delivery_cancelled  (app 'rider') quando lo staff/admin annulla una consegna 'in_consegna':
--                       al rider assegnato, se ha un token 'rider'. Payload {order_id}.
--   delivery_released   (app 'rider') quando qualcuno che NON è il rider (staff, admin, correzione
--                       da SQL) rilascia la consegna che il rider sta portando (in_consegna -> pronto,
--                       rider azzerato): al rider che l'aveva, se ha un token 'rider'. Payload
--                       {order_id}. Il rilascio volontario del rider non lo genera.
-- Tutte con trigger su orders (come la cancellazione della posizione in 0013): coprono ogni
-- percorso (set_order_status, release_delivery, apply_order_cancel, correzioni da SQL) senza
-- ridefinire funzioni esistenti. Un errore nel trigger non blocca mai il cambio di stato (WARNING).

-- ---------------------------------------------------------------------------
-- Nuova consegna pronta -> rider in turno nella sede
-- ---------------------------------------------------------------------------
create function public.enqueue_delivery_available_push() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.rider_id is not null then
    return null; -- stato non raggiungibile ('pronto' con un rider): nessun avviso
  end if;
  begin
    insert into public.notifications_outbox (user_id, app, kind, payload)
    select s.rider_id, 'rider', 'delivery_available',
           jsonb_build_object('order_id', new.id, 'location_id', new.location_id)
      from public.rider_shifts s
     where s.location_id = new.location_id
       and s.ended_at is null
       and s.rider_id is not null
       and exists (select 1 from public.push_tokens t where t.user_id = s.rider_id and t.app = 'rider')
       and not exists (select 1 from public.notifications_outbox q
                        where q.kind = 'delivery_available' and q.user_id = s.rider_id
                          and q.payload ->> 'order_id' = new.id::text);
  exception when others then
    raise warning 'enqueue_delivery_available_push: avviso ai rider per l''ordine % non accodato (SQLSTATE %)', new.id, sqlstate;
  end;
  return null;
end $$;
revoke all on function public.enqueue_delivery_available_push() from public, anon, authenticated, service_role;
create trigger orders_delivery_available_push
  after update of status on public.orders
  for each row
  when (new.status = 'pronto' and old.status <> 'pronto' and new.type = 'delivery')
  execute function public.enqueue_delivery_available_push();

-- ---------------------------------------------------------------------------
-- Consegna in corso annullata -> rider assegnato (M4 della revisione del Blocco A)
-- ---------------------------------------------------------------------------
create function public.enqueue_delivery_cancelled_push() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.rider_id is null then
    return null;
  end if;
  begin
    insert into public.notifications_outbox (user_id, app, kind, payload)
    select new.rider_id, 'rider', 'delivery_cancelled', jsonb_build_object('order_id', new.id)
     where exists (select 1 from public.push_tokens t where t.user_id = new.rider_id and t.app = 'rider');
  exception when others then
    raise warning 'enqueue_delivery_cancelled_push: avviso al rider per l''ordine % non accodato (SQLSTATE %)', new.id, sqlstate;
  end;
  return null;
end $$;
revoke all on function public.enqueue_delivery_cancelled_push() from public, anon, authenticated, service_role;
create trigger orders_delivery_cancelled_push
  after update of status on public.orders
  for each row
  when (new.status = 'annullato' and old.status = 'in_consegna')
  execute function public.enqueue_delivery_cancelled_push();

-- ---------------------------------------------------------------------------
-- Consegna in corso rilasciata da altri -> rider che l'aveva (I2 della revisione del Blocco C).
-- Tipo distinto da delivery_cancelled: l'ordine non è annullato, è stato riassegnato (l'app rider
-- toglie la consegna dalle sue e non la porta). auth.uid() è l'autore (release_delivery è
-- security definer ma auth.uid() legge il JWT della richiesta); senza utente (SQL) si avvisa.
-- ---------------------------------------------------------------------------
create function public.enqueue_delivery_released_push() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is not distinct from old.rider_id then
    return null; -- rilascio volontario del rider: lo sa già
  end if;
  begin
    insert into public.notifications_outbox (user_id, app, kind, payload)
    select old.rider_id, 'rider', 'delivery_released', jsonb_build_object('order_id', new.id)
     where exists (select 1 from public.push_tokens t where t.user_id = old.rider_id and t.app = 'rider');
  exception when others then
    raise warning 'enqueue_delivery_released_push: avviso al rider per l''ordine % non accodato (SQLSTATE %)', new.id, sqlstate;
  end;
  return null;
end $$;
revoke all on function public.enqueue_delivery_released_push() from public, anon, authenticated, service_role;
create trigger orders_delivery_released_push
  after update of rider_id on public.orders
  for each row
  when (old.rider_id is not null and new.rider_id is null and old.status = 'in_consegna' and new.status = 'pronto')
  execute function public.enqueue_delivery_released_push();

-- ---------------------------------------------------------------------------
-- Indici: limite delle promozioni (ultime 24 h per cliente) e dedup di delivery_available
-- ---------------------------------------------------------------------------
create index notifications_outbox_campaign_promo_idx on public.notifications_outbox (user_id, created_at)
  where kind = 'campaign_promotion';
create index notifications_outbox_delivery_available_idx on public.notifications_outbox ((payload ->> 'order_id'), user_id)
  where kind = 'delivery_available';

-- ---------------------------------------------------------------------------
-- Mittente: chiusura DEFINITIVA di un messaggio preso (tipo sconosciuto a send-push, app o
-- payload incoerenti): failed_at = now() subito, senza altri tentativi, con il motivo in
-- last_error (troncato a 500). Stesso gettone di finish_outbox (id + attempts della presa, riga
-- presa e non chiusa); altrimenti false senza modifiche. Solo service_role.
-- ---------------------------------------------------------------------------
create function public.fail_outbox(p_id uuid, p_attempts int, p_error text) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  update public.notifications_outbox q
     set failed_at = now(), locked_until = null, last_error = left(p_error, 500)
   where q.id = p_id and q.attempts = p_attempts and q.locked_until is not null and q.sent_at is null and q.failed_at is null;
  return found;
end $$;
revoke all on function public.fail_outbox(uuid, int, text) from public, anon, authenticated, service_role;
grant execute on function public.fail_outbox(uuid, int, text) to service_role;

-- ---------------------------------------------------------------------------
-- Privilegi minimi di service_role (M10). La service role key la usa solo send-push: legge
-- push_tokens (token e consenso) e ne cancella i token non validi, legge e chiude la coda (colonne
-- di stato, funzioni claim/finish/fail_outbox) e legge lo STATO degli ordini (avvisi obsoleti).
-- Tutto il resto le viene tolto, compresi i privilegi di default che Supabase concede sulle tabelle
-- nuove dello schema public (insert/update/delete/truncate su menu, ordini, profili, turni…) e i
-- grant di lettura di 0007 su profili, righe e sedi (i testi si compongono dal solo payload).
-- Privilegi di default (M12): per il ruolo che esegue le migrazioni (postgres su Supabase) le
-- tabelle, sequenze e funzioni NUOVE di public non danno più nulla a service_role; i grant
-- servono espliciti. Supabase definisce gli stessi default anche per supabase_admin: se il ruolo
-- delle migrazioni non può modificarli (non ne è membro) resta un WARNING e vale la regola: ogni
-- migrazione futura fa revoke all … from service_role sugli oggetti nuovi (verificato dal test di
-- catalogo di 14 sulle tabelle di public).
-- ---------------------------------------------------------------------------
alter default privileges in schema public revoke all on tables from service_role;
alter default privileges in schema public revoke all on sequences from service_role;
alter default privileges in schema public revoke all on functions from service_role;
do $$
begin
  if exists (select 1 from pg_catalog.pg_roles where rolname = 'supabase_admin') and current_user <> 'supabase_admin' then
    begin
      execute 'alter default privileges for role supabase_admin in schema public revoke all on tables from service_role';
      execute 'alter default privileges for role supabase_admin in schema public revoke all on sequences from service_role';
      execute 'alter default privileges for role supabase_admin in schema public revoke all on functions from service_role';
    exception when others then
      raise warning 'privilegi di default di supabase_admin non modificabili (SQLSTATE %): le migrazioni future revocano a mano', sqlstate;
    end;
  end if;
end $$;
do $$
declare
  t record;
begin
  for t in select c.relname from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid = c.relnamespace
            where n.nspname = 'public' and c.relkind in ('r', 'p', 'v', 'm')
  loop
    execute format('revoke all on public.%I from service_role', t.relname);
  end loop;
end $$;
-- anche le sequenze già esistenti (oggi nessuna in public: difesa per coerenza, M10 di §19)
revoke all on all sequences in schema public from service_role;
grant select, delete on public.push_tokens to service_role;
grant select on public.notifications_outbox to service_role;
grant update (sent_at, failed_at, attempts, last_error, next_attempt_at, locked_until) on public.notifications_outbox to service_role;
grant select (id, status) on public.orders to service_role;

-- ---------------------------------------------------------------------------
-- Job pg_cron 'campaign-batches' ogni minuto: avvia le campagne programmate e accoda i lotti
-- successivi (run_campaign_batches, 0015). Stesso schema guardato di 0007/0013: in locale pg_cron
-- non c'è e non succede nulla.
-- IMPORTANTE: dopo aver attivato pg_cron in un secondo tempo eseguire, oltre a
-- schedule_push_jobs() e schedule_rider_location_jobs(), anche  select public.schedule_campaign_jobs();
-- Senza questo job le campagne programmate non partono e quelle con più di 500 destinatari si
-- fermano al primo lotto (stato 'sending').
-- ---------------------------------------------------------------------------
create function public.schedule_campaign_jobs_cron() returns int
language plpgsql security definer set search_path = '' as $$
begin
  execute 'select cron.unschedule(j.jobid) from cron.job j where j.jobname = $1' using 'campaign-batches';
  execute 'select cron.schedule($1, $2, $3)' using 'campaign-batches', '* * * * *', 'select public.run_campaign_batches()';
  return 1;
end $$;
revoke all on function public.schedule_campaign_jobs_cron() from public, anon, authenticated, service_role;

create function public.schedule_campaign_jobs() returns text
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from pg_catalog.pg_available_extensions where name = 'pg_cron') then
    return 'pg_cron non disponibile: nessun job';
  end if;
  begin
    create extension if not exists pg_cron;
  exception when others then
    raise warning 'schedule_campaign_jobs: pg_cron non attivabile (SQLSTATE %): nessun job', sqlstate;
    return 'pg_cron non attivabile: nessun job';
  end;
  return 'job pianificati: ' || public.schedule_campaign_jobs_cron();
end $$;
revoke all on function public.schedule_campaign_jobs() from public, anon, authenticated, service_role;
select public.schedule_campaign_jobs();
