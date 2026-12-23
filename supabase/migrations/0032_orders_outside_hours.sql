-- 0032 ordini a sede chiusa (decisions §54, richiesta del titolare): se la sede è chiusa ma accetta
-- ordini (orders_supported e orders_enabled), l'ordine si può inviare lo stesso. Resta 'nuovo' (in
-- attesa di conferma) e lo staff viene avvisato solo all'apertura.
--
--  - orders.opens_at: null = ordine inviato a sede aperta; valorizzata = «prenotato fuori orario», con
--    l'istante della prima apertura calcolato all'invio. Serve una colonna (non si ricava da
--    created_at) perché gli orari della sede possono cambiare dopo l'invio.
--  - next_opening_window: prossimo periodo di apertura, seguendo le fasce contigue oltre la mezzanotte
--    (18:00-24:00 + 00:00-00:30 del giorno dopo = un solo periodo fino alle 00:30), ora di Roma.
--  - place_order (STESSA firma, STESSI grant; corpo di 0029 con le sole modifiche marcate 0032).
--    A sede chiusa valgono due scelte:
--      * 'scheduled' con orario dentro il prossimo periodo di apertura e almeno min_lead_minutes dopo
--        l'apertura; altrimenti invalid_time;
--      * «appena aprite»: 'asap' con p_requested_time UGUALE all'istante di apertura (conferma
--        esplicita). 'asap' senza quell'orario resta location_closed: chi ha scelto «prima possibile»
--        a sede aperta e invia un minuto dopo la chiusura non si ritrova un ordine per il giorno dopo.
--    A sede aperta tutto come prima (l'orario passato con 'asap' è ignorato).
--  - Avvisi allo staff: il trigger NON accoda new_order per gli ordini fuori orario (last_alert_at
--    resta null). Il job già esistente (enqueue-unseen-order-reminders, ogni 10 s) considera solo le
--    sedi aperte in quel momento: al primo giro dopo l'apertura il primo avviso di questi ordini è
--    new_order, poi seguono i normali rinvii order_unseen. Nessun job nuovo. Mai duplicato: il blocco
--    della riga e last_alert_at sono nella stessa transazione, come per i rinvii.
--  - order_received porta outside_hours = true (testo diverso in push_templates.ts).
--  - my_orders / my_order: colonna opens_at in fondo.
-- RILASCIO: prima send-push, poi questa migrazione, poi le app.

alter table public.orders add column opens_at timestamptz;
comment on column public.orders.opens_at is
  'Ordine inviato a sede chiusa: prima apertura calcolata all''invio. Null = inviato a sede aperta (0032).';

-- ---------------------------------------------------------------------------
-- Prossimo periodo di apertura dopo p_at (sede chiusa a p_at): nessuna riga se la sede è aperta a
-- p_at, se non apre nei prossimi 8 giorni o con orari non validi. closes_at è escluso, come la fine
-- delle fasce. Stessa logica di nextOpening + closingTime dell'app clienti. Interna.
-- ---------------------------------------------------------------------------
create function public.next_opening_window(p_hours jsonb, p_at timestamptz)
returns table (opens_at timestamptz, closes_at timestamptz)
language plpgsql stable set search_path = '' as $$
declare
  v_days constant text[] := array['mon','tue','wed','thu','fri','sat','sun'];
  v_date date;
  v_slot jsonb;
  v_t timestamptz;
  v_open timestamptz;
  v_close timestamptz;
  v_local timestamp;
begin
  if p_hours is null or p_at is null or jsonb_typeof(p_hours) <> 'object'
     or public.opening_hours_contains(p_hours, p_at) then
    return;
  end if;
  for d in 0..8 loop
    v_date := (p_at at time zone 'Europe/Rome')::date + d;
    for v_slot in select value from jsonb_array_elements(coalesce(p_hours -> v_days[extract(isodow from v_date)::int], '[]')) loop
      v_t := (v_date + (v_slot ->> 0)::time) at time zone 'Europe/Rome';
      if v_t > p_at and (v_open is null or v_t < v_open) and public.opening_hours_contains(p_hours, v_t) then
        v_open := v_t;
      end if;
    end loop;
    exit when v_open is not null;
  end loop;
  if v_open is null then
    return;
  end if;
  -- chiusura: finché una fascia contiene l'istante di fine, il periodo continua
  v_close := v_open;
  for i in 1..32 loop
    v_local := v_close at time zone 'Europe/Rome';
    select max((v_local::date + (s.value ->> 1)::time) at time zone 'Europe/Rome') into v_t
      from jsonb_array_elements(coalesce(p_hours -> v_days[extract(isodow from v_local)::int], '[]')) s
     where v_local::time >= (s.value ->> 0)::time and v_local::time < (s.value ->> 1)::time;
    exit when v_t is null or v_t <= v_close;
    v_close := v_t;
  end loop;
  return query select v_open, v_close;
exception when others then
  return;
end $$;
revoke all on function public.next_opening_window(jsonb, timestamptz) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Notifica al cliente (0004): order_received dice se l'ordine è fuori orario. Gli altri tipi e gli
-- ordini a sede aperta hanno il payload di prima.
-- ---------------------------------------------------------------------------
create or replace function public.queue_order_notification(p_order_id uuid, p_kind text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.notifications_outbox (user_id, kind, payload)
  select o.user_id, p_kind,
         jsonb_build_object('order_id', o.id, 'status', o.status,
                            'promised_time', o.promised_time, 'time_mode', o.time_mode)
         || case when p_kind = 'order_received' and o.opens_at is not null
                 then jsonb_build_object('outside_hours', true) else '{}'::jsonb end
    from public.orders o
   where o.id = p_order_id and o.user_id is not null;
end $$;
revoke all on function public.queue_order_notification(uuid, text) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Avviso new_order di un ordine a tutti i destinatari dello staff + last_alert_at. Corpo del trigger
-- 0007, condiviso con il primo avviso all'apertura. Interna.
-- ---------------------------------------------------------------------------
create function public.enqueue_new_order_alert(p_order_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v record;
begin
  select o.id, o.location_id, l.name as location_name, o.type, o.time_mode, o.requested_time, o.total, o.opens_at,
         (select count(*) from public.order_items i where i.order_id = o.id) as items_count
    into v
    from public.orders o
    join public.locations l on l.id = o.location_id
   where o.id = p_order_id;
  if found then
    insert into public.notifications_outbox (user_id, app, kind, payload)
    select r.user_id, 'staff', 'new_order',
           jsonb_build_object('order_id', v.id, 'location_id', v.location_id, 'location_name', v.location_name,
                              'type', v.type, 'items_count', v.items_count, 'time_mode', v.time_mode,
                              'requested_time', v.requested_time, 'total', v.total)
           || case when v.opens_at is not null then jsonb_build_object('outside_hours', true) else '{}'::jsonb end
      from public.push_staff_recipients(v.location_id) as r(user_id);
    update public.orders set last_alert_at = now() where id = v.id;
  end if;
end $$;
revoke all on function public.enqueue_new_order_alert(uuid) from public, anon, authenticated, service_role;

-- Trigger differito di 0007 (invariato): a sede chiusa non avvisa nessuno.
create or replace function public.enqueue_new_order_push() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.opens_at is not null then
    return null;
  end if;
  begin
    perform public.enqueue_new_order_alert(new.id);
  exception when others then
    raise warning 'enqueue_new_order_push: avviso del nuovo ordine % non accodato (SQLSTATE %)', new.id, sqlstate;
  end;
  return null;
end $$;
revoke all on function public.enqueue_new_order_push() from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Rinvii (0023) con il primo avviso degli ordini fuori orario: opens_at valorizzata e last_alert_at
-- null = mai avvisato -> new_order invece di order_unseen. minutes_waiting parte dall'apertura, non
-- dall'invio della notte. Il resto è identico a 0023.
-- ---------------------------------------------------------------------------
create or replace function public.enqueue_unseen_order_reminders_seconds(p_seconds int, p_tolerance_seconds int default 0) returns int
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
    select o.id, o.location_id, l.name as location_name, o.type, o.created_at,
           o.opens_at, o.last_alert_at
      from public.orders o
      join public.locations l on l.id = o.location_id
     where o.status = 'nuovo'
       and coalesce(o.last_alert_at, o.created_at) <= now() - make_interval(secs => p_seconds - p_tolerance_seconds)
       and public.opening_hours_contains(l.opening_hours, now())
     order by o.created_at, o.id
     for update of o skip locked
  loop
    if v.opens_at is not null and v.last_alert_at is null then
      perform public.enqueue_new_order_alert(v.id);
      v_count := v_count + 1;
      continue;
    end if;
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
                              'minutes_waiting', floor(extract(epoch from now()
                                - case when v.opens_at <= now() then v.opens_at else v.created_at end) / 60)::int)
      from public.push_staff_recipients(v.location_id) as r(user_id);
    update public.orders set last_alert_at = now() where id = v.id;
    v_count := v_count + 1;
  end loop;
  return v_count;
end $$;
revoke all on function public.enqueue_unseen_order_reminders_seconds(int, int) from public, anon, authenticated, service_role;
grant execute on function public.enqueue_unseen_order_reminders_seconds(int, int) to service_role;

-- ---------------------------------------------------------------------------
-- my_orders / my_order (0019) con opens_at in fondo: cambia il tipo di ritorno, quindi drop + create
-- con gli stessi corpi e gli stessi privilegi.
-- ---------------------------------------------------------------------------
drop function public.my_orders(int, timestamptz, uuid);
drop function public.my_order(uuid);
drop function public.customer_orders(uuid, uuid, int, timestamptz, uuid);

create function public.customer_orders(p_uid uuid, p_order_id uuid, p_limit int, p_before timestamptz, p_before_id uuid)
returns table (id uuid, location_id uuid, location_name text, type public.order_type, status public.order_status,
               time_mode public.time_mode, requested_time timestamptz, promised_time timestamptz, subtotal numeric,
               delivery_fee numeric, total numeric, customer_name text, phone text, email text, address text,
               address_notes text, note text, created_at timestamptz, delivered_at timestamptz, rider_assigned boolean,
               items jsonb, opens_at timestamptz)
language sql stable set search_path = '' as $$
  select o.id, o.location_id, l.name, o.type, o.status, o.time_mode, o.requested_time, o.promised_time,
         o.subtotal::numeric, o.delivery_fee::numeric, o.total::numeric, o.customer_name, o.phone, o.email, o.address,
         o.address_notes, o.note, o.created_at, o.delivered_at, o.rider_id is not null,
         coalesce((select jsonb_agg(jsonb_build_object('product_name', i.product_name, 'quantity', i.quantity,
                                                       'unit_price', i.unit_price, 'addons', i.addons,
                                                       'removed_ingredients', i.removed_ingredients,
                                                       'is_reward', i.is_reward) order by i.position)
                     from public.order_items i where i.order_id = o.id), '[]'::jsonb),
         o.opens_at
    from public.orders o
    join public.locations l on l.id = o.location_id
   where o.user_id = p_uid
     and (p_order_id is null or o.id = p_order_id)
     and (p_before is null or (o.created_at, o.id) < (p_before, p_before_id))
   order by o.created_at desc, o.id desc
   limit p_limit
$$;
revoke all on function public.customer_orders(uuid, uuid, int, timestamptz, uuid) from public, anon, authenticated, service_role;

create function public.my_orders(p_limit int default 20, p_before timestamptz default null, p_before_id uuid default null)
returns table (id uuid, location_id uuid, location_name text, type public.order_type, status public.order_status,
               time_mode public.time_mode, requested_time timestamptz, promised_time timestamptz, subtotal numeric,
               delivery_fee numeric, total numeric, customer_name text, phone text, email text, address text,
               address_notes text, note text, created_at timestamptz, delivered_at timestamptz, rider_assigned boolean,
               items jsonb, opens_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  if p_limit is null or p_limit not between 1 and 50 or (p_before is null) <> (p_before_id is null) then
    raise exception using errcode = 'P0001', message = 'invalid_request';
  end if;
  return query select * from public.customer_orders(v_uid, null, p_limit, p_before, p_before_id);
end $$;
revoke all on function public.my_orders(int, timestamptz, uuid) from public, anon, authenticated, service_role;
grant execute on function public.my_orders(int, timestamptz, uuid) to authenticated;

create function public.my_order(p_order_id uuid)
returns table (id uuid, location_id uuid, location_name text, type public.order_type, status public.order_status,
               time_mode public.time_mode, requested_time timestamptz, promised_time timestamptz, subtotal numeric,
               delivery_fee numeric, total numeric, customer_name text, phone text, email text, address text,
               address_notes text, note text, created_at timestamptz, delivered_at timestamptz, rider_assigned boolean,
               items jsonb, opens_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  return query select * from public.customer_orders(v_uid, p_order_id, 1, null, null) c where p_order_id is not null;
  if not found then
    raise exception using errcode = 'P0001', message = 'order_not_found';
  end if;
end $$;
revoke all on function public.my_order(uuid) from public, anon, authenticated, service_role;
grant execute on function public.my_order(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- place_order: corpo di 0029, modifiche solo ai passi 8, 8b e 13 (opens_at)
-- ---------------------------------------------------------------------------
create or replace function public.place_order(
  p_idempotency_key uuid,
  p_location_id uuid,
  p_type public.order_type,
  p_time_mode public.time_mode,
  p_requested_time timestamptz,
  p_phone text,
  p_email text,
  p_address text,
  p_note text,
  p_items jsonb,
  p_reward_id uuid default null,
  p_customer_name text default null,
  p_address_notes text default null,
  p_dest_lat double precision default null,
  p_dest_lng double precision default null,
  p_zone_id uuid default null
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_existing_id uuid;
  v_existing_user uuid;
  v_profile_email text;
  v_profile_name text;
  v_customer_name text;
  v_address_notes text;
  v_dest_lat double precision;
  v_dest_lng double precision;
  v_loc public.locations%rowtype;
  v_requested timestamptz;
  v_phone text := nullif(btrim(p_phone), '');
  v_address text;
  v_email text;
  v_fee numeric;
  v_subtotal numeric := 0;
  v_total numeric;
  v_lines jsonb := '[]';
  v_line jsonb;
  v_qty_raw jsonb;
  v_qty_num numeric;
  v_product_id uuid;
  v_product_name text;
  v_unit numeric;
  v_list jsonb;
  v_elem jsonb;
  v_id uuid;
  v_chosen uuid[];
  v_removed_ids uuid[];
  v_addons jsonb;
  v_addons_total numeric;
  v_removed jsonb;
  v_opt record;
  v_ing record;
  v_grp record;
  v_order_id uuid;
  v_reward record;
  v_balance bigint;
  v_zone public.delivery_zones%rowtype;
  v_opens_at timestamptz;
  v_closes_at timestamptz;
begin
  -- 1. autenticazione
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  if p_idempotency_key is null then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'chiave di idempotenza mancante';
  end if;

  -- 2. idempotenza (prima del limite: un retry restituisce sempre l'ordine esistente)
  select o.id, o.user_id into v_existing_id, v_existing_user
    from public.orders o where o.idempotency_key = p_idempotency_key;
  if found then
    if v_existing_user is distinct from v_uid then
      raise exception using errcode = 'P0001', message = 'idempotency_conflict';
    end if;
    return v_existing_id;
  end if;

  -- 3. limiti del payload
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'p_items deve essere un array';
  end if;
  if jsonb_array_length(p_items) = 0 then
    raise exception using errcode = 'P0001', message = 'empty_order';
  end if;
  if jsonb_array_length(p_items) > 50 then
    raise exception using errcode = 'P0001', message = 'too_many_items', hint = 'massimo 50 righe';
  end if;
  if char_length(p_note) > 500 then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'nota oltre 500 caratteri';
  end if;
  if char_length(p_address) > 300 then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'indirizzo oltre 300 caratteri';
  end if;
  if char_length(p_phone) > 30 then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'telefono oltre 30 caratteri';
  end if;
  if char_length(p_email) > 254 then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'email oltre 254 caratteri';
  end if;
  if p_type is null or p_time_mode is null then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'tipo e modalità orario obbligatori';
  end if;
  if char_length(btrim(p_customer_name)) > 100 then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'nome oltre 100 caratteri';
  end if;
  if char_length(p_address_notes) > 300 then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'note indirizzo oltre 300 caratteri';
  end if;
  -- coordinate: entrambe o nessuna, dentro gli intervalli (NaN e infiniti esclusi da between)
  if (p_dest_lat is null) <> (p_dest_lng is null)
     or not coalesce(p_dest_lat between -90 and 90 and p_dest_lng between -180 and 180, true) then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'coordinate di destinazione non valide';
  end if;

  -- 4. blocco della riga del profilo (per OGNI ordine): serializza gli ordini dello stesso
  --    utente (idempotenza, limite ordini aperti, riscatto premi)
  select p.email, p.full_name into v_profile_email, v_profile_name from public.profiles p where p.id = v_uid for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;

  -- 5. idempotenza dopo il blocco (una richiesta concorrente con la stessa chiave è passata)
  select o.id, o.user_id into v_existing_id, v_existing_user
    from public.orders o where o.idempotency_key = p_idempotency_key;
  if found then
    if v_existing_user is distinct from v_uid then
      raise exception using errcode = 'P0001', message = 'idempotency_conflict';
    end if;
    return v_existing_id;
  end if;

  -- 6. massimo 3 ordini 'nuovo' per utente
  if (select count(*) from public.orders o where o.user_id = v_uid and o.status = 'nuovo') >= 3 then
    raise exception using errcode = 'P0001', message = 'too_many_open_orders';
  end if;

  -- 7. sede
  select * into v_loc from public.locations l where l.id = p_location_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'location_not_found';
  end if;
  if not (v_loc.orders_supported and v_loc.orders_enabled) then
    raise exception using errcode = 'P0001', message = 'orders_disabled';
  end if;
  -- 7b. zona di consegna (0021): solo per la consegna; l'asporto ignora p_zone_id. Sede con
  --     zone configurate ma tutte inattive: delivery_unavailable (non si torna alla tariffa unica).
  --     Con zone attive: zona attiva della sede obbligatoria. Sede senza zone: p_zone_id deve
  --     essere null (vale locations.delivery_fee, senza minimo).
  if p_type = 'delivery' then
    if exists (select 1 from public.delivery_zones z where z.location_id = v_loc.id)
       and not exists (select 1 from public.delivery_zones z where z.location_id = v_loc.id and z.active) then
      raise exception using errcode = 'P0001', message = 'delivery_unavailable', hint = 'consegne sospese: nessuna zona attiva';
    end if;
    if p_zone_id is not null then
      select * into v_zone from public.delivery_zones z
       where z.id = p_zone_id and z.location_id = v_loc.id and z.active;
      if not found then
        raise exception using errcode = 'P0001', message = 'invalid_zone', hint = 'zona non attiva o di un''altra sede';
      end if;
    elsif exists (select 1 from public.delivery_zones z where z.location_id = v_loc.id) then
      raise exception using errcode = 'P0001', message = 'invalid_zone', hint = 'scegliere la zona di consegna';
    end if;
  end if;

  -- 8. orari. requested_time è troncato al minuto PRIMA di ogni controllo e salvato così
  --    (decisions §11): un orario lasciato invariato non differisce mai per i secondi.
  v_requested := date_trunc('minute', p_requested_time);
  if not public.opening_hours_contains(v_loc.opening_hours, now()) then
    -- 0032: sede chiusa = ordine fuori orario. «Appena aprite» ('asap') richiede l'istante di
    --       apertura come conferma; un orario deve stare nel prossimo periodo di apertura, almeno
    --       min_lead_minutes dopo l'apertura.
    select w.opens_at, w.closes_at into v_opens_at, v_closes_at
      from public.next_opening_window(v_loc.opening_hours, now()) w;
    if p_time_mode = 'asap' then
      if v_opens_at is null or v_requested is distinct from v_opens_at then
        raise exception using errcode = 'P0001', message = 'location_closed';
      end if;
      v_requested := null;
    elsif v_requested is null or v_opens_at is null
       or v_requested < v_opens_at + make_interval(mins => v_loc.min_lead_minutes)
       or v_requested >= v_closes_at
       or v_requested > now() + interval '7 days' then
      raise exception using errcode = 'P0001', message = 'invalid_time';
    end if;
  elsif p_time_mode = 'asap' then
    v_requested := null;
  else
    if v_requested is null
       or v_requested < now() + make_interval(mins => v_loc.min_lead_minutes)
       or v_requested > now() + interval '7 days'
       or not public.opening_hours_contains(v_loc.opening_hours, v_requested) then
      raise exception using errcode = 'P0001', message = 'invalid_time';
    end if;
  end if;
  -- 8b. orario di consegna (0021): la fascia è l'orario di ARRIVO; per «prima possibile» si
  --     controlla adesso + min_lead_minutes (come il primo orario programmabile), per i
  --     programmati l'orario richiesto; delivery_hours null = vale l'orario di apertura.
  --     0032: per «appena aprite» si parte dall'apertura invece che da adesso
  if p_type = 'delivery'
     and not public.delivery_arrival_ok(v_loc.delivery_hours, v_loc.min_lead_minutes, v_requested, coalesce(v_opens_at, now())) then
    raise exception using errcode = 'P0001', message = 'delivery_closed';
  end if;

  -- 9. contatti
  if v_phone is null then
    raise exception using errcode = 'P0001', message = 'phone_required';
  end if;
  if p_type = 'delivery' then
    v_address := nullif(btrim(p_address), '');
    if v_address is null then
      raise exception using errcode = 'P0001', message = 'address_required';
    end if;
    -- note dell'indirizzo e coordinate solo per la consegna (come l'indirizzo)
    v_address_notes := nullif(btrim(p_address_notes), '');
    v_dest_lat := p_dest_lat;
    v_dest_lng := p_dest_lng;
  end if;
  v_email := coalesce(nullif(btrim(p_email), ''), v_profile_email);
  -- nome del cliente: parametro (ripulito) oppure nome del profilo, ripulito e troncato a 100
  v_customer_name := coalesce(nullif(btrim(p_customer_name), ''), left(nullif(btrim(v_profile_name), ''), 100));

  -- 10. righe: prodotto, quantità, opzioni, ingredienti; prezzo
  for v_line in select value from jsonb_array_elements(p_items) loop
    if jsonb_typeof(v_line) <> 'object' then
      raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'ogni riga deve essere un oggetto';
    end if;

    -- prodotto (presente nella sede, disponibile su entrambi i livelli)
    if coalesce(jsonb_typeof(v_line -> 'product_id'), 'null') = 'null' then
      raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'product_id mancante';
    end if;
    v_product_id := public.jsonb_uuid_or_null(v_line -> 'product_id');
    select p.name, coalesce(lp.price_override, p.base_price) into v_product_name, v_unit
      from public.products p
      join public.location_products lp on lp.product_id = p.id and lp.location_id = v_loc.id
      where p.id = v_product_id and p.available and lp.available;
    if not found then
      raise exception using errcode = 'P0001', message = 'product_unavailable',
        detail = coalesce(v_product_id::text, left(v_line -> 'product_id' #>> '{}', 100)),
        hint = 'prodotto non disponibile in questa sede';
    end if;

    -- quantità: intero 1..20
    v_qty_raw := v_line -> 'quantity';
    if coalesce(jsonb_typeof(v_qty_raw), 'null') <> 'number' then
      raise exception using errcode = 'P0001', message = 'invalid_quantity', hint = 'quantità intera da 1 a 20';
    end if;
    v_qty_num := (v_qty_raw #>> '{}')::numeric;
    if v_qty_num < 1 or v_qty_num > 20 or v_qty_num <> trunc(v_qty_num) then
      raise exception using errcode = 'P0001', message = 'invalid_quantity', hint = 'quantità intera da 1 a 20';
    end if;

    -- opzioni (aggiunte a pagamento)
    v_list := v_line -> 'option_ids';
    if coalesce(jsonb_typeof(v_list), 'null') = 'null' then v_list := '[]'; end if;
    if jsonb_typeof(v_list) <> 'array' then
      raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'option_ids deve essere un array';
    end if;
    v_chosen := '{}';
    v_addons := '[]';
    v_addons_total := 0;
    for v_elem in select value from jsonb_array_elements(v_list) loop
      v_id := public.jsonb_uuid_or_null(v_elem);
      if v_id is null then
        raise exception using errcode = 'P0001', message = 'invalid_option',
          detail = left(coalesce(v_elem #>> '{}', 'null'), 100), hint = 'id opzione non valido';
      end if;
      if v_id = any(v_chosen) then
        raise exception using errcode = 'P0001', message = 'invalid_option',
          detail = v_id::text, hint = 'opzione ripetuta';
      end if;
      select o.name, o.extra_price into v_opt
        from public.options o
        join public.option_groups g on g.id = o.group_id
        where o.id = v_id and g.product_id = v_product_id and o.available;
      if not found then
        raise exception using errcode = 'P0001', message = 'invalid_option',
          detail = v_id::text, hint = 'opzione non disponibile per questo prodotto';
      end if;
      v_chosen := v_chosen || v_id;
      v_addons := v_addons || jsonb_build_array(jsonb_build_object('option_id', v_id, 'name', v_opt.name, 'price', v_opt.extra_price));
      v_addons_total := v_addons_total + v_opt.extra_price;
    end loop;
    -- ogni gruppo del prodotto (anche quelli non scelti) rispetta min..max
    for v_grp in
      select g.id, g.min_select, g.max_select,
             (select count(*) from public.options o where o.group_id = g.id and o.id = any(v_chosen)) as n
        from public.option_groups g where g.product_id = v_product_id
    loop
      if v_grp.n < v_grp.min_select or v_grp.n > v_grp.max_select then
        raise exception using errcode = 'P0001', message = 'option_limit',
          detail = v_grp.id::text, hint = 'numero di scelte fuori dai limiti del gruppo';
      end if;
    end loop;

    -- ingredienti tolti (gratis; solo rimuovibili, senza duplicati)
    v_list := v_line -> 'removed_ingredient_ids';
    if coalesce(jsonb_typeof(v_list), 'null') = 'null' then v_list := '[]'; end if;
    if jsonb_typeof(v_list) <> 'array' then
      raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'removed_ingredient_ids deve essere un array';
    end if;
    v_removed_ids := '{}';
    v_removed := '[]';
    for v_elem in select value from jsonb_array_elements(v_list) loop
      v_id := public.jsonb_uuid_or_null(v_elem);
      if v_id is null then
        raise exception using errcode = 'P0001', message = 'invalid_ingredient',
          detail = left(coalesce(v_elem #>> '{}', 'null'), 100), hint = 'id ingrediente non valido';
      end if;
      if v_id = any(v_removed_ids) then
        raise exception using errcode = 'P0001', message = 'invalid_ingredient',
          detail = v_id::text, hint = 'ingrediente ripetuto';
      end if;
      select i.name, i.removable into v_ing
        from public.product_ingredients i where i.id = v_id and i.product_id = v_product_id;
      if not found then
        raise exception using errcode = 'P0001', message = 'invalid_ingredient',
          detail = v_id::text, hint = 'ingrediente non presente in questo prodotto';
      end if;
      if not v_ing.removable then
        raise exception using errcode = 'P0001', message = 'ingredient_not_removable',
          detail = v_id::text, hint = 'questo ingrediente non si può togliere';
      end if;
      v_removed_ids := v_removed_ids || v_id;
      v_removed := v_removed || jsonb_build_array(v_ing.name);
    end loop;

    v_subtotal := v_subtotal + (v_unit + v_addons_total) * v_qty_num;
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'product_id', v_product_id, 'product_name', v_product_name, 'quantity', v_qty_num::int,
      'unit_price', v_unit, 'addons', v_addons, 'removed_ingredients', v_removed));
  end loop;

  -- 11. premio: esistente e attivo; saldo letto dopo il blocco del profilo (passo 4), così due
  --     ordini concorrenti dello stesso utente non spendono due volte gli stessi punti
  if p_reward_id is not null then
    select r.name, r.points_cost into v_reward from public.rewards r where r.id = p_reward_id and r.active;
    if not found then
      raise exception using errcode = 'P0001', message = 'invalid_reward';
    end if;
    select coalesce(sum(l.delta), 0) into v_balance from public.loyalty_ledger l where l.user_id = v_uid;
    if v_balance < v_reward.points_cost then
      raise exception using errcode = 'P0001', message = 'insufficient_points';
    end if;
  end if;

  -- 12. ordine minimo e totale (0021): con una zona tariffa e minimo della zona (il minimo guarda
  --     i soli prodotti, senza consegna né premio); senza zona la tariffa unica della sede
  if v_zone.id is not null and v_subtotal < v_zone.min_order then
    raise exception using errcode = 'P0001', message = 'below_minimum',
      detail = jsonb_build_object('min_order', v_zone.min_order, 'subtotal', v_subtotal)::text,
      hint = 'totale dei prodotti sotto l''ordine minimo della zona';
  end if;
  v_fee := case when p_type <> 'delivery' then 0 when v_zone.id is not null then v_zone.fee else v_loc.delivery_fee end;
  v_total := v_subtotal + v_fee;
  if v_total > 999999.99 then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'totale oltre il massimo consentito';
  end if;

  -- 13. insert. Il blocco del profilo serializza solo lo stesso utente: se un ALTRO utente ha
  --     inserito la stessa chiave nel frattempo, "on conflict do nothing" non restituisce righe
  --     e si risponde idempotency_conflict invece di un 23505 grezzo.
  insert into public.orders (idempotency_key, user_id, location_id, type, time_mode, requested_time,
                             subtotal, delivery_fee, total, phone, email, address, note,
                             customer_name, address_notes, dest_lat, dest_lng, opens_at)
  values (p_idempotency_key, v_uid, v_loc.id, p_type, p_time_mode, v_requested,
          v_subtotal, v_fee, v_total, v_phone, v_email, v_address, nullif(btrim(p_note), ''),
          v_customer_name, v_address_notes, v_dest_lat, v_dest_lng, v_opens_at)
  on conflict (idempotency_key) do nothing
  returning id into v_order_id;
  if v_order_id is null then
    raise exception using errcode = 'P0001', message = 'idempotency_conflict';
  end if;

  insert into public.order_items (order_id, product_id, product_name, quantity, unit_price, addons, removed_ingredients, position)
  select v_order_id, (l ->> 'product_id')::uuid, l ->> 'product_name', (l ->> 'quantity')::int,
         (l ->> 'unit_price')::numeric, l -> 'addons', l -> 'removed_ingredients', t.n::smallint
    from jsonb_array_elements(v_lines) with ordinality as t(l, n);

  -- 0029: conferma di ricezione al cliente («Ordine ricevuto»), SOLO alla creazione dell'ordine: il
  --      ritento con la stessa chiave esce prima (passo 2) senza arrivare qui, quindi nessun duplicato
  --      (decisions §44). queue_order_notification non accoda nulla se l'ordine non ha un utente.
  if v_uid is not null then
    perform public.queue_order_notification(v_order_id, 'order_received');
  end if;

  -- riga premio (prezzo 0, dopo le righe normali; non entra nei totali) e movimento di riscatto
  if p_reward_id is not null then
    insert into public.order_items (order_id, product_id, product_name, quantity, unit_price, is_reward, position)
    values (v_order_id, null, v_reward.name, 1, 0, true, jsonb_array_length(v_lines) + 1);
    insert into public.loyalty_ledger (user_id, order_id, delta, reason)
    values (v_uid, v_order_id, -v_reward.points_cost, 'reward_redeem');
  end if;

  return v_order_id;
end $$;

revoke all on function public.place_order(uuid, uuid, public.order_type, public.time_mode, timestamptz, text, text, text, text, jsonb, uuid,
                                     text, text, double precision, double precision, uuid)
  from public, anon, service_role;
grant execute on function public.place_order(uuid, uuid, public.order_type, public.time_mode, timestamptz, text, text, text, text, jsonb, uuid,
                                     text, text, double precision, double precision, uuid)
  to authenticated;
