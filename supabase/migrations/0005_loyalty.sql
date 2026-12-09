-- 0005 fedeltà: loyalty_rules, rewards, loyalty_ledger, loyalty_balance, accrue_order_points;
-- place_order, set_order_status e apply_order_cancel ridefiniti con create or replace (stessa
-- firma, stessi attributi e grant; corpo copiato da 0003/0004 e cambiato solo nelle righe della
-- fedeltà: riscatto, accredito al completamento, storno all'annullo).

-- Regola di accredito: al massimo UNA attiva (indice univoco parziale). category_ids null = tutte
-- le categorie; mai array vuoto (sarebbe "nessuna categoria", ambiguo con null).
create table public.loyalty_rules (
  id uuid primary key default gen_random_uuid(),
  mode text not null check (mode in ('per_euro', 'per_item')),
  points_per_unit numeric not null check (points_per_unit > 0 and points_per_unit <= 1000),
  category_ids uuid[] check (category_ids is null or cardinality(category_ids) > 0),
  active boolean not null default true
);
create unique index loyalty_rules_one_active on public.loyalty_rules (active) where active;

create table public.rewards (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 1 and 100),
  points_cost int not null check (points_cost > 0 and points_cost <= 1000000),
  active boolean not null default true
);

-- Registro dei punti (saldo = somma dei delta). Appartiene all'utente: cancellato l'utente
-- (auth.users) si cancellano anche i suoi movimenti (on delete cascade). order_id resta come
-- riferimento storico (on delete set null). unique (order_id, reason): un solo accredito, un solo
-- riscatto e un solo storno per ordine (le righe senza ordine non sono vincolate: NULL distinti).
create table public.loyalty_ledger (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  order_id uuid references public.orders(id) on delete set null,
  delta int not null check (delta <> 0),
  reason text not null check (reason in ('order_earn', 'reward_redeem', 'reward_refund')),
  created_at timestamptz not null default now(),
  unique (order_id, reason)
);
create index loyalty_ledger_user_id_idx on public.loyalty_ledger(user_id);

-- RLS. Regole: solo admin. Premi: lettura pubblica dei soli attivi + policy admin separata (solo
-- authenticated: is_admin() non è eseguibile da anon, decisions.md §7). Registro: il cliente legge
-- le proprie righe, l'admin tutte; nessuna scrittura dai client (nemmeno admin): solo le funzioni.
alter table public.loyalty_rules enable row level security;
alter table public.rewards enable row level security;
alter table public.loyalty_ledger enable row level security;
revoke all on public.loyalty_rules, public.rewards, public.loyalty_ledger from public, anon, authenticated;
grant select, insert, update, delete on public.loyalty_rules to authenticated;
grant select on public.rewards to anon, authenticated;
grant insert, update, delete on public.rewards to authenticated;
grant select on public.loyalty_ledger to authenticated;

create policy loyalty_rules_admin on public.loyalty_rules for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
create policy rewards_select_active on public.rewards for select to anon, authenticated
  using (active);
create policy rewards_admin on public.rewards for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
create policy loyalty_ledger_select on public.loyalty_ledger for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

-- Saldo punti: a se stessi o all'admin (altrimenti forbidden; senza sub not_authenticated).
create function public.loyalty_balance(p_user uuid) returns int
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  if not (coalesce(p_user = v_uid, false) or public.is_admin()) then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  return (select coalesce(sum(l.delta), 0) from public.loyalty_ledger l where l.user_id = p_user);
end $$;
revoke all on function public.loyalty_balance(uuid) from public, anon, service_role;
grant execute on function public.loyalty_balance(uuid) to authenticated;

