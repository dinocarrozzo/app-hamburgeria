-- 0007 notifiche push (decisions §9, §9.1): accodamento per lo staff dei nuovi ordini e dei
-- rinvii degli ordini non visti, funzioni del mittente (Edge Function send-push, service_role),
-- grant espliciti a service_role, cablaggio pg_cron/pg_net protetto.
--
-- Il database NON invia nulla: scrive in notifications_outbox. send-push (Task 8b) prende i
-- messaggi con claim_outbox_batch, risolve i token push_tokens dell'app del messaggio, invia con
-- FCM e chiude ogni messaggio con finish_outbox. Viene svegliata (1) subito, dal trigger su
-- notifications_outbox, e (2) ogni minuto dal job push-outbox-drain (ritenti).
--
-- Impostazioni (tutte facoltative: se mancano o sono vuote non succede nulla, nessun errore):
--   app.settings.functions_url           es. https://<progetto>.supabase.co/functions/v1
--   app.settings.webhook_secret          lo stesso valore del secret WEBHOOK_SECRET di send-push
--   app.settings.unseen_reminder_minutes soglia dei rinvii in minuti (intero 1..1440; vuota o non
--                                        valida -> 5, vedi unseen_reminder_minutes())
-- Dopo averle impostate (o dopo aver attivato pg_cron/pg_net) eseguire select public.schedule_push_jobs();
-- (vedi in fondo).
-- Si impostano con:
--   alter database postgres set "app.settings.functions_url" = 'https://<progetto>.supabase.co/functions/v1';
--   alter database postgres set "app.settings.webhook_secret" = '<segreto>';
-- Alternativa se ALTER DATABASE non è consentito (progetti Supabase recenti): Supabase Vault.
--   select vault.create_secret('<segreto>', 'webhook_secret');
--   select vault.create_secret('https://<progetto>.supabase.co/functions/v1', 'functions_url');
-- e in request_push_drain leggere i valori con
--   (select decrypted_secret from vault.decrypted_secrets where name = 'webhook_secret')
-- al posto di current_setting(...) (ridefinire la funzione con create or replace, stessa firma).

-- ---------------------------------------------------------------------------
-- Destinatari dei messaggi per lo staff di una sede: ogni admin e ogni staff della sede, purché
-- abbia almeno un token app='staff' (senza token il messaggio non arriverebbe a nessuno). Un
-- utente con più token riceve una sola riga (send-push la manda a tutti i suoi token).
-- Interna: nessun client la esegue.
-- ---------------------------------------------------------------------------
create function public.push_staff_recipients(p_location_id uuid) returns setof uuid
language sql stable security definer set search_path = '' as $$
  select p.id
    from public.profiles p
   where (p.role = 'admin' or (p.role = 'staff' and p.location_id = p_location_id))
     and exists (select 1 from public.push_tokens t where t.user_id = p.id and t.app = 'staff')
$$;
revoke all on function public.push_staff_recipients(uuid) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Nuovo ordine -> un messaggio 'new_order' (app 'staff') per ogni destinatario, e
-- last_alert_at = now() sull'ordine.
-- CONSTRAINT TRIGGER DIFFERITO: place_order inserisce le righe (order_items) DOPO la riga
-- dell'ordine; un trigger normale vedrebbe items_count = 0. Differito, gira al commit della
-- transazione di place_order, quando le righe esistono.
-- Un errore qui non deve MAI far fallire la creazione dell'ordine (al commit annullerebbe tutta
-- la transazione): il corpo è in un blocco con gestione d'eccezione che emette solo un WARNING
-- (senza dati personali). Se fallisce, nulla viene accodato e last_alert_at resta nullo: il
-- rinvio (enqueue_unseen_order_reminders) recupera l'ordine dopo la soglia.
-- ---------------------------------------------------------------------------
create function public.enqueue_new_order_push() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v record;
begin
  begin
    select o.id, o.location_id, l.name as location_name, o.type, o.time_mode, o.requested_time, o.total,
           (select count(*) from public.order_items i where i.order_id = o.id) as items_count
      into v
      from public.orders o
      join public.locations l on l.id = o.location_id
     where o.id = new.id;
    if found then
      insert into public.notifications_outbox (user_id, app, kind, payload)
      select r.user_id, 'staff', 'new_order',
             jsonb_build_object('order_id', v.id, 'location_id', v.location_id, 'location_name', v.location_name,
                                'type', v.type, 'items_count', v.items_count, 'time_mode', v.time_mode,
                                'requested_time', v.requested_time, 'total', v.total)
        from public.push_staff_recipients(v.location_id) as r(user_id);
      update public.orders set last_alert_at = now() where id = v.id;
    end if;
  exception when others then
    raise warning 'enqueue_new_order_push: avviso del nuovo ordine % non accodato (SQLSTATE %)', new.id, sqlstate;
  end;
  return null;
