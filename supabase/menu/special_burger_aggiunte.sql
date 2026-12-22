-- Aggiunte «a domande» per Special Burgers e Smashburger (decisions §42). Richiede la migrazione 0027.
-- Per ogni panino delle categorie «Special Burgers» e «Smashburger» crea i gruppi mancanti copiando
-- le opzioni dal prodotto di riferimento «3 Double» (categoria Special Burgers):
--   Salse (gratis) · Formaggio fuso (cheddar, emmental, scamorza) · Formato con doppia carne
--   (solo se il panino non ha già un Formato/Formula e non è già doppio) · Condimenti a pagamento
--   (altri ingredienti, senza i formaggi) · Pane senza glutine;
-- poi imposta `question` e `sort_order` dei gruppi standard (solo dove sono ancora vuoti: le
-- modifiche fatte dal pannello restano). IDEMPOTENTE: si può rieseguire senza duplicare nulla.
-- Un solo blocco `do`: è atomico anche senza begin/commit. Stampa un NOTICE per ogni scelta fatta,
-- comprese le opzioni NON proposte perché l'ingrediente è già nella ricetta (product_ingredients).
-- NON tocca «Panini fai da te», «Panini» né nessun'altra categoria. Non cambia prezzi esistenti.
do $sba$
declare
  v_ref uuid;
  p record;
  v_has_extra boolean;
  v_gid uuid;
  v_paid uuid;
  v_n int;
  r record;
  v_double numeric;
  -- opzione del riferimento -> espressione regolare sul nome di un ingrediente della ricetta
  v_recipe jsonb := '{
    "Barbecue": "bbq|barbecue", "Boscaiola": "boscaiol", "Burger": "salsa burger",
    "Pepe nero": "pepe", "Senape": "mustard|senape",
    "Cheddar": "cheddar", "Emmental": "emmental", "Scamorza": "scamorza",
    "Cipolla caramellata": "cipolla", "Funghi": "funghi", "Giardiniera": "giardiniera",
    "Melanzane": "melanzan", "Pomodori": "pomodor", "Rucola": "rucola",
    "Uovo occhio di bue": "uovo", "Bacon affumicato": "bacon", "Guanciale": "guanciale",
    "Crema d''uovo": "crema d.uovo", "Frittatina": "frittat"}';
  v_cheese text[] := array['Cheddar', 'Emmental', 'Scamorza'];
  v_questions jsonb := '{
    "Salse": "Vuoi aggiungere salse?",
    "Formaggio fuso": "Vuoi aggiungere formaggio fuso?",
    "Formato": "Hai fame esagerata? (doppia carne)",
    "Extra": "Vuoi aggiungere extra formaggio o bacon?",
    "Condimenti gratuiti": "Vuoi aggiungere condimenti gratuiti?",
    "Condimenti a pagamento": "Vuoi aggiungere altri ingredienti?",
    "Pane": "Vuoi il pane senza glutine?"}';
  v_sort jsonb := '{
    "Gusto": 5, "Formula": 5, "Servito": 5, "Salse": 10, "Formaggio fuso": 20, "Formato": 30,
    "Extra": 35, "Condimenti gratuiti": 40, "Condimenti a pagamento": 50, "Pane": 60}';