-- Accredito dei punti di un ordine (chiamata da set_order_status al passaggio a 'completato',
-- nella stessa transazione). Regola attiva ADESSO (nessuna -> nulla). Righe contate: non premio e,
-- se category_ids è impostato, con prodotto (ancora esistente) di una categoria ammessa; con
-- category_ids null contano tutte, anche quelle di prodotti cancellati.
--   per_euro: floor(somma((unit_price + somma prezzi aggiunte) × quantità) × points_per_unit),
--             spese di consegna escluse;
--   per_item: floor(somma(quantità) × points_per_unit).
-- Limite: least(…, 1000000) prima del cast a int. Punti <= 0 o ordine senza cliente -> nessuna
-- riga. Idempotente: on conflict (order_id, reason) do nothing. Interna: nessun client la esegue.
create function public.accrue_order_points(p_order_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid;
  v_rule public.loyalty_rules%rowtype;
  v_raw numeric;
  v_points int;
begin
  select o.user_id into v_user from public.orders o where o.id = p_order_id;
  if v_user is null then
    return;
  end if;
  select * into v_rule from public.loyalty_rules r where r.active;
  if not found then
    return;
  end if;

  select case v_rule.mode
           when 'per_euro' then sum((i.unit_price + a.addons_total) * i.quantity) * v_rule.points_per_unit
           when 'per_item' then sum(i.quantity) * v_rule.points_per_unit
         end
    into v_raw
    from public.order_items i
    left join public.products p on p.id = i.product_id
    cross join lateral (
      select coalesce(sum((e ->> 'price')::numeric), 0) as addons_total
        from jsonb_array_elements(i.addons) e
    ) a
   where i.order_id = p_order_id
     and not i.is_reward
     and (v_rule.category_ids is null or p.category_id = any(v_rule.category_ids));

  v_points := least(floor(coalesce(v_raw, 0)), 1000000)::int;
  if v_points <= 0 then
    return;
  end if;
  insert into public.loyalty_ledger (user_id, order_id, delta, reason)
  values (v_user, p_order_id, v_points, 'order_earn')
  on conflict (order_id, reason) do nothing;
end $$;
revoke all on function public.accrue_order_points(uuid) from public, anon, authenticated, service_role;

-- Crea un ordine ricalcolando tutto sui prezzi del database. Ordine dei controlli
-- (decisions.md §2): autenticazione; idempotenza; limiti del payload; blocco del profilo;
-- idempotenza di nuovo; ordini aperti; sede; orari; contatti; righe; premio; totale; insert.
-- Errori: P0001 con il codice nudo come message; per prodotto/opzione/ingrediente l'id
-- colpevole (o il valore del chiamante, troncato a 100 caratteri) in DETAIL e un HINT.
-- Un totale oltre numeric(8,2) (> 999999,99) è respinto con invalid_request.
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

  -- riga premio (prezzo 0, dopo le righe normali; non entra nei totali) e movimento di riscatto
  if p_reward_id is not null then
    insert into public.order_items (order_id, product_id, product_name, quantity, unit_price, is_reward, position)
    values (v_order_id, null, v_reward.name, 1, 0, true, jsonb_array_length(v_lines) + 1);
    insert into public.loyalty_ledger (user_id, order_id, delta, reason)
    values (v_uid, v_order_id, -v_reward.points_cost, 'reward_redeem');
  end if;

  return v_order_id;
end $$;
revoke all on function public.place_order(uuid, uuid, public.order_type, public.time_mode, timestamptz, text, text, text, text, jsonb, uuid)
  from public, anon, service_role;
grant execute on function public.place_order(uuid, uuid, public.order_type, public.time_mode, timestamptz, text, text, text, text, jsonb, uuid)
  to authenticated;

-- Annulla un ordine non finale (stesso codice per cancel_order e set_order_status(…,'annullato')).
-- Interna: il chiamante ha già autenticato, bloccato e autorizzato; qui si riblocca comunque
-- la riga (no-op nella stessa transazione) e si controlla lo stato. Questa migrazione ridefinisce
-- (create or replace) la funzione di 0004 mantenendo firma, attributi e grant, e aggiunge lo
-- storno del premio riscattato.
create or replace function public.apply_order_cancel(p_order_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_status public.order_status;
begin
  select o.status into v_status from public.orders o where o.id = p_order_id for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'order_not_found';
  end if;
  if v_status in ('completato', 'annullato') then
    raise exception using errcode = 'P0001', message = 'invalid_transition';
  end if;
  update public.orders set status = 'annullato' where id = p_order_id;
  -- storno del premio riscattato: -delta della riga reward_redeem dell'ordine (non il costo
  -- attuale del premio); idempotente grazie a unique (order_id, reason)
  insert into public.loyalty_ledger (user_id, order_id, delta, reason)
  select l.user_id, l.order_id, -l.delta, 'reward_refund'
    from public.loyalty_ledger l
   where l.order_id = p_order_id and l.reason = 'reward_redeem'
  on conflict (order_id, reason) do nothing;
  perform public.queue_order_notification(p_order_id, 'order_status');
end $$;
revoke all on function public.apply_order_cancel(uuid) from public, anon, authenticated, service_role;

-- Avanza lo stato (solo staff della sede o admin):
--   accettato -> in_preparazione -> pronto -> completato (pickup)
--                                  pronto -> in_consegna -> completato (delivery)
-- 'annullato' da qualunque stato non finale tramite apply_order_cancel (dopo l'autorizzazione).
-- 'nuovo'/'accettato' (o NULL) non sono mai destinazioni valide qui.
create or replace function public.set_order_status(p_order_id uuid, p_status public.order_status) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_order public.orders%rowtype;
  v_ok boolean;
begin
  if auth.uid() is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  select * into v_order from public.orders o where o.id = p_order_id for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'order_not_found';
  end if;
  if not (public.is_admin() or coalesce(public.staff_location() = v_order.location_id, false)) then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;

  if p_status = 'annullato' then
    perform public.apply_order_cancel(p_order_id);
    return;
  end if;

  v_ok := case p_status
    when 'in_preparazione' then v_order.status = 'accettato'
    when 'pronto'          then v_order.status = 'in_preparazione'
    when 'in_consegna'     then v_order.status = 'pronto' and v_order.type = 'delivery'
    when 'completato'      then (v_order.status = 'pronto' and v_order.type = 'pickup')
                             or (v_order.status = 'in_consegna' and v_order.type = 'delivery')
    else false
  end;
  if not coalesce(v_ok, false) then
    raise exception using errcode = 'P0001', message = 'invalid_transition';
  end if;

  update public.orders set status = p_status where id = p_order_id;
  -- accredito dei punti al completamento (stessa transazione; idempotente)
  if p_status = 'completato' then
    perform public.accrue_order_points(p_order_id);
  end if;
  perform public.queue_order_notification(p_order_id, 'order_status');
end $$;
revoke all on function public.set_order_status(uuid, public.order_status) from public, anon, service_role;
grant execute on function public.set_order_status(uuid, public.order_status) to authenticated;