end $$;
revoke all on function public.enqueue_new_order_push() from public, anon, authenticated, service_role;

create constraint trigger orders_new_order_push
  after insert on public.orders
  deferrable initially deferred
  for each row execute function public.enqueue_new_order_push();

-- ---------------------------------------------------------------------------
-- Rinvii: per ogni ordine 'nuovo' non avvisato da almeno p_minutes minuti
-- (coalesce(last_alert_at, created_at)) in una sede aperta adesso, accoda 'order_unseen'
-- (app 'staff') agli stessi destinatari del nuovo ordine e aggiorna last_alert_at.
-- Restituisce il numero di ordini avvisati; una seconda chiamata nella stessa finestra
-- restituisce 0. TETTO: al massimo 6 rinvii per ordine (decisions §13). Si contano le righe order_unseen
-- già accodate per quell'ordine, in qualsiasi stato, per destinatario (un rinvio genera una riga per
-- destinatario: si prende il massimo fra i destinatari, quindi 6 righe di uno stesso utente = 6
-- rinvii). Un ordine al tetto non accoda nulla, non conta nel risultato, ma last_alert_at avanza
-- comunque: la scansione non lo rivaluta a ogni minuto, solo a ogni finestra. Le righe bloccate (es. un'accettazione in corso) vengono saltate e riprese al
-- giro successivo. Chiamata dal cron (enqueue-unseen-order-reminders) o da service_role.
-- ---------------------------------------------------------------------------
create function public.enqueue_unseen_order_reminders(p_minutes int) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v record;
  v_count int := 0;
  v_cap constant int := 6;
  v_sent int;
begin
  if p_minutes is null or p_minutes <= 0 then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'p_minutes deve essere un intero > 0';
  end if;
  for v in
    select o.id, o.location_id, l.name as location_name, o.type, o.created_at
      from public.orders o
      join public.locations l on l.id = o.location_id
     where o.status = 'nuovo'
       and coalesce(o.last_alert_at, o.created_at) <= now() - make_interval(mins => p_minutes)
       and public.opening_hours_contains(l.opening_hours, now())
     order by o.created_at, o.id
     for update of o skip locked
  loop
    select coalesce(max(c.n), 0) into v_sent
      from (select count(*) as n
              from public.notifications_outbox q
             where q.kind = 'order_unseen' and q.payload ->> 'order_id' = v.id::text
             group by q.user_id) c;
    if v_sent >= v_cap then
      update public.orders set last_alert_at = now() where id = v.id;
      continue;
    end if;
    insert into public.notifications_outbox (user_id, app, kind, payload)
    select r.user_id, 'staff', 'order_unseen',
           jsonb_build_object('order_id', v.id, 'location_id', v.location_id, 'location_name', v.location_name,
                              'type', v.type,
                              'minutes_waiting', floor(extract(epoch from now() - v.created_at) / 60)::int)
      from public.push_staff_recipients(v.location_id) as r(user_id);
    update public.orders set last_alert_at = now() where id = v.id;
    v_count := v_count + 1;
  end loop;
  return v_count;
end $$;
revoke all on function public.enqueue_unseen_order_reminders(int) from public, anon, authenticated, service_role;
grant execute on function public.enqueue_unseen_order_reminders(int) to service_role;

-- ---------------------------------------------------------------------------
-- Mittente: prende fino a p_limit (1..100; null -> 50) messaggi da inviare, i più vecchi prima:
-- non inviati, non falliti, attempts < 5, next_attempt_at <= now(), non bloccati (locked_until
-- nullo o passato). FOR UPDATE SKIP LOCKED: due mittenti concorrenti non prendono la stessa riga.
-- Ogni riga presa: locked_until = now() + 2 minuti (finestra in cui nessun altro la riprende se
-- il mittente muore), attempts + 1. Restituisce le righe aggiornate in ordine di created_at.
-- Il valore di attempts restituito è il GETTONE della presa: finish_outbox lo richiede, così una
-- chiusura in ritardo (presa scaduta e ripresa da un altro mittente) non tocca la presa nuova.
-- Prima di prendere, abbandona (failed_at = now()) i messaggi che hanno già esaurito i 5
-- tentativi senza esito e la cui presa è scaduta: un mittente che muore o va in timeout senza
-- chiamare finish_outbox non può far ritentare un messaggio all'infinito (e il messaggio
-- abbandonato rientra nella pulizia dei 30 giorni).
-- ---------------------------------------------------------------------------
create function public.claim_outbox_batch(p_limit int default 50) returns setof public.notifications_outbox
language plpgsql security definer set search_path = '' as $$
begin
  update public.notifications_outbox q
     set failed_at = now(),
         locked_until = null,
         last_error = coalesce(q.last_error, 'max attempts reached without result')
   where q.id in (
     select x.id from public.notifications_outbox x
      where x.sent_at is null and x.failed_at is null and x.attempts >= 5
        and (x.locked_until is null or x.locked_until < now())
      for update skip locked);

  return query
  with picked as (
    select q.id
      from public.notifications_outbox q
     where q.sent_at is null
       and q.failed_at is null
       and q.attempts < 5
       and q.next_attempt_at <= now()
       and (q.locked_until is null or q.locked_until < now())
     order by q.created_at, q.id
     limit greatest(1, least(coalesce(p_limit, 50), 100))
     for update skip locked
  ), claimed as (
    update public.notifications_outbox q
       set locked_until = now() + interval '2 minutes',
           attempts = q.attempts + 1
      from picked
     where q.id = picked.id
    returning q.*
  )
  select * from claimed c order by c.created_at, c.id;
