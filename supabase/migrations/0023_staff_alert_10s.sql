-- 0023 allarme staff ogni 10 SECONDI (decisions §28, richiesta del titolare dopo la prova sul
-- tablet: «ripetizione troppo lenta, ripeti ogni 10 secondi»).
--
-- Che cosa cambia (il resto di 0007/0016/0022 è IDENTICO):
--  1. Soglia in SECONDI. Nuova impostazione `unseen_reminder_seconds` (app_setting, come le altre:
--     alter database ... set "app.settings.unseen_reminder_seconds" oppure Vault). Intero 10..3600
--     (spazi ammessi attorno); assente, vuota o non valida -> 10. unseen_reminder_seconds() non
--     solleva mai. Il minimo è 10 perché il job gira ogni 10 secondi: un valore più basso non
--     renderebbe più veloci i rinvii; un valore non multiplo di 10 si arrotonda in pratica al
--     multiplo successivo (un rinvio parte solo a un giro del job).
--     L'impostazione `unseen_reminder_minutes` (0007/0018) NON è più letta dai job: resta
--     unseen_reminder_minutes() solo per compatibilità (nessun client la usa) e la firma
--     enqueue_unseen_order_reminders(p_minutes) resta valida, con lo stesso significato: ora è un
--     involucro che chiama la versione in secondi con p_minutes * 60 (API e test esistenti invariati).
--  2. enqueue_unseen_order_reminders_seconds(p_seconds, p_tolerance_seconds default 0): il corpo di
--     0022 con la soglia in secondi e il TETTO ALZATO da 60 a 360 rinvii per ordine (circa un'ora a
--     10 s). p_tolerance_seconds (il job passa 2) fa scattare il rinvio quando sono trascorsi almeno
--     p_seconds - tolleranza secondi: i giri di pg_cron hanno un'incertezza di circa un secondo e
--     senza tolleranza un giro in anticipo di 10 ms saltava il rinvio fino al giro successivo
--     (rinvio ogni 20 s invece di 10). Chiamata dal cron o da service_role; stessi privilegi.
--  3. Job pg_cron `enqueue-unseen-order-reminders` e `push-outbox-drain` ogni '10 seconds'
--     (sintassi di pg_cron >= 1.5, qui 1.6.4). schedule_push_jobs_cron è ridefinita: stessi quattro
--     job, stessi nomi, unschedule + schedule (idempotente). Se pg_cron rifiutasse la sintassi dei
--     secondi (versione vecchia) si ricade su '* * * * *' con un WARNING invece di far fallire
--     la migrazione: la soglia in secondi allora vale comunque al minuto.
--     Alla fine la migrazione rilancia schedule_push_jobs() (idempotente; senza pg_cron non fa
--     nulla): sul database vero i due job passano a 10 secondi senza altri passi.
--
-- Sovrapposizioni (verificate in lettura, nessun lock nuovo):
--  - Rinvii: for update of o skip locked + last_alert_at aggiornato nella stessa transazione:
--    due giri concorrenti non avvisano due volte lo stesso ordine (il secondo salta la riga
--    bloccata o, a transazione conclusa, non la trova più eleggibile). pg_cron non dovrebbe far partire una
--    nuova esecuzione dello stesso job mentre la precedente è in corso (da confermare in staging).
--  - Drain: cron_push_drain chiama send-push solo se c'è una riga prendibile; claim_outbox_batch
--    prende le righe con for update skip locked e le tiene per 2 minuti (locked_until), quindi più
--    send-push contemporanei (trigger all'insert + job ogni 10 s) non inviano la stessa riga due
--    volte; una riga in lavorazione non è «prendibile» e non scatena altre chiamate HTTP.
--  - Costo: due job x 8 640 giri al giorno; la tabella cron.job_run_details cresce di circa 17 000
--    righe al giorno e il job cron-run-details-cleanup (7 giorni, invariato) la tiene a ~120 000.

-- ---------------------------------------------------------------------------
-- Soglia dei rinvii in secondi (10..3600; ripiego 10). Mai errori.
-- ---------------------------------------------------------------------------
create function public.unseen_reminder_seconds() returns int
language plpgsql stable security definer set search_path = '' as $$
declare
  v_digits text := substring(public.app_setting('unseen_reminder_seconds') from '^\s*([0-9]{1,4})\s*$');
begin
  if v_digits is not null and v_digits::int between 10 and 3600 then
    return v_digits::int;
  end if;
  return 10;
end $$;
revoke all on function public.unseen_reminder_seconds() from public, anon, authenticated, service_role;
grant execute on function public.unseen_reminder_seconds() to service_role;

-- ---------------------------------------------------------------------------
-- Rinvii in secondi: per ogni ordine 'nuovo' non avvisato da almeno p_seconds - tolleranza secondi
-- (coalesce(last_alert_at, created_at)) in una sede aperta adesso, accoda 'order_unseen' (app
-- 'staff') agli stessi destinatari del nuovo ordine e aggiorna last_alert_at. Restituisce il numero
-- di ordini avvisati. TETTO: al massimo 360 rinvii per ordine (v_cap; 0022 ne ammetteva 60), contati
-- come in 0007/0022 (righe order_unseen già accodate, in qualsiasi stato, per destinatario: massimo
-- fra i destinatari); un ordine al tetto non accoda nulla, non conta nel risultato, ma last_alert_at
-- avanza comunque. Le righe bloccate vengono saltate e riprese al giro successivo.
-- p_seconds > 0; 0 <= p_tolerance_seconds < p_seconds (altrimenti invalid_request).
-- ---------------------------------------------------------------------------
create function public.enqueue_unseen_order_reminders_seconds(p_seconds int, p_tolerance_seconds int default 0) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v record;
  v_count int := 0;
  v_cap constant int := 360;
  v_sent int;
begin
  if p_seconds is null or p_seconds <= 0 then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'p_seconds deve essere un intero > 0';
  end if;
  if p_tolerance_seconds is null or p_tolerance_seconds < 0 or p_tolerance_seconds >= p_seconds then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'p_tolerance_seconds deve essere >= 0 e < p_seconds';
  end if;
  for v in
    select o.id, o.location_id, l.name as location_name, o.type, o.created_at
      from public.orders o
      join public.locations l on l.id = o.location_id
     where o.status = 'nuovo'
       and coalesce(o.last_alert_at, o.created_at) <= now() - make_interval(secs => p_seconds - p_tolerance_seconds)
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
revoke all on function public.enqueue_unseen_order_reminders_seconds(int, int) from public, anon, authenticated, service_role;
grant execute on function public.enqueue_unseen_order_reminders_seconds(int, int) to service_role;

-- ---------------------------------------------------------------------------
-- API esistente (0007/0022): soglia in minuti, ora involucro della versione in secondi.
-- Stessa firma, stesso errore invalid_request per p_minutes <= 0, stessi privilegi. Il tetto è
-- quello nuovo (360). p_minutes è limitato a 100 000 (circa 69 giorni) per non sforare l'intero.
-- ---------------------------------------------------------------------------
create or replace function public.enqueue_unseen_order_reminders(p_minutes int) returns int
language plpgsql security definer set search_path = '' as $$
begin
  if p_minutes is null or p_minutes <= 0 then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'p_minutes deve essere un intero > 0';
  end if;
  return public.enqueue_unseen_order_reminders_seconds(least(p_minutes, 100000) * 60, 0);
end $$;
revoke all on function public.enqueue_unseen_order_reminders(int) from public, anon, authenticated, service_role;
grant execute on function public.enqueue_unseen_order_reminders(int) to service_role;

-- ---------------------------------------------------------------------------
-- Pianificazione: stessi job di 0007, i primi due ogni 10 secondi. cron_schedule_every_10s prova
-- '10 seconds' e, se pg_cron non la accetta, ricade su ogni minuto con un WARNING. Interna.
-- ---------------------------------------------------------------------------
create function public.cron_schedule_every_10s(p_name text, p_command text) returns text
language plpgsql security definer set search_path = '' as $$
begin
  begin
    execute 'select cron.schedule($1, $2, $3)' using p_name, '10 seconds', p_command;
    return '10 seconds';
  exception when others then
    raise warning 'cron_schedule_every_10s: pg_cron non accetta "10 seconds" per % (SQLSTATE %): ripiego su ogni minuto', p_name, sqlstate;
  end;
  execute 'select cron.schedule($1, $2, $3)' using p_name, '* * * * *', p_command;
  return '* * * * *';
end $$;
revoke all on function public.cron_schedule_every_10s(text, text) from public, anon, authenticated, service_role;

create or replace function public.schedule_push_jobs_cron(p_with_net boolean) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_jobs text[] := array['enqueue-unseen-order-reminders', 'push-outbox-drain', 'cron-run-details-cleanup', 'push-outbox-cleanup'];
  v_count int := 3;
begin
  -- idempotente: prima si tolgono i job con gli stessi nomi (anche push-outbox-drain se pg_net
  -- non c'è più), poi si ricreano
  execute 'select cron.unschedule(j.jobid) from cron.job j where j.jobname = any($1)' using v_jobs;

  perform public.cron_schedule_every_10s('enqueue-unseen-order-reminders',
    'select public.enqueue_unseen_order_reminders_seconds(public.unseen_reminder_seconds(), 2)');
  if coalesce(p_with_net, false) then
    perform public.cron_schedule_every_10s('push-outbox-drain', 'select public.cron_push_drain()');
    v_count := 4;
  end if;
  execute 'select cron.schedule($1, $2, $3)' using
    'cron-run-details-cleanup', '17 3 * * *', $job$delete from cron.job_run_details where end_time < now() - interval '7 days'$job$;
  execute 'select cron.schedule($1, $2, $3)' using
    'push-outbox-cleanup', '27 3 * * *', 'select public.cleanup_notifications_outbox()';
  return v_count;
end $$;
revoke all on function public.schedule_push_jobs_cron(boolean) from public, anon, authenticated, service_role;

-- Ripianifica adesso (idempotente; senza pg_cron non fa nulla e non dà errore).
select public.schedule_push_jobs();
