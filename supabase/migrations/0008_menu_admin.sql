-- 0008 menu (pannello): save_product (admin, atomica) e set_product_availability (admin o
-- staff della sede). Helper tipizzati menu_* interni: leggono valori jsonb e sollevano codici
-- di dominio (P0001) invece di errori di cast grezzi; nessun client li esegue.
--
-- save_product(p_product jsonb) -> uuid. Forma del payload:
--   {"id"?: uuid, "category_id": uuid, "name": text, "description"?: text, "image_url"?: text,
--    "base_price": number, "available": bool,
--    "groups": [{"id"?, "name", "min_select": int, "max_select": int,
--                "options": [{"id"?, "name", "extra_price": number, "available": bool}]}],
--    "ingredients": [{"id"?, "name", "removable": bool}]}
-- Gruppi, opzioni e ingredienti sono SOSTITUITI dal payload: le righe con id assente dal payload
-- si cancellano, gli id presenti si aggiornano sul posto, le voci senza id si inseriscono.
-- Lo storico degli ordini non dipende da queste righe (order_items conserva i nomi; nessun FK).
-- Errori: not_authenticated, forbidden, invalid_payload (forma/tipi, id duplicati, id altrui o
-- inesistenti, limiti: 20 gruppi, 50 opzioni per gruppo, 100 ingredienti), invalid_price
-- (negativo, più di 2 decimali, >= 1000000), invalid_group (min/max non interi, min < 0,
-- min > max, min > numero di opzioni del gruppo), category_not_found. Tutto o niente: un errore non lascia modifiche.

