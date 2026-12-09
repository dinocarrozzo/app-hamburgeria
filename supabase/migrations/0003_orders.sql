-- 0003 ordini: orders, order_items, notifications_outbox, opening_hours_contains, place_order + RLS.

create type public.order_type as enum ('delivery', 'pickup');
create type public.time_mode as enum ('scheduled', 'asap');
create type public.order_status as enum
  ('nuovo', 'accettato', 'in_preparazione', 'pronto', 'in_consegna', 'completato', 'annullato');

create table public.orders (
  id uuid primary key default gen_random_uuid(),
  idempotency_key uuid not null unique,
  user_id uuid references auth.users(id) on delete set null,
  location_id uuid not null references public.locations(id),
  type public.order_type not null,
  time_mode public.time_mode not null,
  requested_time timestamptz,
  promised_time timestamptz,
  status public.order_status not null default 'nuovo',
  subtotal numeric(8,2) not null check (subtotal >= 0),
  delivery_fee numeric(8,2) not null check (delivery_fee >= 0),
  total numeric(8,2) not null,
  phone text not null,
  email text,
  address text,
  note text,
  created_at timestamptz not null default now(),
  last_alert_at timestamptz,
  check (total = subtotal + delivery_fee)
);
create index orders_user_id_idx on public.orders(user_id);
create index orders_location_id_idx on public.orders(location_id);

create table public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  product_name text not null,
  quantity int not null check (quantity > 0),
  unit_price numeric(8,2) not null check (unit_price >= 0),
  addons jsonb not null default '[]',
  removed_ingredients jsonb not null default '[]',
  is_reward boolean not null default false,
  -- posizione della riga nella richiesta (1..n): pannello e Pushover mostrano le righe in quest'ordine
  position smallint not null check (position >= 1),
  unique (order_id, position) -- l'indice univoco serve anche per le ricerche per order_id
);
create index order_items_product_id_idx on public.order_items(product_id);

-- Coda delle notifiche push (decisions §9, §9.1). Ogni riga è un messaggio per un utente e per
-- un'app (i token push_tokens.app corrispondenti). Il mittente (Edge Function send-push, con
-- service_role) prende i messaggi con claim_outbox_batch e li chiude con finish_outbox (0007):
--   da inviare = sent_at e failed_at nulli, next_attempt_at <= now(), non bloccato (locked_until);
--   attempts = tentativi presi in carico; last_error = ultimo errore (troncato a 500 caratteri);
--   failed_at = abbandonato dopo 5 tentativi.
create table public.notifications_outbox (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references auth.users(id) on delete cascade,
  app text not null default 'customer' check (app in ('customer', 'staff', 'rider')),
  kind text not null,
  payload jsonb not null default '{}',
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  attempts int not null default 0 check (attempts >= 0),
  last_error text check (char_length(last_error) <= 500),
  next_attempt_at timestamptz not null default now(),
  locked_until timestamptz,
  failed_at timestamptz
);
create index notifications_outbox_user_id_idx on public.notifications_outbox(user_id);
create index notifications_outbox_pending_idx on public.notifications_outbox(next_attempt_at, created_at)
  where sent_at is null and failed_at is null;

-- RLS: i client leggono soltanto (cliente i propri, staff la propria sede, admin tutto).
-- Nessuna scrittura diretta: gli ordini nascono solo da place_order.
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.notifications_outbox enable row level security;
revoke all on public.orders, public.order_items, public.notifications_outbox from public, anon, authenticated;
grant select on public.orders, public.order_items to authenticated;

create policy orders_select on public.orders for select to authenticated
  using (
    user_id = auth.uid()
    or coalesce(location_id = public.staff_location(), false)
    or public.is_admin()
  );
create policy order_items_select on public.order_items for select to authenticated
  using (exists (
    select 1 from public.orders o
    where o.id = order_items.order_id
      and (o.user_id = auth.uid()
           or coalesce(o.location_id = public.staff_location(), false)
           or public.is_admin())
  ));

