begin;
create extension if not exists pgtap;
select plan(59);

-- Fixture (superutente)
insert into public.locations (id, name) values ('00000000-0000-0000-0000-0000000000a1', 'Lequile');
insert into public.categories (id, name) values ('00000000-0000-0000-0000-0000000000c1', 'Panini');
insert into public.products (id, category_id, name, base_price)
  values ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000c1', 'Classic', 7.50);
insert into public.location_products (location_id, product_id)
  values ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1');

-- (c) tabelle
select has_table('public', t, 'tabella ' || t) from unnest(array[
  'locations','categories','products','location_products','option_groups','options','product_ingredients']) t;

-- RLS abilitata su tutte
select is((select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relname in ('locations','categories','products','location_products','option_groups','options','product_ingredients')
    and c.relrowsecurity), 7::bigint, 'RLS abilitata sulle 7 tabelle');

-- default
select is((select orders_supported from public.locations where name = 'Lequile'), true, 'orders_supported di default true');
select is((select orders_enabled from public.locations where name = 'Lequile'), true, 'orders_enabled di default true');
select is((select min_lead_minutes from public.locations where name = 'Lequile'), 30, 'min_lead_minutes default 30');

-- (a) lettura pubblica
set local role anon;
select is((select count(*) from public.products), 1::bigint, 'anon legge products');
select is((select count(*) from public.location_products), 1::bigint, 'anon legge location_products');
select is((select count(*) from public.locations), 1::bigint, 'anon legge locations');
-- (b) scrittura negata
select throws_ok($$insert into public.products (category_id, name, base_price) values ('00000000-0000-0000-0000-0000000000c1', 'X', 1)$$,
  '42501', null, 'anon non inserisce in products');
reset role;

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-00000000cccc';
select is((select count(*) from public.products), 1::bigint, 'authenticated legge products');
select throws_ok($$insert into public.products (category_id, name, base_price) values ('00000000-0000-0000-0000-0000000000c1', 'X', 1)$$,
  '42501', null, 'customer non inserisce in products (policy)');
select throws_ok($$insert into public.categories (name) values ('X')$$, '42501', null, 'customer non inserisce in categories');
select throws_ok($$insert into public.locations (name) values ('X')$$, '42501', null, 'customer non inserisce in locations');
select lives_ok($$update public.categories set name = 'Hack' where id = '00000000-0000-0000-0000-0000000000c1'$$, 'update categories da customer non solleva errori (0 righe)');
select lives_ok($$delete from public.categories where id = '00000000-0000-0000-0000-0000000000c1'$$, 'delete categories da customer non solleva errori (0 righe)');
select lives_ok($$update public.products set base_price = 0 where id = '00000000-0000-0000-0000-0000000000b1'$$, 'update products da customer: 0 righe');
select lives_ok($$update public.locations set orders_enabled = false where id = '00000000-0000-0000-0000-0000000000a1'$$, 'update locations da customer: 0 righe');
select lives_ok($$delete from public.location_products$$, 'delete location_products da customer: 0 righe');
reset role;
select is((select name from public.categories where id = '00000000-0000-0000-0000-0000000000c1'), 'Panini', 'categoria invariata dopo update customer');
select is((select count(*) from public.categories), 1::bigint, 'categoria non cancellata dal customer');
select is((select base_price from public.products where id = '00000000-0000-0000-0000-0000000000b1'), 7.50::numeric, 'prezzo invariato dopo update customer');
select is((select orders_enabled from public.locations where id = '00000000-0000-0000-0000-0000000000a1'), true, 'sede invariata dopo update customer');
select is((select count(*) from public.location_products), 1::bigint, 'location_products non cancellato dal customer');

-- vincoli
select throws_ok($$insert into public.products (category_id, name, base_price) values ('00000000-0000-0000-0000-0000000000c1', 'Neg', -1)$$,
  '23514', null, 'base_price negativo rifiutato');
select throws_ok($$insert into public.option_groups (product_id, name, min_select, max_select) values ('00000000-0000-0000-0000-0000000000b1', 'G', 3, 2)$$,
  '23514', null, 'min_select > max_select rifiutato');
select throws_ok($$insert into public.option_groups (product_id, name, min_select, max_select) values ('00000000-0000-0000-0000-0000000000b1', 'G', -1, 2)$$,
  '23514', null, 'min_select negativo rifiutato');