-- uuid da una stringa jsonb canonica; assente/null -> null; altro -> invalid_payload.
create function public.menu_uuid(p jsonb, p_what text) returns uuid
language plpgsql immutable set search_path = '' as $$
begin
  if p is null or jsonb_typeof(p) = 'null' then return null; end if;
  if jsonb_typeof(p) <> 'string'
     or (p #>> '{}') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception using errcode = 'P0001', message = 'invalid_payload', hint = p_what || ': uuid non valido';
  end if;
  return (p #>> '{}')::uuid;
end $$;

-- ripulisce i bordi da spazi Unicode (btrim toglie solo U+0020): tab, a capo, NBSP, spazi larghi,
-- separatori di riga/paragrafo, BOM.
create function public.menu_trim(p text) returns text
language sql immutable set search_path = '' as $$
  select regexp_replace(p, '^[[:space:]\u00a0\u1680\u2000-\u200b\u2028\u2029\u202f\u205f\u3000\ufeff]+|[[:space:]\u00a0\u1680\u2000-\u200b\u2028\u2029\u202f\u205f\u3000\ufeff]+$', '', 'g')
$$;

-- testo obbligatorio: stringa, ripulita dagli spazi, 1..p_max caratteri; altrimenti invalid_payload.
create function public.menu_name(p jsonb, p_max int, p_what text) returns text
language plpgsql immutable set search_path = '' as $$
declare v text;
begin
  if p is null or jsonb_typeof(p) <> 'string' then
    raise exception using errcode = 'P0001', message = 'invalid_payload', hint = p_what || ': testo obbligatorio';
  end if;
  v := public.menu_trim(p #>> '{}');
  if v = '' or char_length(v) > p_max then
    raise exception using errcode = 'P0001', message = 'invalid_payload', hint = p_what || ': da 1 a ' || p_max || ' caratteri';
  end if;
  return v;
end $$;

-- testo facoltativo: assente/null/vuoto -> null; stringa ripulita al massimo p_max caratteri.
create function public.menu_text(p jsonb, p_max int, p_what text) returns text
language plpgsql immutable set search_path = '' as $$
declare v text;
begin
  if p is null or jsonb_typeof(p) = 'null' then return null; end if;
  if jsonb_typeof(p) <> 'string' then
    raise exception using errcode = 'P0001', message = 'invalid_payload', hint = p_what || ': deve essere testo';
  end if;
  v := nullif(public.menu_trim(p #>> '{}'), '');
  if char_length(v) > p_max then
    raise exception using errcode = 'P0001', message = 'invalid_payload', hint = p_what || ': oltre ' || p_max || ' caratteri';
  end if;
  return v;
end $$;

-- prezzo: numero jsonb (non stringa) -> invalid_payload; negativo, >= 1000000 (numeric(8,2))
-- o con più di 2 decimali -> invalid_price (mai arrotondato, mai 22003).
create function public.menu_price(p jsonb, p_what text) returns numeric
language plpgsql immutable set search_path = '' as $$
declare v numeric;
begin
  if p is null or jsonb_typeof(p) <> 'number' then
    raise exception using errcode = 'P0001', message = 'invalid_payload', hint = p_what || ': deve essere un numero';
  end if;
  v := (p #>> '{}')::numeric;
  if v < 0 or v >= 1000000 or v <> round(v, 2) then
    raise exception using errcode = 'P0001', message = 'invalid_price', hint = p_what || ': da 0 a 999999.99, al massimo 2 decimali';
  end if;
  return v;
end $$;

-- limite di un gruppo: numero jsonb -> altrimenti invalid_payload; intero >= 0 entro int ->
-- altrimenti invalid_group.
create function public.menu_int(p jsonb, p_what text) returns int
language plpgsql immutable set search_path = '' as $$
declare v numeric;
begin
  if p is null or jsonb_typeof(p) <> 'number' then
    raise exception using errcode = 'P0001', message = 'invalid_payload', hint = p_what || ': deve essere un numero';
  end if;
  v := (p #>> '{}')::numeric;
  if v <> trunc(v) or v < 0 or v > 2147483647 then
    raise exception using errcode = 'P0001', message = 'invalid_group', hint = p_what || ': intero non negativo';
  end if;
  return v::int;
end $$;

-- booleano jsonb obbligatorio; altrimenti invalid_payload.
create function public.menu_bool(p jsonb, p_what text) returns boolean
language plpgsql immutable set search_path = '' as $$
begin
  if p is null or jsonb_typeof(p) <> 'boolean' then
    raise exception using errcode = 'P0001', message = 'invalid_payload', hint = p_what || ': deve essere true o false';
  end if;
  return (p #>> '{}')::boolean;
end $$;

-- array jsonb obbligatorio di al massimo p_max oggetti; altrimenti invalid_payload.
create function public.menu_array(p jsonb, p_max int, p_what text) returns jsonb
language plpgsql immutable set search_path = '' as $$
begin
  if p is null or jsonb_typeof(p) <> 'array' then
    raise exception using errcode = 'P0001', message = 'invalid_payload', hint = p_what || ': deve essere un array';
  end if;
  if jsonb_array_length(p) > p_max then
    raise exception using errcode = 'P0001', message = 'invalid_payload', hint = p_what || ': al massimo ' || p_max || ' elementi';
  end if;
  if exists (select 1 from jsonb_array_elements(p) e where jsonb_typeof(e) <> 'object') then
    raise exception using errcode = 'P0001', message = 'invalid_payload', hint = p_what || ': ogni elemento deve essere un oggetto';
  end if;
  return p;
end $$;

revoke all on function public.menu_trim(text) from public, anon, authenticated, service_role;
revoke all on function public.menu_uuid(jsonb, text) from public, anon, authenticated, service_role;
revoke all on function public.menu_name(jsonb, int, text) from public, anon, authenticated, service_role;
revoke all on function public.menu_text(jsonb, int, text) from public, anon, authenticated, service_role;
revoke all on function public.menu_price(jsonb, text) from public, anon, authenticated, service_role;
revoke all on function public.menu_int(jsonb, text) from public, anon, authenticated, service_role;
revoke all on function public.menu_bool(jsonb, text) from public, anon, authenticated, service_role;
revoke all on function public.menu_array(jsonb, int, text) from public, anon, authenticated, service_role;

create function public.save_product(p_product jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
  v_category uuid;
  v_name text;
  v_description text;
  v_image text;
  v_price numeric;
  v_available boolean;
  v_groups jsonb;
  v_ingredients jsonb;
  v_g jsonb;
  v_o jsonb;
  v_i jsonb;
  v_gid uuid;
  v_oid uuid;
  v_iid uuid;
  v_min int;
  v_max int;
  v_gids uuid[] := '{}';
  v_oids uuid[] := '{}';
  v_iids uuid[] := '{}';
  v_group_oids uuid[];
  v_opts jsonb;
  v_norm_groups jsonb := '[]';
  v_norm_opts jsonb;
  v_norm_ings jsonb := '[]';
begin
  -- 1. autenticazione e autorizzazione (prima di guardare il payload)
  if auth.uid() is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  if not public.is_admin() then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;

  -- 2. prodotto
  if p_product is null or jsonb_typeof(p_product) <> 'object' then
    raise exception using errcode = 'P0001', message = 'invalid_payload', hint = 'il payload deve essere un oggetto';
  end if;
  v_id := public.menu_uuid(p_product -> 'id', 'id');
  v_category := public.menu_uuid(p_product -> 'category_id', 'category_id');
  if v_category is null then
    raise exception using errcode = 'P0001', message = 'invalid_payload', hint = 'category_id obbligatorio';
  end if;
  v_name := public.menu_name(p_product -> 'name', 200, 'name');
  v_description := public.menu_text(p_product -> 'description', 2000, 'description');
  v_image := public.menu_text(p_product -> 'image_url', 2000, 'image_url');
  if v_image is not null and v_image !~* '^https?://[^[:space:]]+$' then
    raise exception using errcode = 'P0001', message = 'invalid_payload', hint = 'image_url: indirizzo http(s)';
  end if;
  v_price := public.menu_price(p_product -> 'base_price', 'base_price');
  v_available := public.menu_bool(p_product -> 'available', 'available');
  v_groups := public.menu_array(p_product -> 'groups', 20, 'groups');
  v_ingredients := public.menu_array(p_product -> 'ingredients', 100, 'ingredients');

  if v_id is not null then
    perform 1 from public.products p where p.id = v_id for update;
    if not found then
      raise exception using errcode = 'P0001', message = 'invalid_payload', hint = 'prodotto inesistente';
    end if;
  end if;
  -- key share: una cancellazione concorrente della categoria attende questa transazione (altrimenti
  -- l'insert/update del prodotto fallirebbe con un 23503 grezzo invece di category_not_found).
  perform 1 from public.categories c where c.id = v_category for key share;
  if not found then
    raise exception using errcode = 'P0001', message = 'category_not_found';
  end if;

  -- 3. validazione completa di gruppi, opzioni e ingredienti (nessuna scrittura finora)
  for v_g in select value from jsonb_array_elements(v_groups) loop
    v_gid := public.menu_uuid(v_g -> 'id', 'groups.id');
    if v_gid is not null then
      if v_gid = any(v_gids) then
        raise exception using errcode = 'P0001', message = 'invalid_payload', detail = v_gid::text, hint = 'id gruppo ripetuto';
      end if;
      if v_id is null or not exists (select 1 from public.option_groups g where g.id = v_gid and g.product_id = v_id) then
        raise exception using errcode = 'P0001', message = 'invalid_payload', detail = v_gid::text, hint = 'gruppo non di questo prodotto';
      end if;
      v_gids := v_gids || v_gid;
    end if;
    v_min := public.menu_int(v_g -> 'min_select', 'min_select');
    v_max := public.menu_int(v_g -> 'max_select', 'max_select');
    if v_min > v_max then
      raise exception using errcode = 'P0001', message = 'invalid_group', hint = 'min_select oltre max_select';
    end if;
    v_opts := public.menu_array(v_g -> 'options', 50, 'options');
    -- min_select oltre il numero di opzioni (tutte, anche non disponibili) non è mai soddisfacibile;
    -- max_select oltre il numero di opzioni resta ammesso (limite superiore innocuo).
    if v_min > jsonb_array_length(v_opts) then
      raise exception using errcode = 'P0001', message = 'invalid_group', hint = 'min_select oltre il numero di opzioni';
    end if;
    v_norm_opts := '[]';
    for v_o in select value from jsonb_array_elements(v_opts) loop
      v_oid := public.menu_uuid(v_o -> 'id', 'options.id');
      if v_oid is not null then
        if v_oid = any(v_oids) then
          raise exception using errcode = 'P0001', message = 'invalid_payload', detail = v_oid::text, hint = 'id opzione ripetuto';
        end if;
        if v_gid is null or not exists (select 1 from public.options o where o.id = v_oid and o.group_id = v_gid) then
          raise exception using errcode = 'P0001', message = 'invalid_payload', detail = v_oid::text, hint = 'opzione non di questo gruppo';
        end if;
        v_oids := v_oids || v_oid;
      end if;
      v_norm_opts := v_norm_opts || jsonb_build_array(jsonb_build_object(
        'id', v_oid,
        'name', public.menu_name(v_o -> 'name', 200, 'options.name'),
        'extra_price', public.menu_price(v_o -> 'extra_price', 'extra_price'),
        'available', public.menu_bool(v_o -> 'available', 'options.available')));
    end loop;
    v_norm_groups := v_norm_groups || jsonb_build_array(jsonb_build_object(
      'id', v_gid,
      'name', public.menu_name(v_g -> 'name', 200, 'groups.name'),
      'min_select', v_min, 'max_select', v_max, 'options', v_norm_opts));
  end loop;

  for v_i in select value from jsonb_array_elements(v_ingredients) loop
    v_iid := public.menu_uuid(v_i -> 'id', 'ingredients.id');
    if v_iid is not null then
      if v_iid = any(v_iids) then
        raise exception using errcode = 'P0001', message = 'invalid_payload', detail = v_iid::text, hint = 'id ingrediente ripetuto';
      end if;
      if v_id is null or not exists (select 1 from public.product_ingredients i where i.id = v_iid and i.product_id = v_id) then
        raise exception using errcode = 'P0001', message = 'invalid_payload', detail = v_iid::text, hint = 'ingrediente non di questo prodotto';
      end if;
      v_iids := v_iids || v_iid;
    end if;
    v_norm_ings := v_norm_ings || jsonb_build_array(jsonb_build_object(
      'id', v_iid,
      'name', public.menu_name(v_i -> 'name', 200, 'ingredients.name'),
      'removable', public.menu_bool(v_i -> 'removable', 'removable')));
  end loop;

  -- 4. scrittura (stessa transazione: un errore annulla tutto)
  if v_id is null then
    insert into public.products (category_id, name, description, image_url, base_price, available)
    values (v_category, v_name, v_description, v_image, v_price, v_available)
    returning id into v_id;
  else
    update public.products
       set category_id = v_category, name = v_name, description = v_description,
           image_url = v_image, base_price = v_price, available = v_available
     where id = v_id;
  end if;

  delete from public.option_groups g where g.product_id = v_id and not (g.id = any(v_gids));
  delete from public.product_ingredients i where i.product_id = v_id and not (i.id = any(v_iids));

  for v_g in select value from jsonb_array_elements(v_norm_groups) loop
    v_gid := (v_g ->> 'id')::uuid;
    if v_gid is null then
      insert into public.option_groups (product_id, name, min_select, max_select)
      values (v_id, v_g ->> 'name', (v_g ->> 'min_select')::int, (v_g ->> 'max_select')::int)
      returning id into v_gid;
    else
      update public.option_groups
         set name = v_g ->> 'name', min_select = (v_g ->> 'min_select')::int, max_select = (v_g ->> 'max_select')::int
       where id = v_gid;
    end if;
    select coalesce(array_agg((o ->> 'id')::uuid) filter (where o ->> 'id' is not null), '{}')
      into v_group_oids from jsonb_array_elements(v_g -> 'options') o;
    delete from public.options o where o.group_id = v_gid and not (o.id = any(v_group_oids));
    for v_o in select value from jsonb_array_elements(v_g -> 'options') loop
      v_oid := (v_o ->> 'id')::uuid;
      if v_oid is null then
        insert into public.options (group_id, name, extra_price, available)
        values (v_gid, v_o ->> 'name', (v_o ->> 'extra_price')::numeric, (v_o ->> 'available')::boolean);
      else
        update public.options
           set name = v_o ->> 'name', extra_price = (v_o ->> 'extra_price')::numeric, available = (v_o ->> 'available')::boolean
         where id = v_oid;
      end if;
    end loop;
  end loop;

  for v_i in select value from jsonb_array_elements(v_norm_ings) loop
    v_iid := (v_i ->> 'id')::uuid;
    if v_iid is null then
      insert into public.product_ingredients (product_id, name, removable)
      values (v_id, v_i ->> 'name', (v_i ->> 'removable')::boolean);
    else
      update public.product_ingredients
         set name = v_i ->> 'name', removable = (v_i ->> 'removable')::boolean
       where id = v_iid;
    end if;
  end loop;

  return v_id;
end $$;
revoke all on function public.save_product(jsonb) from public, anon, service_role;
grant execute on function public.save_product(jsonb) to authenticated;

-- Disponibilità di un prodotto in una sede (interruttore "esaurito"). Admin ovunque, staff solo
-- della propria sede (guardia NULL-safe). L'autorizzazione precede la ricerca della riga: lo
-- staff di un'altra sede riceve sempre forbidden e non scopre se il prodotto c'è.
create function public.set_product_availability(p_location_id uuid, p_product_id uuid, p_available boolean)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  if not (public.is_admin() or coalesce(public.staff_location() = p_location_id, false)) then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  if p_location_id is null or p_product_id is null or p_available is null then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'sede, prodotto e disponibilità obbligatori';
  end if;
  update public.location_products lp
     set available = p_available
   where lp.location_id = p_location_id and lp.product_id = p_product_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'product_not_in_location';
  end if;
end $$;
revoke all on function public.set_product_availability(uuid, uuid, boolean) from public, anon, service_role;
grant execute on function public.set_product_availability(uuid, uuid, boolean) to authenticated;