-- Vero se p_at cade in una fascia di p_hours (ora locale Europe/Rome; chiavi mon..sun dal
-- giorno ISO; fasce semiaperte [inizio, fine), "24:00" come fine). Giorno assente/vuoto o
-- dati non validi = chiuso. Interna: nessun client la esegue.
create function public.opening_hours_contains(p_hours jsonb, p_at timestamptz) returns boolean
language plpgsql stable set search_path = '' as $$
declare
  v_local timestamp;
  v_day text;
  v_tod time;
  v_slot jsonb;
begin
  if p_hours is null or p_at is null or jsonb_typeof(p_hours) <> 'object' then return false; end if;
  v_local := p_at at time zone 'Europe/Rome';
  v_day := (array['mon','tue','wed','thu','fri','sat','sun'])[extract(isodow from v_local)::int];
  v_tod := v_local::time;
  if jsonb_typeof(p_hours -> v_day) is distinct from 'array' then return false; end if;
  for v_slot in select value from jsonb_array_elements(p_hours -> v_day) loop
    if v_tod >= (v_slot ->> 0)::time and v_tod < (v_slot ->> 1)::time then return true; end if;
  end loop;
  return false;
exception when others then
  return false;
end $$;
revoke all on function public.opening_hours_contains(jsonb, timestamptz) from public, anon, authenticated, service_role;

-- uuid da un valore jsonb stringa in forma canonica; null altrimenti (mai errori di cast). Interna.
create function public.jsonb_uuid_or_null(p jsonb) returns uuid
language sql immutable set search_path = '' as $$
  select case
    when jsonb_typeof(p) = 'string'
     and (p #>> '{}') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    then (p #>> '{}')::uuid
  end
$$;
revoke all on function public.jsonb_uuid_or_null(jsonb) from public, anon, authenticated, service_role;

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
  p_reward_id uuid default null
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_existing_id uuid;
  v_existing_user uuid;
  v_profile_email text;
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

  -- 4. blocco della riga del profilo (per OGNI ordine): serializza gli ordini dello stesso
  --    utente (idempotenza, limite ordini aperti, riscatto premi)
  select p.email into v_profile_email from public.profiles p where p.id = v_uid for update;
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
  end if;
  v_email := coalesce(nullif(btrim(p_email), ''), v_profile_email);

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

  -- 11. premio: gestito dalla migrazione della fedeltà (create or replace, stessa firma)
  if p_reward_id is not null then
    raise exception using errcode = 'P0001', message = 'reward_not_supported';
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
                             subtotal, delivery_fee, total, phone, email, address, note)
  values (p_idempotency_key, v_uid, v_loc.id, p_type, p_time_mode, v_requested,
          v_subtotal, v_fee, v_total, v_phone, v_email, v_address, nullif(btrim(p_note), ''))
  on conflict (idempotency_key) do nothing
  returning id into v_order_id;
  if v_order_id is null then
    raise exception using errcode = 'P0001', message = 'idempotency_conflict';
  end if;

  insert into public.order_items (order_id, product_id, product_name, quantity, unit_price, addons, removed_ingredients, position)
  select v_order_id, (l ->> 'product_id')::uuid, l ->> 'product_name', (l ->> 'quantity')::int,
         (l ->> 'unit_price')::numeric, l -> 'addons', l -> 'removed_ingredients', t.n::smallint
    from jsonb_array_elements(v_lines) with ordinality as t(l, n);

  return v_order_id;
end $$;
revoke all on function public.place_order(uuid, uuid, public.order_type, public.time_mode, timestamptz, text, text, text, text, jsonb, uuid)
  from public, anon, service_role;
grant execute on function public.place_order(uuid, uuid, public.order_type, public.time_mode, timestamptz, text, text, text, text, jsonb, uuid)
  to authenticated;
