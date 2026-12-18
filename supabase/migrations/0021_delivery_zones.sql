-- 0021 zone e orario di consegna per sede (richiesta del titolare dopo il Blocco A della Fase 2;
-- decisions §21).
--
-- - delivery_zones: zone con tariffa e ordine minimo per sede; una sola zona «fuori zona»
--   (is_fallback) per sede. Lettura pubblica delle zone attive (l'app le mostra al checkout,
--   anche agli ospiti), l'admin legge e scrive tutto.
-- - locations.delivery_hours: fasce di consegna nello stesso formato di opening_hours; null =
--   vale l'orario di apertura.
-- - place_order: firma nuova (p_zone_id in coda con default), corpo VIVO di 0011 cambiato solo
--   nei punti 7b (zona), 8b (orario di consegna) e 12 (minimo e tariffa) e nella firma
--   (verificato con diff). Regole:
--     * asporto: nessuna tariffa, nessun minimo, p_zone_id ignorato, orario di apertura;
--     * consegna in una sede CON zone (anche se tutte inattive): p_zone_id obbligatorio, zona
--       attiva della stessa sede, altrimenti invalid_zone; tariffa = fee della zona; totale dei
--       prodotti < min_order -> below_minimum (DETAIL jsonb {subtotal, min_order});
--     * consegna in una sede SENZA zone: comportamento di prima (locations.delivery_fee, nessun
--       minimo); p_zone_id non null -> invalid_zone;
--     * consegna in una sede con zone tutte inattive -> delivery_unavailable (consegne sospese);
--     * delivery_hours è l'orario di ARRIVO: consegna con arrivo fuori fascia (orario richiesto o,
--       per «prima possibile», adesso + min_lead_minutes) -> delivery_closed, dopo i controlli
--       dell'orario di apertura (delivery_arrival_ok).
--   delivery_fee e total si salvano sull'ordine come prima; la zona non si salva (l'indirizzo
--   basta a staff e rider; eventuale colonna in un blocco successivo).

-- ---------------------------------------------------------------------------
-- Zone di consegna
-- ---------------------------------------------------------------------------
create table public.delivery_zones (
  id uuid primary key default gen_random_uuid(),
  location_id uuid not null references public.locations(id) on delete cascade,
  name text not null check (btrim(name) <> '' and char_length(name) <= 60),
  fee numeric(8,2) not null check (fee >= 0),
  min_order numeric(8,2) not null default 0 check (min_order >= 0),
  sort_order int not null default 0,
  active boolean not null default true,
  is_fallback boolean not null default false,
  created_at timestamptz not null default now()
);
create unique index delivery_zones_location_name_key on public.delivery_zones (location_id, lower(btrim(name)));
-- una sola zona «fuori zona» per sede (attiva o no)
create unique index delivery_zones_one_fallback_key on public.delivery_zones (location_id) where is_fallback;

alter table public.delivery_zones enable row level security;
revoke all on public.delivery_zones from public, anon, authenticated, service_role;
grant select on public.delivery_zones to anon;
grant select, insert, update, delete on public.delivery_zones to authenticated;
-- anon non esegue is_admin(): due policy di lettura
create policy delivery_zones_read_anon on public.delivery_zones for select to anon using (active);
create policy delivery_zones_read on public.delivery_zones for select to authenticated
  using (active or public.is_admin());
create policy delivery_zones_admin_write on public.delivery_zones for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- ---------------------------------------------------------------------------
-- Orario di consegna della sede (null = orario di apertura). La colonna eredita i privilegi di
-- tabella di locations (0001: lettura pubblica, scrittura solo admin dalla RLS).
-- ---------------------------------------------------------------------------
alter table public.locations add column delivery_hours jsonb
  constraint locations_delivery_hours_valid check (delivery_hours is null or public.opening_hours_valid(delivery_hours));

-- ---------------------------------------------------------------------------
-- Arrivo di una consegna dentro la fascia di consegna (interna, la usa place_order): l'arrivo è
-- l'orario richiesto o, per «prima possibile» (p_requested null), p_now + p_lead_minutes
-- (aritmetica su timestamptz: corretta al cambio d'ora e a mezzanotte, il giorno è quello
-- dell'arrivo). p_hours null = nessun limite oltre all'orario di apertura -> vero.
-- ---------------------------------------------------------------------------
create function public.delivery_arrival_ok(p_hours jsonb, p_lead_minutes int, p_requested timestamptz, p_now timestamptz)
returns boolean language sql stable set search_path = '' as $$
  select p_hours is null
      or public.opening_hours_contains(p_hours, coalesce(p_requested, p_now + make_interval(mins => coalesce(p_lead_minutes, 0))));
$$;
revoke all on function public.delivery_arrival_ok(jsonb, int, timestamptz, timestamptz) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- place_order con la zona e l'orario di consegna
-- ---------------------------------------------------------------------------
drop function public.place_order(uuid, uuid, public.order_type, public.time_mode, timestamptz, text, text, text, text, jsonb, uuid,
                                 text, text, double precision, double precision);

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
  -- 8b. orario di consegna (0021): la fascia è l'orario di ARRIVO; per «prima possibile» si
  --     controlla adesso + min_lead_minutes (come il primo orario programmabile), per i
  --     programmati l'orario richiesto; delivery_hours null = vale l'orario di apertura
  if p_type = 'delivery'
     and not public.delivery_arrival_ok(v_loc.delivery_hours, v_loc.min_lead_minutes, v_requested, now()) then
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
                                     text, text, double precision, double precision, uuid)
  from public, anon, service_role;
grant execute on function public.place_order(uuid, uuid, public.order_type, public.time_mode, timestamptz, text, text, text, text, jsonb, uuid,
                                     text, text, double precision, double precision, uuid)
  to authenticated;
