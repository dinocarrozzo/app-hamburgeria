-- Seed iniziale (decisions.md §4). Eseguito da `supabase db reset` e da scripts/e2e-sql.sh.
-- Regole: NON tocca auth.users né profiles (gli utenti nascono da Supabase Auth); UUID fissi;
-- idempotente (on conflict do nothing: riapplicarlo non cambia nulla né dà errori).
-- In produzione NON usare `db reset`: eseguire questo file UNA volta dallo SQL editor (vedi README).
-- Prefissi UUID: 10 sedi, 20 categorie, 30 prodotti, 40 gruppi di opzioni, 50 opzioni,
-- 60 ingredienti, 70 regole fedeltà, 80 premi.

-- Sedi. Lecce non prende ancora ordini (orders_supported = false); Lequile sì.
-- Orari: chiavi mon..sun, fasce [inizio, fine) in ora di Roma; lunedì chiuso = [].
insert into public.locations (id, name, address, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes) values
  ('10000000-0000-4000-8000-000000000001', 'Lecce', 'Lecce (indirizzo da completare)',
   '{"mon":[],
     "tue":[["12:00","15:00"],["19:00","23:00"]],
     "wed":[["12:00","15:00"],["19:00","23:00"]],
     "thu":[["12:00","15:00"],["19:00","23:00"]],
     "fri":[["12:00","15:00"],["19:00","24:00"]],
     "sat":[["12:00","15:00"],["19:00","24:00"]],
     "sun":[["19:00","23:00"]]}'::jsonb,
   false, false, 0.00, 30),
  ('10000000-0000-4000-8000-000000000002', 'Lequile', 'Lequile (indirizzo da completare)',
   '{"mon":[],
     "tue":[["12:00","15:00"],["19:00","23:30"]],
     "wed":[["12:00","15:00"],["19:00","23:30"]],
     "thu":[["12:00","15:00"],["19:00","23:30"]],
     "fri":[["12:00","15:00"],["19:00","23:30"]],
     "sat":[["12:00","15:00"],["19:00","23:30"]],
     "sun":[["12:00","15:00"],["19:00","23:30"]]}'::jsonb,
   true, true, 2.00, 30)
on conflict do nothing;

insert into public.categories (id, name, sort_order) values
  ('20000000-0000-4000-8000-000000000001', 'Panini', 1),
  ('20000000-0000-4000-8000-000000000002', 'Contorni', 2),
  ('20000000-0000-4000-8000-000000000003', 'Bevande', 3)
on conflict do nothing;

insert into public.products (id, category_id, name, description, base_price, available) values
  ('30000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'Classic Burger',
   'Hamburger di manzo, insalata, cipolla e salsa BBQ', 8.00, true),
  ('30000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001', 'Chicken Burger',
   'Pollo croccante, insalata, cipolla e salsa BBQ', 8.50, true),
  ('30000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000002', 'Patatine fritte',
   'Porzione di patatine fritte', 3.00, true),
  ('30000000-0000-4000-8000-000000000004', '20000000-0000-4000-8000-000000000003', 'Coca-Cola 33cl',
   'Lattina da 33 cl', 2.50, true)
on conflict do nothing;

-- Tutti i prodotti in entrambe le sedi, al prezzo base (nessun override).
insert into public.location_products (location_id, product_id, price_override, available)
select l.id, p.id, null, true
  from (values ('10000000-0000-4000-8000-000000000001'::uuid), ('10000000-0000-4000-8000-000000000002'::uuid)) as l(id)
  cross join (values ('30000000-0000-4000-8000-000000000001'::uuid), ('30000000-0000-4000-8000-000000000002'::uuid),
                     ('30000000-0000-4000-8000-000000000003'::uuid), ('30000000-0000-4000-8000-000000000004'::uuid)) as p(id)
on conflict do nothing;

-- Gruppo "Extra" (0..3 scelte) sui due panini.
insert into public.option_groups (id, product_id, name, min_select, max_select) values
  ('40000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001', 'Extra', 0, 3),
  ('40000000-0000-4000-8000-000000000002', '30000000-0000-4000-8000-000000000002', 'Extra', 0, 3)
on conflict do nothing;

insert into public.options (id, group_id, name, extra_price, available) values
  ('50000000-0000-4000-8000-000000000001', '40000000-0000-4000-8000-000000000001', 'bacon', 1.50, true),
  ('50000000-0000-4000-8000-000000000002', '40000000-0000-4000-8000-000000000001', 'uovo', 1.00, true),
  ('50000000-0000-4000-8000-000000000003', '40000000-0000-4000-8000-000000000001', 'doppio hamburger', 3.00, true),
  ('50000000-0000-4000-8000-000000000004', '40000000-0000-4000-8000-000000000002', 'bacon', 1.50, true),
  ('50000000-0000-4000-8000-000000000005', '40000000-0000-4000-8000-000000000002', 'uovo', 1.00, true),
  ('50000000-0000-4000-8000-000000000006', '40000000-0000-4000-8000-000000000002', 'doppio hamburger', 3.00, true)
on conflict do nothing;

-- Ingredienti: pane e carne/pollo non si tolgono; insalata, cipolla e salsa BBQ sì.
insert into public.product_ingredients (id, product_id, name, removable) values
  ('60000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001', 'pane', false),
  ('60000000-0000-4000-8000-000000000002', '30000000-0000-4000-8000-000000000001', 'carne', false),
  ('60000000-0000-4000-8000-000000000003', '30000000-0000-4000-8000-000000000001', 'insalata', true),
  ('60000000-0000-4000-8000-000000000004', '30000000-0000-4000-8000-000000000001', 'cipolla', true),
  ('60000000-0000-4000-8000-000000000005', '30000000-0000-4000-8000-000000000001', 'salsa BBQ', true),
  ('60000000-0000-4000-8000-000000000006', '30000000-0000-4000-8000-000000000002', 'pane', false),
  ('60000000-0000-4000-8000-000000000007', '30000000-0000-4000-8000-000000000002', 'pollo', false),
  ('60000000-0000-4000-8000-000000000008', '30000000-0000-4000-8000-000000000002', 'insalata', true),
  ('60000000-0000-4000-8000-000000000009', '30000000-0000-4000-8000-000000000002', 'cipolla', true),
  ('60000000-0000-4000-8000-00000000000a', '30000000-0000-4000-8000-000000000002', 'salsa BBQ', true)
on conflict do nothing;

-- Fedeltà: 1 punto per euro speso (tutte le categorie), un premio da 100 punti.
-- L'indice univoco parziale (una sola regola attiva) rende il secondo inserimento un no-op.
insert into public.loyalty_rules (id, mode, points_per_unit, category_ids, active) values
  ('70000000-0000-4000-8000-000000000001', 'per_euro', 1, null, true)
on conflict do nothing;

insert into public.rewards (id, name, points_cost, active) values
  ('80000000-0000-4000-8000-000000000001', 'Bibita in omaggio', 100, true)
on conflict do nothing;