begin
  select pr.id into v_ref
    from public.products pr join public.categories c on c.id = pr.category_id
   where c.name = 'Special Burgers' and pr.name = '3 Double'
   order by pr.id limit 1;
  if v_ref is null then
    raise exception 'special_burger_aggiunte: prodotto di riferimento «3 Double» (Special Burgers) non trovato';
  end if;

  for p in
    select pr.id, pr.name, pr.description, c.name as cat
      from public.products pr join public.categories c on c.id = pr.category_id
     where c.name in ('Special Burgers', 'Smashburger')
     order by c.name, pr.name, pr.id
  loop
    v_has_extra := exists (select 1 from public.option_groups g where g.product_id = p.id and g.name = 'Extra');

    -- 1. Salse (gratis), dal riferimento
    if not exists (select 1 from public.option_groups g where g.product_id = p.id and g.name = 'Salse') then
      insert into public.option_groups (product_id, name, min_select, max_select)
        select p.id, 'Salse', 0, coalesce(max(g.max_select), 14)
          from public.option_groups g where g.product_id = v_ref and g.name = 'Salse'
        returning id into v_gid;
      insert into public.options (group_id, name, extra_price, available)
        select v_gid, o.name, o.extra_price, true
          from public.options o join public.option_groups g on g.id = o.group_id
         where g.product_id = v_ref and g.name = 'Salse' and o.available
           and not exists (select 1 from public.product_ingredients i
                            where i.product_id = p.id and v_recipe ? o.name and i.name ~* (v_recipe ->> o.name));
      get diagnostics v_n = row_count;
      if v_n = 0 then delete from public.option_groups where id = v_gid; else
        raise notice '[%] Salse: creato con % opzioni', p.name, v_n;
      end if;
      for r in select o.name, i.name as ingr
                 from public.options o join public.option_groups g on g.id = o.group_id
                 join public.product_ingredients i on i.product_id = p.id and v_recipe ? o.name and i.name ~* (v_recipe ->> o.name)
                where g.product_id = v_ref and g.name = 'Salse' loop
        raise notice '[%] Salse: NON proposta «%» (già in ricetta: %)', p.name, r.name, r.ingr;
      end loop;
    end if;

    -- 2. Formaggio fuso (non per i panini con «Extra»: ci sono già extra cheese/bacon a prezzo proprio)
    if not v_has_extra
       and not exists (select 1 from public.option_groups g where g.product_id = p.id and g.name = 'Formaggio fuso') then
      select g.id into v_paid from public.option_groups g
       where g.product_id = p.id and g.name = 'Condimenti a pagamento' order by g.id limit 1;
      insert into public.option_groups (product_id, name, min_select, max_select)
        values (p.id, 'Formaggio fuso', 0, cardinality(v_cheese)) returning id into v_gid;
      v_n := 0;
      -- formaggi già presenti tra i condimenti a pagamento: si SPOSTANO (stesso id opzione)
      if v_paid is not null then
        update public.options set group_id = v_gid where group_id = v_paid and name = any (v_cheese);
        get diagnostics v_n = row_count;
        if v_n > 0 then raise notice '[%] Formaggio fuso: spostati % formaggi da «Condimenti a pagamento»', p.name, v_n; end if;
      end if;
      -- gli altri si copiano dal riferimento (unione dei suoi gruppi a pagamento e formaggio)
      insert into public.options (group_id, name, extra_price, available)
        select distinct on (o.name) v_gid, o.name, o.extra_price, true
          from public.options o join public.option_groups g on g.id = o.group_id
         where g.product_id = v_ref and g.name in ('Condimenti a pagamento', 'Formaggio fuso')
           and o.name = any (v_cheese) and o.available
           and not exists (select 1 from public.options x where x.group_id = v_gid and x.name = o.name)
           and not exists (select 1 from public.product_ingredients i
                            where i.product_id = p.id and v_recipe ? o.name and i.name ~* (v_recipe ->> o.name))
         order by o.name, o.id;
      get diagnostics v_n = row_count;
      for r in select distinct o.name, i.name as ingr
                 from public.options o join public.option_groups g on g.id = o.group_id
                 join public.product_ingredients i on i.product_id = p.id and v_recipe ? o.name and i.name ~* (v_recipe ->> o.name)
                where g.product_id = v_ref and g.name in ('Condimenti a pagamento', 'Formaggio fuso') and o.name = any (v_cheese)
                  and not exists (select 1 from public.options x where x.group_id = v_gid and x.name = o.name) loop
        raise notice '[%] Formaggio fuso: NON proposto «%» (già in ricetta: %)', p.name, r.name, r.ingr;
      end loop;
      if not exists (select 1 from public.options where group_id = v_gid) then
        delete from public.option_groups where id = v_gid;
      else
        raise notice '[%] Formaggio fuso: gruppo creato', p.name;
      end if;
    end if;

    -- 3. Doppia carne: gruppo Formato obbligatorio, solo se manca Formato/Formula e il panino non è già doppio
    if not exists (select 1 from public.option_groups g where g.product_id = p.id and g.name in ('Formato', 'Formula'))
       and coalesce(p.description, '') !~* 'doppio (hamburger|smash|burger)' then
      v_double := case when p.cat = 'Special Burgers' then 4.00 else 3.00 end;
      insert into public.option_groups (product_id, name, min_select, max_select)
        values (p.id, 'Formato', 1, 1) returning id into v_gid;
      insert into public.options (group_id, name, extra_price, available)
        values (v_gid, 'Normale', 0, true), (v_gid, 'Doppia carne', v_double, true);
      raise notice '[%] Formato: creato (Normale / Doppia carne +%)', p.name, v_double;
    elsif not exists (select 1 from public.option_groups g where g.product_id = p.id and g.name in ('Formato', 'Formula')) then
      raise notice '[%] Formato: NON creato (il panino è già doppio per la descrizione)', p.name;
    end if;

    -- 4. Altri ingredienti = condimenti a pagamento (senza formaggi), dal riferimento
    if not v_has_extra
       and not exists (select 1 from public.option_groups g where g.product_id = p.id and g.name = 'Condimenti a pagamento') then
      insert into public.option_groups (product_id, name, min_select, max_select)
        select p.id, 'Condimenti a pagamento', 0, coalesce(max(g.max_select), 20)
          from public.option_groups g where g.product_id = v_ref and g.name = 'Condimenti a pagamento'
        returning id into v_gid;
      insert into public.options (group_id, name, extra_price, available)
        select distinct on (o.name) v_gid, o.name, o.extra_price, true
          from public.options o join public.option_groups g on g.id = o.group_id
         where g.product_id = v_ref and g.name in ('Condimenti a pagamento', 'Formaggio fuso')
           and not (o.name = any (v_cheese)) and o.available
           and not exists (select 1 from public.product_ingredients i
                            where i.product_id = p.id and v_recipe ? o.name and i.name ~* (v_recipe ->> o.name))
         order by o.name, o.id;
      get diagnostics v_n = row_count;
      if v_n = 0 then delete from public.option_groups where id = v_gid; else
        raise notice '[%] Condimenti a pagamento: creato con % opzioni', p.name, v_n;
      end if;
      for r in select distinct o.name, i.name as ingr
                 from public.options o join public.option_groups g on g.id = o.group_id
                 join public.product_ingredients i on i.product_id = p.id and v_recipe ? o.name and i.name ~* (v_recipe ->> o.name)
                where g.product_id = v_ref and g.name in ('Condimenti a pagamento', 'Formaggio fuso') and not (o.name = any (v_cheese)) loop
        raise notice '[%] Condimenti a pagamento: NON proposto «%» (già in ricetta: %)', p.name, r.name, r.ingr;
      end loop;
    end if;

    -- 5. Pane senza glutine, dal riferimento
    if not exists (select 1 from public.option_groups g where g.product_id = p.id and g.name = 'Pane') then
      insert into public.option_groups (product_id, name, min_select, max_select)
        select p.id, 'Pane', 0, coalesce(max(g.max_select), 1)
          from public.option_groups g where g.product_id = v_ref and g.name = 'Pane'
        returning id into v_gid;
      insert into public.options (group_id, name, extra_price, available)
        select v_gid, o.name, o.extra_price, true
          from public.options o join public.option_groups g on g.id = o.group_id
         where g.product_id = v_ref and g.name = 'Pane' and o.available;
      get diagnostics v_n = row_count;
      if v_n = 0 then delete from public.option_groups where id = v_gid; else
        raise notice '[%] Pane: creato con % opzioni', p.name, v_n;
      end if;
    end if;

    -- 6. Domande e ordine (solo dove ancora vuoti)
    update public.option_groups g
       set question = v_questions ->> g.name
     where g.product_id = p.id and g.question is null and v_questions ? g.name;
    update public.option_groups g
       set sort_order = (v_sort ->> g.name)::int
     where g.product_id = p.id and g.sort_order = 0 and v_sort ? g.name;
  end loop;
end
$sba$;

-- 7. Prezzo delle salse (decisione del titolare 2026-12-22): ogni salsa aggiunta costa 0,50 €
--    sugli Special Burgers, sugli Smashburger e su «Panini fai da te» (confermato dal titolare).
--    Idempotente: porta a 0,50 solo le salse ancora a 0,00.
update public.options o
   set extra_price = 0.50
  from public.option_groups g
  join public.products p on p.id = g.product_id
  join public.categories c on c.id = p.category_id
 where o.group_id = g.id
   and g.name = 'Salse'
   and c.name in ('Special Burgers', 'Smashburger', 'Panini fai da te')
   and o.extra_price = 0;
