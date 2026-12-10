-- 0011 consegne dei rider (Fase 1b, Blocco A): colonne rider su orders, registro rider_events,
-- place_order con nome cliente / note indirizzo / coordinate (firma nuova), RLS del rider e RPC
-- available_deliveries / claim_delivery / release_delivery / complete_delivery.
--
-- Regole comuni (decisions.md §1, §15): security definer con search_path vuoto; errori P0001 con
-- il codice nudo; EXECUTE solo ad authenticated; blocco FOR UPDATE della riga dell'ordine e
-- controlli di stato sulla riga bloccata. claim_delivery prende PRIMA il turno del rider in
-- FOR SHARE e POI l'ordine in FOR UPDATE (ordine dei blocchi fisso turno -> ordine; end_shift e
-- close_shift bloccano solo il turno, release/complete solo l'ordine: nessun ciclo).

-- ---------------------------------------------------------------------------
-- Colonne su orders
--   customer_name   nome mostrato a rider e report (da place_order: parametro o profilo)
--   address_notes   scala/piano/citofono: solo per chi vede l'ordine completo, MAI nell'elenco
--   dest_lat/lng    coordinate di destinazione (entrambe o nessuna)
--   rider_*         rider assegnato, suo turno, ora della presa in carico
--   delivered_at    consegna conclusa dal rider (complete_delivery)
--   paid_with       'cash' | 'pos' | null (null = non indicato, es. completata dallo staff)
--   near_notified_at  avviso "rider vicino" già dato (Blocco B)
-- ---------------------------------------------------------------------------
alter table public.orders
  add column customer_name text constraint orders_customer_name_len check (char_length(customer_name) <= 100),
  add column address_notes text constraint orders_address_notes_len check (char_length(address_notes) <= 300),
  add column dest_lat double precision,
  add column dest_lng double precision,
  add column rider_id uuid references auth.users(id) on delete set null,
  add column rider_shift_id uuid references public.rider_shifts(id) on delete set null,
  add column rider_claimed_at timestamptz,
  add column delivered_at timestamptz,
  add column paid_with text constraint orders_paid_with_check check (paid_with in ('cash', 'pos')),
  add column near_notified_at timestamptz,
  -- entrambe o nessuna; "between" con un NULL darebbe NULL (CHECK superato): da qui il coalesce
  add constraint orders_dest_coords_check check (
    (dest_lat is null) = (dest_lng is null)
    and coalesce(dest_lat between -90 and 90 and dest_lng between -180 and 180, true));
create index orders_rider_id_idx on public.orders (rider_id);
create index orders_rider_shift_id_idx on public.orders (rider_shift_id);
create index orders_ready_delivery_idx on public.orders (location_id)
  where type = 'delivery' and status = 'pronto' and rider_id is null;

-- ---------------------------------------------------------------------------
-- Registro delle azioni sulle consegne (audit): presa, rilascio, consegna, annullo, con autore e
-- ora. 'complete' e 'cancel' li scrivono anche set_order_status / apply_order_cancel (0012) quando lo
-- staff chiude o annulla una consegna presa da un rider.
-- Solo lettura per staff della sede e admin; scritto solo dalle funzioni.
-- ---------------------------------------------------------------------------
create table public.rider_events (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  rider_id uuid references auth.users(id) on delete set null,
  kind text not null check (kind in ('claim', 'release', 'complete', 'cancel')),
  at timestamptz not null default now(),
  actor_id uuid references auth.users(id) on delete set null
);
create index rider_events_order_id_idx on public.rider_events (order_id);
create index rider_events_rider_id_idx on public.rider_events (rider_id);

alter table public.rider_events enable row level security;
revoke all on public.rider_events from public, anon, authenticated;
grant select on public.rider_events to authenticated;
create policy rider_events_select on public.rider_events for select to authenticated
  using (public.is_admin() or exists (
    select 1 from public.orders o
     where o.id = rider_events.order_id and coalesce(o.location_id = public.staff_location(), false)));