insert into public.option_groups (id, product_id, name, min_select, max_select)
  values ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000b1', 'Extra', 0, 2);
select throws_ok($$insert into public.options (group_id, name, extra_price) values ('00000000-0000-0000-0000-0000000000d1', 'Neg', -1)$$,
  '23514', null, 'extra_price negativo rifiutato');
select throws_ok($$update public.location_products set price_override = -1$$, '23514', null, 'price_override negativo rifiutato');
select throws_ok($$update public.locations set delivery_fee = -1$$, '23514', null, 'delivery_fee negativo rifiutato');
select throws_ok($$update public.locations set min_lead_minutes = -1$$, '23514', null, 'min_lead_minutes negativo rifiutato');

-- FK
select throws_ok($$delete from public.categories where id = '00000000-0000-0000-0000-0000000000c1'$$,
  '23503', null, 'categoria con prodotti non cancellabile (restrict)');
insert into public.options (group_id, name) values ('00000000-0000-0000-0000-0000000000d1', 'Bacon');
insert into public.product_ingredients (product_id, name) values ('00000000-0000-0000-0000-0000000000b1', 'Cipolla');
delete from public.products where id = '00000000-0000-0000-0000-0000000000b1';
select is((select count(*) from public.option_groups) + (select count(*) from public.options)
  + (select count(*) from public.product_ingredients) + (select count(*) from public.location_products), 0::bigint,
  'cancellando il prodotto spariscono gruppi, opzioni, ingredienti e location_products (cascade)');

-- opening_hours_valid: validi
select ok(public.opening_hours_valid('{}'::jsonb), 'valido: {}');
select ok(public.opening_hours_valid('{"mon":[]}'::jsonb), 'valido: giorno vuoto');
select ok(public.opening_hours_valid('{"mon":[["12:00","15:00"],["19:00","23:30"]]}'::jsonb), 'valido: due fasce');
select ok(public.opening_hours_valid('{"sun":[["00:00","24:00"]]}'::jsonb), 'valido: fine 24:00');
-- non validi
select ok(not public.opening_hours_valid('[]'::jsonb), 'non valido: array al top');
select ok(not public.opening_hours_valid('"x"'::jsonb), 'non valido: stringa al top');
select ok(not public.opening_hours_valid('null'::jsonb), 'non valido: null json');
select ok(not public.opening_hours_valid('{"xyz":[]}'::jsonb), 'non valido: chiave sconosciuta');
select ok(not public.opening_hours_valid('{"mon":[["12.00","15:00"]]}'::jsonb), 'non valido: 12.00');
select ok(not public.opening_hours_valid('{"mon":[["25:00","26:00"]]}'::jsonb), 'non valido: ore oltre 24');
select ok(not public.opening_hours_valid('{"mon":[["12:00","12:00"]]}'::jsonb), 'non valido: orari uguali');
select ok(not public.opening_hours_valid('{"mon":[["15:00","12:00"]]}'::jsonb), 'non valido: inizio dopo fine');
select ok(not public.opening_hours_valid('{"mon":[["24:00","24:00"]]}'::jsonb), 'non valido: 24:00 come inizio');
select ok(not public.opening_hours_valid('{"mon":"12:00-15:00"}'::jsonb), 'non valido: giorno non array');
select ok(not public.opening_hours_valid('{"mon":[["12:00","13:00","14:00"]]}'::jsonb), 'non valido: fascia con 3 elementi');
select ok(not public.opening_hours_valid('{"mon":[["12:00"]]}'::jsonb), 'non valido: fascia con 1 elemento');
select ok(not public.opening_hours_valid('{"mon":[[12,15]]}'::jsonb), 'non valido: elementi non stringa');
select ok(not public.opening_hours_valid('{"mon":["12:00","15:00"]}'::jsonb), 'non valido: fascia non array');
select ok(not public.opening_hours_valid(null), 'non valido: NULL');
-- vincolo sulla colonna
select throws_ok($$update public.locations set opening_hours = '{"mon":[["15:00","12:00"]]}'$$, '23514', null, 'UPDATE con orari non validi respinto dal CHECK');
select throws_ok($$insert into public.locations (name, opening_hours) values ('Y', '[]')$$, '23514', null, 'INSERT con orari non validi respinto dal CHECK');

select * from finish();
rollback;