end $$;
revoke all on function public.claim_outbox_batch(int) from public, anon, authenticated, service_role;
grant execute on function public.claim_outbox_batch(int) to service_role;

-- Mittente: chiude un messaggio preso con claim_outbox_batch. p_attempts è il gettone della
-- presa (il valore di attempts restituito dal claim): la riga cambia solo se id E attempts
-- coincidono, la riga è presa (locked_until non nullo, anche se la presa è già scaduta ma nessuno
-- l'ha ripresa) e non è già inviata o fallita; una seconda chiusura con lo stesso gettone non fa
-- nulla. Una chiusura in ritardo di un mittente la cui presa è scaduta (e la riga è stata ripresa
-- da un altro, attempts + 1) restituisce false e non tocca nulla: non può sbloccare la presa del
-- nuovo mittente.
-- p_ok -> sent_at = now(), blocco ed errore azzerati. Errore -> last_error (troncato a 500
-- caratteri), sblocco; con attempts >= 5 il messaggio è abbandonato (failed_at = now()),
-- altrimenti si ritenta a now() + p_retry_in_seconds (0..86400, null -> 60).
-- Restituisce true solo se una riga è stata aggiornata. p_ok null -> invalid_request.
create function public.finish_outbox(p_id uuid, p_attempts int, p_ok boolean, p_error text default null, p_retry_in_seconds int default null)
returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if p_ok is null then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'p_ok obbligatorio';
  end if;
  if p_ok then
    update public.notifications_outbox q
       set sent_at = now(), locked_until = null, last_error = null
     where q.id = p_id and q.attempts = p_attempts and q.locked_until is not null and q.sent_at is null and q.failed_at is null;
  else
    update public.notifications_outbox q
       set last_error = left(p_error, 500),
           locked_until = null,
           failed_at = case when q.attempts >= 5 then now() end,
           next_attempt_at = case when q.attempts >= 5 then q.next_attempt_at
                                  else now() + make_interval(secs => greatest(0, least(coalesce(p_retry_in_seconds, 60), 86400))) end
     where q.id = p_id and q.attempts = p_attempts and q.locked_until is not null and q.sent_at is null and q.failed_at is null;
  end if;
  return found;
end $$;
revoke all on function public.finish_outbox(uuid, int, boolean, text, int) from public, anon, authenticated, service_role;
grant execute on function public.finish_outbox(uuid, int, boolean, text, int) to service_role;

-- Soglia dei rinvii dall'impostazione app.settings.unseen_reminder_minutes: intero 1..1440
-- (spazi ammessi attorno); vuota, assente o non valida -> 5. Non solleva mai: il cast avviene
-- solo su un valore già validato (al più 4 cifre). Usata dal job enqueue-unseen-order-reminders.
create function public.unseen_reminder_minutes() returns int
language plpgsql stable security definer set search_path = '' as $$
declare
  v_digits text := substring(current_setting('app.settings.unseen_reminder_minutes', true) from '^\s*([0-9]{1,4})\s*$');
begin
  if v_digits is not null and v_digits::int between 1 and 1440 then
    return v_digits::int;
  end if;
  return 5;
end $$;
revoke all on function public.unseen_reminder_minutes() from public, anon, authenticated, service_role;
grant execute on function public.unseen_reminder_minutes() to service_role;

-- ---------------------------------------------------------------------------
-- Grant espliciti a service_role (send-push usa la service role key). Non ci si affida ai
-- privilegi di default: sui progetti nuovi l'auto-esposizione delle tabelle può essere
-- disattivata. Su push_tokens e notifications_outbox si parte da zero (revoke) e si concede solo
-- ciò che serve al mittente: leggere i token e cancellare quelli non validi (UNREGISTERED);
-- leggere la coda e aggiornarne solo le colonne di stato (l'accodamento passa dalle funzioni).
-- Lettura di profili, ordini, righe e sedi per comporre i testi.
-- I client (anon, authenticated) non hanno alcun privilegio sulla coda.
-- ---------------------------------------------------------------------------
revoke all on public.push_tokens from service_role;
grant select, delete on public.push_tokens to service_role;
revoke all on public.notifications_outbox from public, anon, authenticated, service_role;
grant select on public.notifications_outbox to service_role;
grant update (sent_at, failed_at, attempts, last_error, next_attempt_at, locked_until) on public.notifications_outbox to service_role;
grant select on public.profiles, public.orders, public.order_items, public.locations to service_role;

-- ---------------------------------------------------------------------------
-- Sveglia send-push: POST a <functions_url>/send-push con l'header x-webhook-secret tramite
-- pg_net. Non fa nulla (false, nessun errore) se le impostazioni mancano/sono vuote o se pg_net
-- non è installato. La chiamata è dinamica (execute) così la funzione si crea anche senza pg_net.
-- pg_net accoda la richiesta in una tabella: parte solo dopo il commit della transazione.
-- Timeout 30 s: la chiamata è asincrona (nessuno la attende) e send-push può lavorare fino al suo
-- budget di tempo (20 s + l'ultima riga).
-- Interna: la usano il trigger qui sotto e il job push-outbox-drain.
-- ---------------------------------------------------------------------------
create function public.request_push_drain(p_reason text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_url text := nullif(btrim(current_setting('app.settings.functions_url', true)), '');
  v_secret text := nullif(btrim(current_setting('app.settings.webhook_secret', true)), '');
begin
  if v_url is null or v_secret is null then
    return false;
  end if;
  if to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is null then
    return false;
  end if;
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := $4)'
    using rtrim(v_url, '/') || '/send-push',
          jsonb_build_object('reason', p_reason),
          jsonb_build_object('Content-Type', 'application/json', 'x-webhook-secret', v_secret),
          30000;
  return true;
end $$;
revoke all on function public.request_push_drain(text) from public, anon, authenticated, service_role;

-- Job push-outbox-drain: sveglia send-push solo se c'è almeno un messaggio prendibile (da
-- inviare, scaduto il ritento, non bloccato, tentativi non esauriti) oppure uno da abbandonare
-- (tentativi esauriti, presa scaduta: lo marca il claim). Niente chiamate HTTP a vuoto.
create function public.cron_push_drain() returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.notifications_outbox q
              where q.sent_at is null and q.failed_at is null and q.next_attempt_at <= now()
                and (q.locked_until is null or q.locked_until < now())) then
    return public.request_push_drain('cron');
  end if;
  return false;
end $$;
revoke all on function public.cron_push_drain() from public, anon, authenticated, service_role;

-- Dopo ogni insert in coda (una volta per istruzione, solo se ha inserito righe) sveglia
-- send-push: niente Database Webhook da configurare a mano. Una chiamata che fallisce non blocca
-- mai l'insert (WARNING); i messaggi restano in coda per il job del minuto.
create function public.notify_push_sender() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from inserted) then
    perform public.request_push_drain('outbox_insert');
  end if;
  return null;
