-- 0027 domande per i gruppi di opzioni (decisions §42, richiesta del titolare).
-- Ogni gruppo di opzioni può avere una `question` («Vuoi aggiungere salse?») e un `sort_order`:
-- l'app clienti mostra i gruppi come domande ordinate; senza domanda usa il nome (come prima).
-- Nessuna regola di prezzo cambia e `place_order` NON viene toccata: i controlli min/max restano
-- quelli del server. RLS invariata (le colonne nuove ereditano le policy della tabella).
-- Idempotente (add column if not exists, drop constraint if exists, create or replace).

alter table public.option_groups add column if not exists question text;
alter table public.option_groups add column if not exists sort_order int not null default 0;

alter table public.option_groups drop constraint if exists option_groups_question_len;
alter table public.option_groups add constraint option_groups_question_len
  check (question is null or char_length(question) between 1 and 120);

-- save_product (0008) ridefinita: stessa firma e stessi grant; in più legge `question` per ogni
-- gruppo (facoltativa, ≤ 120 caratteri, vuota = nessuna domanda; chiave assente = invariata) e dà
-- ai gruppi nuovi un sort_order in coda. Il resto del corpo è identico a 0008.
create or replace function public.save_product(p_product jsonb) returns uuid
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
  v_question text;
  v_has_q boolean;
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
    -- «Domanda» (0027): testo facoltativo, max 120 caratteri; vuoto = nessuna domanda. Se la chiave
    -- manca nel payload (client vecchio) la domanda esistente resta com'è.
    v_has_q := v_g ? 'question';
    v_question := public.menu_text(v_g -> 'question', 120, 'groups.question');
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
      'min_select', v_min, 'max_select', v_max,
      'has_question', v_has_q, 'question', v_question, 'options', v_norm_opts));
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
      -- un gruppo nuovo va in fondo (sort_order = ultimo + 10)
      insert into public.option_groups (product_id, name, min_select, max_select, question, sort_order)
      values (v_id, v_g ->> 'name', (v_g ->> 'min_select')::int, (v_g ->> 'max_select')::int,
              v_g ->> 'question',
              (select coalesce(max(x.sort_order), 0) + 10 from public.option_groups x where x.product_id = v_id))
      returning id into v_gid;
    else
      update public.option_groups
         set name = v_g ->> 'name', min_select = (v_g ->> 'min_select')::int, max_select = (v_g ->> 'max_select')::int,
             question = case when (v_g ->> 'has_question')::boolean then v_g ->> 'question' else question end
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