-- ---------------------------------------------------------------------------
-- RLS del rider: legge SOLO gli ordini a lui assegnati (e le relative righe), con i dati
-- completi, e solo finché servono: consegna in corso, oppure presa da meno di 12 ore (così via
-- realtime vede il completamento o l'annullo). Minimizzazione: dopo la finestra nessun accesso ai
-- dati personali, anche per chi perde il ruolo; il report del turno (Blocco B) passa da una RPC
-- security definer senza telefono, email e note. Nessun controllo di ruolo: un rider retrocesso a
-- metà consegna deve poterla concludere. Gli ordini liberi li vede solo tramite
-- available_deliveries (dati minimi). Policy separate da quelle di 0003 (si sommano).
-- ---------------------------------------------------------------------------
create policy orders_select_rider on public.orders for select to authenticated
  using (rider_id = auth.uid()
         and (status = 'in_consegna' or rider_claimed_at > now() - interval '12 hours'));
create policy order_items_select_rider on public.order_items for select to authenticated
  using (exists (select 1 from public.orders o
                  where o.id = order_items.order_id and o.rider_id = auth.uid()
                    and (o.status = 'in_consegna' or o.rider_claimed_at > now() - interval '12 hours')));

-- ---------------------------------------------------------------------------
-- place_order: firma nuova (4 parametri in coda con default). Il corpo è quello VIVO di 0005
-- cambiato solo nelle righe di nome cliente, note indirizzo e coordinate (verificato con diff):
--   - p_customer_name: trim; oltre 100 caratteri -> invalid_request; vuoto -> nome del profilo
--     (ripulito e troncato a 100); nessuno dei due -> null;
--   - p_address_notes: oltre 300 caratteri -> invalid_request; salvate (trim, vuoto -> null) solo
--     per la consegna, come l'indirizzo;
--   - p_dest_lat/p_dest_lng: entrambe o nessuna, lat -90..90, lng -180..180 (NaN/infiniti no),
--     altrimenti invalid_request (anche in asporto); salvate solo per la consegna.
-- La vecchia firma a 11 parametri si elimina: le chiamate con 10/11 argomenti restano valide.
-- ---------------------------------------------------------------------------
drop function public.place_order(uuid, uuid, public.order_type, public.time_mode, timestamptz, text, text, text, text, jsonb, uuid);

-- Crea un ordine ricalcolando tutto sui prezzi del database. Ordine dei controlli
-- (decisions.md §2): autenticazione; idempotenza; limiti del payload; blocco del profilo;
-- idempotenza di nuovo; ordini aperti; sede; orari; contatti; righe; premio; totale; insert.
-- Errori: P0001 con il codice nudo come message; per prodotto/opzione/ingrediente l'id
-- colpevole (o il valore del chiamante, troncato a 100 caratteri) in DETAIL e un HINT.
-- Un totale oltre numeric(8,2) (> 999999,99) è respinto con invalid_request.
create function public.place_order(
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
  p_dest_lng double precision default null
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

  -- 8. orari. requested_time è troncato al minuto PRIMA di ogni controllo e salvato così
  --    (decisions §11): un orario lasciato invariato non differisce mai per i secondi.
  v_requested := date_trunc('minute', p_requested_time);
  if p_time_mode = 'asap' then
    if not public.opening_hours_contains(v_loc.opening_hours, now()) then
      raise exception using errcode = 'P0001', message = 'location_closed';
    end if;
    v_requested := null;
  else
    if v_requested is null
       or v_requested < now() + make_interval(mins => v_loc.min_lead_minutes)
       or v_requested > now() + interval '7 days'
       or not public.opening_hours_contains(v_loc.opening_hours, v_requested) then
      raise exception using errcode = 'P0001', message = 'invalid_time';
    end if;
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

  -- 12. totale
  v_fee := case when p_type = 'delivery' then v_loc.delivery_fee else 0 end;
  v_total := v_subtotal + v_fee;
  if v_total > 999999.99 then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'totale oltre il massimo consentito';
  end if;

  -- 13. insert. Il blocco del profilo serializza solo lo stesso utente: se un ALTRO utente ha
  --     inserito la stessa chiave nel frattempo, "on conflict do nothing" non restituisce righe
  --     e si risponde idempotency_conflict invece di un 23505 grezzo.
  insert into public.orders (idempotency_key, user_id, location_id, type, time_mode, requested_time,
                             subtotal, delivery_fee, total, phone, email, address, note,
                             customer_name, address_notes, dest_lat, dest_lng)
  values (p_idempotency_key, v_uid, v_loc.id, p_type, p_time_mode, v_requested,
          v_subtotal, v_fee, v_total, v_phone, v_email, v_address, nullif(btrim(p_note), ''),
          v_customer_name, v_address_notes, v_dest_lat, v_dest_lng)
  on conflict (idempotency_key) do nothing
  returning id into v_order_id;
  if v_order_id is null then
    raise exception using errcode = 'P0001', message = 'idempotency_conflict';
  end if;

  insert into public.order_items (order_id, product_id, product_name, quantity, unit_price, addons, removed_ingredients, position)
  select v_order_id, (l ->> 'product_id')::uuid, l ->> 'product_name', (l ->> 'quantity')::int,
         (l ->> 'unit_price')::numeric, l -> 'addons', l -> 'removed_ingredients', t.n::smallint
    from jsonb_array_elements(v_lines) with ordinality as t(l, n);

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
                                     text, text, double precision, double precision)
  from public, anon, service_role;
grant execute on function public.place_order(uuid, uuid, public.order_type, public.time_mode, timestamptz, text, text, text, text, jsonb, uuid,
                                     text, text, double precision, double precision)
  to authenticated;

-- ---------------------------------------------------------------------------
-- Consegne disponibili per il rider chiamante (in turno): ordini 'delivery' in stato 'pronto',
-- senza rider, della sede del suo turno aperto. Solo dati minimi: niente telefono, email, nota,
-- address_notes. items_count = numero di righe dell'ordine (come nel payload new_order di 0007).
-- Ordinati per coalesce(promised_time, requested_time, created_at), poi id.
-- Errori: not_authenticated; forbidden (ruolo diverso da rider); not_in_shift.
-- ---------------------------------------------------------------------------
create function public.available_deliveries()
returns table (id uuid, customer_name text, address text, requested_time timestamptz, promised_time timestamptz,
               items_count int, total numeric, dest_lat double precision, dest_lng double precision, created_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_location uuid;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  select p.role into v_role from public.profiles p where p.id = v_uid;
  if v_role is distinct from 'rider' then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  select s.location_id into v_location from public.rider_shifts s where s.rider_id = v_uid and s.ended_at is null;
  if not found then
    raise exception using errcode = 'P0001', message = 'not_in_shift';
  end if;
  return query
    select o.id, o.customer_name, o.address, o.requested_time, o.promised_time,
           (select count(*)::int from public.order_items i where i.order_id = o.id),
           o.total::numeric, o.dest_lat, o.dest_lng, o.created_at
      from public.orders o
     where o.location_id = v_location
       and o.type = 'delivery' and o.status = 'pronto' and o.rider_id is null
     order by coalesce(o.promised_time, o.requested_time, o.created_at), o.id;
end $$;

-- ---------------------------------------------------------------------------
-- Il rider prende in carico una consegna. Errori: not_authenticated; forbidden (non rider, o
-- ordine di un'altra sede); not_in_shift; order_not_found; already_claimed (ha già un rider);
-- invalid_transition (non delivery o non 'pronto'). Effetti: rider, turno, rider_claimed_at,
-- stato 'in_consegna', notifica order_status al cliente (come set_order_status), evento 'claim'.
-- Concorrenza: due rider sullo stesso ordine si serializzano sul FOR UPDATE dell'ordine; il
-- secondo rilegge la riga aggiornata e riceve already_claimed.
-- ---------------------------------------------------------------------------
create function public.claim_delivery(p_order_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_shift public.rider_shifts%rowtype;
  v_order public.orders%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  select p.role into v_role from public.profiles p where p.id = v_uid;
  if v_role is distinct from 'rider' then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  -- FOR SHARE: end_shift/close_shift (FOR UPDATE) non chiudono il turno finché la presa non è
  -- conclusa; se il turno è stato chiuso nel frattempo la riga non è più "aperta" -> not_in_shift
  select * into v_shift from public.rider_shifts s where s.rider_id = v_uid and s.ended_at is null for share;
  if not found then
    raise exception using errcode = 'P0001', message = 'not_in_shift';
  end if;
  select * into v_order from public.orders o where o.id = p_order_id for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'order_not_found';
  end if;
  if v_order.location_id <> v_shift.location_id then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  if v_order.rider_id is not null then
    raise exception using errcode = 'P0001', message = 'already_claimed';
  end if;
  if v_order.type <> 'delivery' or v_order.status <> 'pronto' then
    raise exception using errcode = 'P0001', message = 'invalid_transition';
  end if;
  update public.orders
     set status = 'in_consegna', rider_id = v_uid, rider_shift_id = v_shift.id, rider_claimed_at = now()
   where id = p_order_id;
  insert into public.rider_events (order_id, rider_id, kind, actor_id) values (p_order_id, v_uid, 'claim', v_uid);
  perform public.queue_order_notification(p_order_id, 'order_status');
end $$;

-- ---------------------------------------------------------------------------
-- Rilascia una consegna (il rider assegnato, lo staff della sede o l'admin): solo se
-- 'in_consegna'. Una consegna 'in_consegna' senza rider (messa così dallo staff, o rider cancellato)
-- la possono rilasciare solo staff e admin (evento con rider null). Torna 'pronto', azzera rider, turno, presa e near_notified_at;
-- evento 'release' (rider = chi l'aveva, autore = chiamante). NESSUNA notifica al cliente: il
-- rilascio è un fatto interno, il cliente vedrà la nuova presa in carico.
-- Errori: not_authenticated; order_not_found; forbidden; invalid_transition.
-- ---------------------------------------------------------------------------
create function public.release_delivery(p_order_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_order public.orders%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  select * into v_order from public.orders o where o.id = p_order_id for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'order_not_found';
  end if;
  if not (coalesce(v_order.rider_id = v_uid, false)
          or public.is_admin()
          or coalesce(public.staff_location() = v_order.location_id, false)) then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  if v_order.status <> 'in_consegna' then
    raise exception using errcode = 'P0001', message = 'invalid_transition';
  end if;
  update public.orders
     set status = 'pronto', rider_id = null, rider_shift_id = null, rider_claimed_at = null, near_notified_at = null
   where id = p_order_id;
  insert into public.rider_events (order_id, rider_id, kind, actor_id) values (p_order_id, v_order.rider_id, 'release', v_uid);
end $$;

-- ---------------------------------------------------------------------------
-- Il rider assegnato conclude la consegna indicando il pagamento ('cash' | 'pos').
-- Errori: not_authenticated; order_not_found; forbidden (non è il rider assegnato: anche staff e
-- admin, che usano set_order_status); invalid_payment; invalid_transition (non 'in_consegna').
-- Effetti identici al percorso set_order_status(…, 'completato'): stessa sequenza update ->
-- accrue_order_points -> queue_order_notification('order_status'); in più delivered_at,
-- paid_with ed evento 'complete'.
-- ---------------------------------------------------------------------------
create function public.complete_delivery(p_order_id uuid, p_paid_with text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_order public.orders%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  select * into v_order from public.orders o where o.id = p_order_id for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'order_not_found';
  end if;
  if not coalesce(v_order.rider_id = v_uid, false) then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  if p_paid_with is null or p_paid_with not in ('cash', 'pos') then
    raise exception using errcode = 'P0001', message = 'invalid_payment';
  end if;
  if v_order.status <> 'in_consegna' then
    raise exception using errcode = 'P0001', message = 'invalid_transition';
  end if;
  update public.orders
     set status = 'completato', delivered_at = now(), paid_with = p_paid_with
   where id = p_order_id;
  perform public.accrue_order_points(p_order_id);
  perform public.queue_order_notification(p_order_id, 'order_status');
  insert into public.rider_events (order_id, rider_id, kind, actor_id) values (p_order_id, v_uid, 'complete', v_uid);
end $$;

revoke all on function public.available_deliveries() from public, anon, service_role;
revoke all on function public.claim_delivery(uuid) from public, anon, service_role;
revoke all on function public.release_delivery(uuid) from public, anon, service_role;
revoke all on function public.complete_delivery(uuid, text) from public, anon, service_role;
grant execute on function public.available_deliveries() to authenticated;
grant execute on function public.claim_delivery(uuid) to authenticated;
grant execute on function public.release_delivery(uuid) to authenticated;
grant execute on function public.complete_delivery(uuid, text) to authenticated;
