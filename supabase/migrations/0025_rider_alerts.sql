-- 0025 avvisi ai rider e turni dimenticati (Fase 3, Blocco A; piano A3-A4, decisions §31).
--
--   1. Rinvii «consegna ancora libera» (delivery_waiting, app 'rider'): finché una consegna resta
--      'pronto' senza rider (pronta da meno di 3 ore, sede aperta), ogni unclaimed_reminder_seconds
--      (impostazione, 10..3600, ripiego 40: con la tolleranza di 2 s e i giri a 10 s il rinvio
--      arriva ogni ~40-45 s e riavvia la sirena di ~45 s prima che finisca) si accoda un rinvio a
--      OGNI rider con turno aperto nella sede dell'ordine e un token 'rider', tranne chi ha già una
--      consegna in corso (niente sirena alla guida) e chi ha appena perso questa consegna (rilascio
--      negli ultimi 10 minuti: «non portarla» non deve essere sostituita). Risolve anche M9 di §17.2:
--      chi apre il turno dopo che l'ordine è pronto viene avvisato al giro successivo. Tetto: 120
--      rinvii per rider e ordine. Job 'enqueue-unclaimed-delivery-reminders' ogni 10 s con
--      tolleranza 2 s (come §28).
--   2. Chiusura dei turni dimenticati: close_stale_shifts() chiude i turni aperti da più di
--      shift_auto_close_hours (4..48, ripiego 14) SENZA consegne in corso; oltre greatest(24, ore)
--      li chiude COMUNQUE (consegna dimenticata in 'in_consegna': resta in_consegna e assegnata, il
--      rider può ancora concluderla, lo staff la vede e può concluderla o rilasciarla). Job
--      'rider-stale-shifts' ogni 15 minuti. Nessuna notifica (l'app avvisa a 12 ore, piano D16).
--   3. delivery_available (trigger di 0016) ridefinito con le stesse esclusioni dei rinvii: niente
--      sirena a chi ha una consegna in corso né a chi ha appena rilasciato proprio questa.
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
-- Soglia dei rinvii in secondi: intero 10..3600 (spazi ammessi attorno); altrimenti 40.
create function public.unclaimed_reminder_seconds() returns int
language plpgsql stable security definer set search_path = '' as $$
declare
  v_digits text := substring(public.app_setting('unclaimed_reminder_seconds') from '^\s*([0-9]{1,4})\s*$');
begin
  if v_digits is not null and v_digits::int between 10 and 3600 then
    return v_digits::int;
  end if;
  return 40;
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
-- Rinvii: per ogni consegna 'pronto' senza rider con ready_at non nulla e di meno di 3 ore (gli
-- ordini precedenti a 0024 o rimasti 'pronto' per sbaglio non suonano mai), della sede aperta in
-- questo momento (opening_hours_contains, come 0023), non avvisata da almeno soglia - tolleranza
-- secondi (greatest(rider_alert_at, ready_at): una consegna riportata a 'pronto' riparte da capo
-- anche se il vecchio rinvio è più recente), accoda 'delivery_waiting' a ogni rider con turno
-- aperto nella sede dell'ordine e un token 'rider' che:
--   - non ha una consegna 'in_consegna' (sicurezza alla guida: nessuna sirena);
--   - non ha rilasciato o perso QUESTA consegna negli ultimi 10 minuti (evento 'release' con lui
--     come rider: il suo «Consegna riassegnata: non portarla» ha lo stesso tag e verrebbe sostituito);
--   - non ha ancora 120 rinvii per quell'ordine (contate tutte le righe, anche fallite, come §13).
-- Nessun dedup oltre al tetto: è un rinvio. rider_alert_at = now() solo se ha accodato almeno una
-- riga. Restituisce il numero di consegne avvisate. Righe bloccate saltate (skip locked) e riprese
-- al giro dopo: due giri contemporanei non avvisano due volte (il secondo salta la riga o, dopo il
-- commit del primo, la rilegge con rider_alert_at aggiornato e la scarta).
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
    select o.id, o.location_id, o.ready_at as ready
      from public.orders o
      join public.locations l on l.id = o.location_id
     where o.type = 'delivery' and o.status = 'pronto' and o.rider_id is null
       and o.ready_at is not null
       and o.ready_at > now() - interval '3 hours'
       and greatest(coalesce(o.rider_alert_at, '-infinity'::timestamptz), o.ready_at)
           <= now() - make_interval(secs => v_seconds - p_tolerance_seconds)
       and public.opening_hours_contains(l.opening_hours, now())
     order by o.ready_at, o.id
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
       and not exists (select 1 from public.orders c where c.rider_id = s.rider_id and c.status = 'in_consegna')
       and not exists (select 1 from public.rider_events e
                        where e.order_id = v.id and e.kind = 'release' and e.rider_id = s.rider_id
                          and e.at > now() - interval '10 minutes')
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
-- senza consegne 'in_consegna' del turno; quelli aperti da più di greatest(24, ore) li chiude
-- COMUNQUE. Restituisce i turni chiusi.
-- Consegna dimenticata (rider che non ha toccato «Consegnata»): resta 'in_consegna' e assegnata.
-- È la scelta più sicura: rimetterla 'pronto' la offrirebbe ad altri rider (cibo di un giorno
-- prima, magari già consegnato e pagato) e perderebbe chi l'aveva. complete_delivery non richiede
-- il turno aperto, quindi il rider può ancora concluderla; lo staff la vede in «In consegna» e la
-- conclude o la rilascia. A turno chiuso il rider non riceve più avvisi di consegne libere.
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
  v_hard_hours int := greatest(24, v_hours);
  v_count int := 0;
begin
  for v in
    select s.id, s.started_at < now() - make_interval(hours => v_hard_hours) as forced
      from public.rider_shifts s
     where s.ended_at is null
       and s.started_at < now() - make_interval(hours => v_hours)
     order by s.started_at, s.id
     for update skip locked
  loop
    update public.rider_shifts s
       set ended_at = now()
     where s.id = v.id and s.ended_at is null
       and (v.forced
            or not exists (select 1 from public.orders o where o.rider_shift_id = v.id and o.status = 'in_consegna'));
    if found then
      v_count := v_count + 1;
    end if;
  end loop;
  return v_count;
end $$;
revoke all on function public.close_stale_shifts() from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- delivery_available (0016) con le stesse esclusioni dei rinvii: è sullo stesso canale d'allarme
-- (sirena) dal Blocco A. Escluso chi ha una consegna 'in_consegna' (niente sirena alla guida; la
-- vedrà nell'elenco e coi rinvii appena conclusa) e, a un rilascio, chi aveva la consegna
-- (old.rider_id: riceve già «Consegna riassegnata», stesso tag). Il resto come 0016.
-- ---------------------------------------------------------------------------
create or replace function public.enqueue_delivery_available_push() returns trigger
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
       and s.rider_id is distinct from old.rider_id
       and exists (select 1 from public.push_tokens t where t.user_id = s.rider_id and t.app = 'rider')
       and not exists (select 1 from public.orders c where c.rider_id = s.rider_id and c.status = 'in_consegna')
       and not exists (select 1 from public.notifications_outbox q
                        where q.kind = 'delivery_available' and q.user_id = s.rider_id
                          and q.payload ->> 'order_id' = new.id::text);
  exception when others then
    raise warning 'enqueue_delivery_available_push: avviso ai rider per l''ordine % non accodato (SQLSTATE %)', new.id, sqlstate;
  end;
  return null;
end $$;
revoke all on function public.enqueue_delivery_available_push() from public, anon, authenticated, service_role;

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
