-- 0013 posizione del rider in tempo reale (Fase 1b, Blocco B): tabella rider_locations (una riga
-- per ordine, ultima posizione), RPC push_location con limite di frequenza e avviso "il rider è
-- vicino" (rider_near, una sola volta), RLS di lettura, cancellazione della riga quando l'ordine
-- esce da 'in_consegna' (trigger), pulizia periodica, job pg_cron guardato, realtime difensivo.
--
-- Regole comuni (decisions.md §1, §15, §16): security definer con search_path vuoto; errori P0001
-- con il codice nudo; EXECUTE solo ad authenticated per le RPC, a nessun client per le interne;
-- blocco FOR NO KEY UPDATE della riga dell'ordine come primo accesso al database.
-- Nessun tracciamento fuori consegna: una posizione si salva solo per un ordine 'in_consegna' del
-- rider chiamante, con il turno della consegna aperto, e sparisce quando la consegna finisce.

-- ---------------------------------------------------------------------------
-- Tabella. order_id chiave primaria: una sola riga per ordine (l'ultima posizione).
-- rider_id on delete cascade: cancellando l'account del rider la sua posizione sparisce.
-- Intervalli: coordinate WGS84; accuratezza 0..100000 m; direzione 0..360 gradi; velocità
-- 0..100 m/s. NaN e infiniti esclusi (i confronti li respingono).
-- ---------------------------------------------------------------------------
create table public.rider_locations (
  order_id uuid primary key references public.orders(id) on delete cascade,
  rider_id uuid not null references auth.users(id) on delete cascade,
  lat double precision not null,
  lng double precision not null,
  accuracy_m real,
  heading real,
  speed_mps real,
  recorded_at timestamptz not null default now(),
  constraint rider_locations_coords_check check (lat between -90 and 90 and lng between -180 and 180),
  constraint rider_locations_accuracy_check check (accuracy_m between 0 and 100000),
  constraint rider_locations_heading_check check (heading between 0 and 360),
  constraint rider_locations_speed_check check (speed_mps between 0 and 100)
);
create index rider_locations_rider_id_idx on public.rider_locations (rider_id);
create index rider_locations_recorded_at_idx on public.rider_locations (recorded_at);

-- RLS: leggono il cliente dell'ordine, lo staff della sede dell'ordine, l'admin e il rider della
-- riga (la riga sparisce quando l'ordine cambia rider). Nessuna scrittura diretta: solo
-- push_location e le funzioni interne. service_role non ne ha bisogno (nessun privilegio).
alter table public.rider_locations enable row level security;
revoke all on public.rider_locations from public, anon, authenticated, service_role;
grant select on public.rider_locations to authenticated;
create policy rider_locations_select on public.rider_locations for select to authenticated
  using (
    rider_id = auth.uid()
    or public.is_admin()
    or exists (select 1 from public.orders o
                where o.id = rider_locations.order_id
                  and (o.user_id = auth.uid() or coalesce(o.location_id = public.staff_location(), false)))
  );

-- ---------------------------------------------------------------------------
-- Distanza in metri fra due punti (formula dell'emisenoverso, raggio medio 6371000 m).
-- least(1, …) evita errori di dominio di asin per arrotondamento (punti antipodali). Interna.
-- ---------------------------------------------------------------------------
create function public.haversine_m(p_lat1 double precision, p_lng1 double precision,
                                   p_lat2 double precision, p_lng2 double precision)
returns double precision
language sql immutable set search_path = '' as $$
  select 2 * 6371000 * asin(least(1, sqrt(
           power(sin(radians(p_lat2 - p_lat1) / 2), 2)
           + cos(radians(p_lat1)) * cos(radians(p_lat2)) * power(sin(radians(p_lng2 - p_lng1) / 2), 2))))
$$;
revoke all on function public.haversine_m(double precision, double precision, double precision, double precision)
  from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Il rider assegnato invia la propria posizione per una consegna in corso.
-- Errori (in quest'ordine): not_authenticated; invalid_location (coordinate assenti o fuori
-- intervallo, accuratezza/direzione/velocità non valide: controllo sui soli parametri, prima di
-- leggere il database); order_not_found; forbidden (non è il rider assegnato: anche cliente,
-- staff e admin); not_in_delivery (ordine non 'in_consegna'); not_in_shift (il turno della
-- consegna non è più aperto).
-- Ignorate SENZA errore (niente salvataggio, niente avviso):
--   - la coppia (0,0), valore tipico di un GPS che fallisce (mai una posizione reale nell'area
--     servita): non sovrascrive l'ultima posizione buona;
--   - le posizioni a meno di 3 secondi dall'ultima dell'ordine (limite di frequenza). Il limite si
--     guarda una prima volta SENZA blocchi, solo sulla riga del chiamante (rider_id = chiamante:
--     esiste solo per il rider assegnato), così un'app che invia a raffica non prende il blocco
--     dell'ordine; poi, sotto blocco, si ricontrolla tutto.
-- Altrimenti upsert della riga.
-- "Il rider è vicino": solo se l'ordine ha le coordinate di destinazione, near_notified_at è
-- nullo, la posizione è abbastanza precisa (accuracy_m nulla o <= 150 m) e la distanza è sotto
-- 300 m -> near_notified_at = now() e UNA riga 'rider_near' in coda per il cliente (app
-- 'customer', payload {order_id}, nessun dato personale).
-- Concorrenza: SELECT … FOR NO KEY UPDATE della riga dell'ordine come primo accesso sotto blocco
-- (basta: si scontra con gli altri invii e con il blocco esclusivo di complete/release/cancel, ma
-- non con i FOR KEY SHARE delle chiavi esterne, es. insert in rider_events). Due invii
-- simultanei si serializzano (il secondo rilegge near_notified_at già impostato e la posizione
-- appena scritta), e un completamento/rilascio/annullo concorrente non lascia una posizione
-- orfana (chi arriva dopo trova l'ordine non più in consegna). Il turno non si blocca: finché
-- l'ordine è 'in_consegna' end_shift/close_shift rifiutano la chiusura (delivery_in_progress).
-- ---------------------------------------------------------------------------
create function public.push_location(
  p_order_id uuid,
  p_lat double precision,
  p_lng double precision,
  p_accuracy_m real default null,
  p_heading real default null,
  p_speed_mps real default null
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_order public.orders%rowtype;
  v_last timestamptz;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  if not coalesce(p_lat between -90 and 90 and p_lng between -180 and 180, false)
     or not coalesce(p_accuracy_m between 0 and 100000, p_accuracy_m is null)
     or not coalesce(p_heading between 0 and 360, p_heading is null)
     or not coalesce(p_speed_mps between 0 and 100, p_speed_mps is null) then
    raise exception using errcode = 'P0001', message = 'invalid_location';
  end if;
  -- (0,0): GPS senza posizione -> ignorata
  if p_lat = 0 and p_lng = 0 then
    return;
  end if;
  -- limite di frequenza senza blocchi (solo sulla riga del chiamante); ricontrollato sotto blocco
  if exists (select 1 from public.rider_locations l
              where l.order_id = p_order_id and l.rider_id = v_uid and l.recorded_at > now() - interval '3 seconds') then
    return;
  end if;
  select * into v_order from public.orders o where o.id = p_order_id for no key update;
  if not found then
    raise exception using errcode = 'P0001', message = 'order_not_found';
  end if;
  if not coalesce(v_order.rider_id = v_uid, false) then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  if v_order.status <> 'in_consegna' then
    raise exception using errcode = 'P0001', message = 'not_in_delivery';
  end if;
  if not exists (select 1 from public.rider_shifts s
                  where s.id = v_order.rider_shift_id and s.rider_id = v_uid and s.ended_at is null) then
    raise exception using errcode = 'P0001', message = 'not_in_shift';
  end if;

  -- limite di frequenza: meno di 3 s dall'ultima posizione -> ignorata
  select l.recorded_at into v_last from public.rider_locations l where l.order_id = p_order_id;
  if found and v_last > now() - interval '3 seconds' then
    return;
  end if;

  insert into public.rider_locations (order_id, rider_id, lat, lng, accuracy_m, heading, speed_mps, recorded_at)
  values (p_order_id, v_uid, p_lat, p_lng, p_accuracy_m, p_heading, p_speed_mps, now())
  on conflict (order_id) do update
    set rider_id = excluded.rider_id, lat = excluded.lat, lng = excluded.lng, accuracy_m = excluded.accuracy_m,
        heading = excluded.heading, speed_mps = excluded.speed_mps, recorded_at = excluded.recorded_at;

  -- avviso "il rider è vicino": una sola volta per presa in carico (release lo riazzera)
  if v_order.dest_lat is not null and v_order.dest_lng is not null and v_order.near_notified_at is null
     and coalesce(p_accuracy_m <= 150, true)
     and public.haversine_m(p_lat, p_lng, v_order.dest_lat, v_order.dest_lng) < 300 then
    update public.orders set near_notified_at = now() where id = p_order_id;
    insert into public.notifications_outbox (user_id, kind, payload)
    select o.user_id, 'rider_near', jsonb_build_object('order_id', o.id)
      from public.orders o
     where o.id = p_order_id and o.user_id is not null;
  end if;
end $$;
revoke all on function public.push_location(uuid, double precision, double precision, real, real, real)
  from public, anon, service_role;
grant execute on function public.push_location(uuid, double precision, double precision, real, real, real)
  to authenticated;

-- ---------------------------------------------------------------------------
-- Cancellazione della posizione quando la consegna finisce: l'ordine esce da 'in_consegna'
-- (completato dal rider o dallo staff, annullato, rilasciato -> 'pronto') oppure cambia rider
-- (rilascio, account del rider cancellato). Trigger e non modifiche alle funzioni di 0011/0012:
-- copre ogni percorso, presente e futuro, senza ridefinire corpi vivi. Interna.
-- ---------------------------------------------------------------------------
create function public.clear_rider_location() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.rider_locations where order_id = new.id;
  return null;
end $$;
revoke all on function public.clear_rider_location() from public, anon, authenticated, service_role;
create trigger orders_clear_rider_location
  after update of status, rider_id on public.orders
  for each row
  when ((old.status = 'in_consegna' and new.status <> 'in_consegna') or old.rider_id is distinct from new.rider_id)
  execute function public.clear_rider_location();

-- ---------------------------------------------------------------------------
-- Pulizia: posizioni più vecchie di 6 ore (un rider fermo o un'app chiusa a metà consegna) e
-- righe orfane (ordine non più in consegna o con un altro rider: non dovrebbero esistere grazie
-- al trigger, difesa in profondità). Restituisce le righe cancellate. Interna (job cron).
-- ---------------------------------------------------------------------------
create function public.cleanup_rider_locations() returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_count int;
begin
  delete from public.rider_locations l
   where l.recorded_at < now() - interval '6 hours'
      or not exists (select 1 from public.orders o
                      where o.id = l.order_id and o.status = 'in_consegna' and o.rider_id = l.rider_id);
  get diagnostics v_count = row_count;
  return v_count;
end $$;
revoke all on function public.cleanup_rider_locations() from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Job pg_cron 'rider-locations-cleanup' ogni 15 minuti, con lo stesso schema di 0007: il corpo
-- (unschedule + schedule, chiamate dinamiche così si crea anche senza lo schema cron) e la
-- guardia sulle estensioni. In locale pg_cron non c'è e non succede nulla.
-- IMPORTANTE: dopo aver attivato pg_cron in un secondo tempo eseguire, oltre a
-- select public.schedule_push_jobs();  anche  select public.schedule_rider_location_jobs();
-- (idempotente). Interne: solo la migrazione (o l'amministratore da SQL) le esegue.
-- ---------------------------------------------------------------------------
create function public.schedule_rider_location_jobs_cron() returns int
language plpgsql security definer set search_path = '' as $$
begin
  execute 'select cron.unschedule(j.jobid) from cron.job j where j.jobname = $1' using 'rider-locations-cleanup';
  execute 'select cron.schedule($1, $2, $3)' using
    'rider-locations-cleanup', '*/15 * * * *', 'select public.cleanup_rider_locations()';
  return 1;
end $$;
revoke all on function public.schedule_rider_location_jobs_cron() from public, anon, authenticated, service_role;

create function public.schedule_rider_location_jobs() returns text
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from pg_catalog.pg_available_extensions where name = 'pg_cron') then
    return 'pg_cron non disponibile: nessun job';
  end if;
  begin
    create extension if not exists pg_cron;
  exception when others then
    raise warning 'schedule_rider_location_jobs: pg_cron non attivabile (SQLSTATE %): nessun job', sqlstate;
    return 'pg_cron non attivabile: nessun job';
  end;
  return 'job pianificati: ' || public.schedule_rider_location_jobs_cron();
end $$;
revoke all on function public.schedule_rider_location_jobs() from public, anon, authenticated, service_role;
select public.schedule_rider_location_jobs();

-- ---------------------------------------------------------------------------
-- Realtime: rider_locations nella pubblicazione supabase_realtime in modo idempotente, con lo
-- stesso schema difensivo di orders (0004): pubblicazione assente (Postgres locale) -> nulla;
-- FOR ALL TABLES -> già inclusa; già presente -> nulla. Il cliente si abbona filtrando per
-- order_id; la RLS di SELECT decide chi riceve gli eventi. Interna (solo migrazione/test).
-- ---------------------------------------------------------------------------
create function public.add_rider_locations_to_realtime_publication() returns void
language plpgsql set search_path = '' as $$
declare
  v_all boolean;
begin
  select p.puballtables into v_all from pg_catalog.pg_publication p where p.pubname = 'supabase_realtime';
  if not found or v_all then
    return;
  end if;
  if not exists (select 1 from pg_catalog.pg_publication_tables t
                  where t.pubname = 'supabase_realtime' and t.schemaname = 'public' and t.tablename = 'rider_locations') then
    alter publication supabase_realtime add table public.rider_locations;
  end if;
end $$;
revoke all on function public.add_rider_locations_to_realtime_publication() from public, anon, authenticated, service_role;
select public.add_rider_locations_to_realtime_publication();
