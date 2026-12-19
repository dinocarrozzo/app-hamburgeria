-- 0025 avvisi ai rider e turni dimenticati (Fase 3, Blocco A; piano A3-A4, decisions §31).
--
--   1. Rinvii «consegna ancora libera» (delivery_waiting, app 'rider'): finché una consegna resta
--      'pronto' senza rider, ogni unclaimed_reminder_seconds (impostazione, 10..3600, ripiego 45 =
--      durata della sirena rider) si accoda un rinvio a OGNI rider con turno aperto nella sede
--      dell'ordine e un token 'rider'. Risolve anche M9 di §17.2: chi apre il turno dopo che
--      l'ordine è pronto viene avvisato al giro successivo. Tetto: 120 rinvii per rider e ordine.
--      Job 'enqueue-unclaimed-delivery-reminders' ogni 10 s con tolleranza 2 s (come §28).
--   2. Chiusura dei turni dimenticati: close_stale_shifts() chiude i turni aperti da più di
--      shift_auto_close_hours (4..48, ripiego 14) SENZA consegne in corso. Job 'rider-stale-shifts'
--      ogni 15 minuti. Nessuna notifica (l'app avvisa a 12 ore, piano D16).
--
-- Pianificazione con funzioni proprie (stesso schema guardato di 0013/0016): schedule_push_jobs_cron
-- NON si ridefinisce. IMPORTANTE: dopo aver attivato pg_cron in un secondo tempo eseguire anche
--   select public.schedule_rider_alert_jobs();
-- Nessun privilegio ai client né a service_role: i job girano come proprietario (pg_cron) e
-- send-push non chiama queste funzioni (privilegi minimi, §17.2).

-- ---------------------------------------------------------------------------
-- Colonna: ultimo rinvio accodato per la consegna (null = mai). Si aggiorna solo se il rinvio ha
-- raggiunto almeno un rider: se nessuno è in turno si riprova al giro successivo.
-- ---------------------------------------------------------------------------
alter table public.orders add column rider_alert_at timestamptz;

-- conteggio del tetto (righe delivery_waiting per ordine e rider)
create index notifications_outbox_delivery_waiting_idx on public.notifications_outbox ((payload ->> 'order_id'), user_id)
  where kind = 'delivery_waiting';

-- ---------------------------------------------------------------------------
-- Impostazioni (app_setting, quindi anche Vault). Mai errori.
-- ---------------------------------------------------------------------------
-- Soglia dei rinvii in secondi: intero 10..3600 (spazi ammessi attorno); altrimenti 45.
create function public.unclaimed_reminder_seconds() returns int
language plpgsql stable security definer set search_path = '' as $$
declare
  v_digits text := substring(public.app_setting('unclaimed_reminder_seconds') from '^\s*([0-9]{1,4})\s*$');
begin
  if v_digits is not null and v_digits::int between 10 and 3600 then
    return v_digits::int;
  end if;
  return 45;
end $$;
revoke all on function public.unclaimed_reminder_seconds() from public, anon, authenticated, service_role;

-- Ore dopo cui un turno aperto si chiude da solo: intero 4..48; altrimenti 14.
create function public.shift_auto_close_hours() returns int
language plpgsql stable security definer set search_path = '' as $$
declare
  v_digits text := substring(public.app_setting('shift_auto_close_hours') from '^\s*([0-9]{1,2})\s*$');
begin
  if v_digits is not null and v_digits::int between 4 and 48 then
    return v_digits::int;
  end if;
  return 14;
end $$;
revoke all on function public.shift_auto_close_hours() from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Rinvii: per ogni consegna 'pronto' senza rider non avvisata da almeno soglia - tolleranza secondi
-- (coalesce(rider_alert_at, ready_at, created_at)), accoda 'delivery_waiting' a ogni rider con turno
-- aperto nella sede dell'ordine e un token 'rider' che non ha ancora 120 rinvii per quell'ordine
-- (contate tutte le righe, anche fallite, come §13). Nessun dedup oltre al tetto: è un rinvio.
-- rider_alert_at = now() solo se ha accodato almeno una riga. Restituisce il numero di consegne
-- avvisate. Righe bloccate saltate (skip locked) e riprese al giro dopo: due giri contemporanei non
-- avvisano due volte (il secondo salta la riga o, dopo il commit del primo, la rilegge con
-- rider_alert_at aggiornato e la scarta).
-- p_seconds null = impostazione; altrimenti > 0. 0 <= p_tolerance_seconds < soglia (invalid_request).
-- ---------------------------------------------------------------------------
create function public.enqueue_unclaimed_delivery_reminders(p_seconds int default null, p_tolerance_seconds int default 0)
returns int
language plpgsql security definer set search_path = '' as $$
declare
  v record;
  v_seconds int := coalesce(p_seconds, public.unclaimed_reminder_seconds());
  v_cap constant int := 120;
  v_count int := 0;
  v_rows int;
begin
  if v_seconds <= 0 then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'p_seconds deve essere un intero > 0';
  end if;
  if p_tolerance_seconds is null or p_tolerance_seconds < 0 or p_tolerance_seconds >= v_seconds then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'p_tolerance_seconds deve essere >= 0 e < della soglia';
  end if;
  for v in
    select o.id, o.location_id, coalesce(o.ready_at, o.created_at) as ready
      from public.orders o
     where o.type = 'delivery' and o.status = 'pronto' and o.rider_id is null
       and coalesce(o.rider_alert_at, o.ready_at, o.created_at) <= now() - make_interval(secs => v_seconds - p_tolerance_seconds)
     order by coalesce(o.ready_at, o.created_at), o.id
     for update of o skip locked
  loop
    insert into public.notifications_outbox (user_id, app, kind, payload)
    select s.rider_id, 'rider', 'delivery_waiting',
           jsonb_build_object('order_id', v.id, 'location_id', v.location_id,
                              'minutes_waiting', greatest(0, floor(extract(epoch from now() - v.ready) / 60))::int)
      from public.rider_shifts s
     where s.location_id = v.location_id
       and s.ended_at is null
       and s.rider_id is not null
       and exists (select 1 from public.push_tokens t where t.user_id = s.rider_id and t.app = 'rider')
       and (select count(*) from public.notifications_outbox q
             where q.kind = 'delivery_waiting' and q.payload ->> 'order_id' = v.id::text and q.user_id = s.rider_id) < v_cap;
    get diagnostics v_rows = row_count;
    if v_rows > 0 then
      update public.orders set rider_alert_at = now() where id = v.id;
      v_count := v_count + 1;
    end if;
  end loop;
  return v_count;
end $$;
revoke all on function public.enqueue_unclaimed_delivery_reminders(int, int) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Turni dimenticati: chiude (ended_at = now()) i turni aperti da più di shift_auto_close_hours ore
-- senza consegne 'in_consegna' del turno. Restituisce i turni chiusi.
-- Concorrenza con claim_delivery (che tiene il turno FOR SHARE fino al commit): il turno si prende
-- FOR UPDATE SKIP LOCKED (una presa in corso -> turno saltato, si riprova fra 15 minuti); POI, con
-- il turno bloccato, una nuova istruzione (nuova istantanea in READ COMMITTED) ricontrolla le
-- consegne in corso: una presa confermata fra la lettura e il blocco viene vista e il turno resta
-- aperto. Nessuna nuova presa può iniziare mentre il blocco è tenuto.
-- ---------------------------------------------------------------------------
create function public.close_stale_shifts() returns int
language plpgsql security definer set search_path = '' as $$
declare
  v record;
  v_hours int := public.shift_auto_close_hours();
  v_count int := 0;
begin
  for v in
    select s.id
      from public.rider_shifts s
     where s.ended_at is null
       and s.started_at < now() - make_interval(hours => v_hours)
     order by s.started_at, s.id
     for update skip locked
  loop
    update public.rider_shifts s
       set ended_at = now()
     where s.id = v.id and s.ended_at is null
       and not exists (select 1 from public.orders o where o.rider_shift_id = v.id and o.status = 'in_consegna');
    if found then
      v_count := v_count + 1;
    end if;
  end loop;
  return v_count;
end $$;
revoke all on function public.close_stale_shifts() from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Pianificazione: 'enqueue-unclaimed-delivery-reminders' ogni 10 s (cron_schedule_every_10s di
-- 0023: ripiego al minuto con un WARNING se pg_cron non accetta i secondi) e 'rider-stale-shifts'
-- ogni 15 minuti. Idempotente (unschedule + schedule). Interne.
-- ---------------------------------------------------------------------------
create function public.schedule_rider_alert_jobs_cron() returns int
language plpgsql security definer set search_path = '' as $$
begin
  execute 'select cron.unschedule(j.jobid) from cron.job j where j.jobname = any($1)'
    using array['enqueue-unclaimed-delivery-reminders', 'rider-stale-shifts'];
  perform public.cron_schedule_every_10s('enqueue-unclaimed-delivery-reminders',
    'select public.enqueue_unclaimed_delivery_reminders(public.unclaimed_reminder_seconds(), 2)');
  execute 'select cron.schedule($1, $2, $3)' using 'rider-stale-shifts', '*/15 * * * *', 'select public.close_stale_shifts()';
  return 2;
end $$;
revoke all on function public.schedule_rider_alert_jobs_cron() from public, anon, authenticated, service_role;

create function public.schedule_rider_alert_jobs() returns text
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from pg_catalog.pg_available_extensions where name = 'pg_cron') then
    return 'pg_cron non disponibile: nessun job';
  end if;
  begin
    create extension if not exists pg_cron;
  exception when others then
    raise warning 'schedule_rider_alert_jobs: pg_cron non attivabile (SQLSTATE %): nessun job', sqlstate;
    return 'pg_cron non attivabile: nessun job';
  end;
  return 'job pianificati: ' || public.schedule_rider_alert_jobs_cron();
end $$;
revoke all on function public.schedule_rider_alert_jobs() from public, anon, authenticated, service_role;
select public.schedule_rider_alert_jobs();