exception when others then
  raise warning 'notify_push_sender: sveglia di send-push non riuscita (SQLSTATE %)', sqlstate;
  return null;
end $$;
revoke all on function public.notify_push_sender() from public, anon, authenticated, service_role;

create trigger notifications_outbox_notify_sender
  after insert on public.notifications_outbox
  referencing new table as inserted
  for each statement execute function public.notify_push_sender();

-- Pulizia giornaliera della coda: messaggi inviati o falliti da più di 30 giorni (quelli ancora
-- da inviare restano). Restituisce le righe cancellate. Interna (job push-outbox-cleanup).
create function public.cleanup_notifications_outbox() returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_count int;
begin
  delete from public.notifications_outbox
   where sent_at < now() - interval '30 days'
      or failed_at < now() - interval '30 days';
  get diagnostics v_count = row_count;
  return v_count;
end $$;
revoke all on function public.cleanup_notifications_outbox() from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Job pg_cron (solo se l'estensione è disponibile: in locale non c'è e non succede nulla).
--   enqueue-unseen-order-reminders  ogni minuto  (solo pg_cron; soglia da unseen_reminder_minutes())
--   push-outbox-drain               ogni minuto  (pg_cron + pg_net; senza impostazioni o senza
--                                                 messaggi in coda non fa nulla)
--   cron-run-details-cleanup        ogni giorno  cron.job_run_details più vecchio di 7 giorni
--   push-outbox-cleanup             ogni giorno  coda inviata/fallita da più di 30 giorni
-- IMPORTANTE: la migrazione pianifica i job solo se pg_cron è disponibile in quel momento. Dopo
-- aver attivato pg_cron e/o pg_net in un secondo tempo (Dashboard > Database > Extensions)
-- eseguire di nuovo, da SQL editor:
--   select public.schedule_push_jobs();
-- (idempotente). Le impostazioni app.settings.* invece si leggono a ogni esecuzione dei job:
-- cambiarle non richiede di ripianificare, ma rieseguire la funzione non fa danni.
--
-- schedule_push_jobs_cron(p_with_net) è il corpo (unschedule + schedule, chiamate dinamiche
-- così si crea anche senza lo schema cron); schedule_push_jobs() la guardia sulle estensioni.
-- Interne: solo la migrazione (o l'amministratore da SQL) le esegue.
-- ---------------------------------------------------------------------------
create function public.schedule_push_jobs_cron(p_with_net boolean) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_jobs text[] := array['enqueue-unseen-order-reminders', 'push-outbox-drain', 'cron-run-details-cleanup', 'push-outbox-cleanup'];
  v_count int := 3;
begin
  -- idempotente: prima si tolgono i job con gli stessi nomi (anche push-outbox-drain se pg_net
  -- non c'è più), poi si ricreano
  execute 'select cron.unschedule(j.jobid) from cron.job j where j.jobname = any($1)' using v_jobs;

  execute 'select cron.schedule($1, $2, $3)' using
    'enqueue-unseen-order-reminders', '* * * * *',
    'select public.enqueue_unseen_order_reminders(public.unseen_reminder_minutes())';
  if coalesce(p_with_net, false) then
    execute 'select cron.schedule($1, $2, $3)' using
      'push-outbox-drain', '* * * * *', 'select public.cron_push_drain()';
    v_count := 4;
  end if;
  execute 'select cron.schedule($1, $2, $3)' using
    'cron-run-details-cleanup', '17 3 * * *', $job$delete from cron.job_run_details where end_time < now() - interval '7 days'$job$;
  execute 'select cron.schedule($1, $2, $3)' using
    'push-outbox-cleanup', '27 3 * * *', 'select public.cleanup_notifications_outbox()';
  return v_count;
end $$;
revoke all on function public.schedule_push_jobs_cron(boolean) from public, anon, authenticated, service_role;

create function public.schedule_push_jobs() returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_net boolean := exists (select 1 from pg_catalog.pg_available_extensions where name = 'pg_net');
  v_count int;
begin
  if not exists (select 1 from pg_catalog.pg_available_extensions where name = 'pg_cron') then
    return 'pg_cron non disponibile: nessun job';
  end if;
  begin
    create extension if not exists pg_cron;
  exception when others then
    raise warning 'schedule_push_jobs: pg_cron non attivabile (SQLSTATE %): nessun job', sqlstate;
    return 'pg_cron non attivabile: nessun job';
  end;
  if v_net then
    begin
      create extension if not exists pg_net;
    exception when others then
      raise warning 'schedule_push_jobs: pg_net non attivabile (SQLSTATE %): niente push-outbox-drain', sqlstate;
      v_net := false;
    end;
  end if;
  v_count := public.schedule_push_jobs_cron(v_net);
  return 'job pianificati: ' || v_count;
end $$;
revoke all on function public.schedule_push_jobs() from public, anon, authenticated, service_role;
select public.schedule_push_jobs();
