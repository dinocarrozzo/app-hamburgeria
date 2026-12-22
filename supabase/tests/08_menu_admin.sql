begin;
create extension if not exists pgtap;
select plan(178);

-- ===========================================================================
-- Fixture (superutente), indipendenti dal seed. Prefisso UUID 0008:
--   a* sedi, c* categorie, b* prodotti, f* gruppi, e* opzioni, d* ingredienti,
--   1* utenti, 9* chiavi di idempotenza.
-- ===========================================================================
insert into public.locations (id, name, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes) values
  ('00000000-0000-0000-0008-0000000000a1', 'Sede Uno', '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true, true, 0, 30),
  ('00000000-0000-0000-0008-0000000000a2', 'Sede Due', '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true, true, 0, 30);
insert into public.categories (id, name) values
  ('00000000-0000-0000-0008-0000000000c1', 'Panini'),
  ('00000000-0000-0000-0008-0000000000c2', 'Speciali');
-- b1: in entrambe le sedi; b2: solo in Sede Due; b3: prodotto "altrui" con gruppo/opzione/ingrediente
insert into public.products (id, category_id, name, base_price) values
  ('00000000-0000-0000-0008-0000000000b1', '00000000-0000-0000-0008-0000000000c1', 'Patatine', 3.00),
  ('00000000-0000-0000-0008-0000000000b2', '00000000-0000-0000-0008-0000000000c1', 'Solo Due', 4.00),
  ('00000000-0000-0000-0008-0000000000b3', '00000000-0000-0000-0008-0000000000c1', 'Altro', 5.00);
insert into public.location_products (location_id, product_id) values
  ('00000000-0000-0000-0008-0000000000a1', '00000000-0000-0000-0008-0000000000b1'),
  ('00000000-0000-0000-0008-0000000000a2', '00000000-0000-0000-0008-0000000000b1'),
  ('00000000-0000-0000-0008-0000000000a2', '00000000-0000-0000-0008-0000000000b2');
insert into public.option_groups (id, product_id, name, min_select, max_select) values
  ('00000000-0000-0000-0008-0000000000f1', '00000000-0000-0000-0008-0000000000b3', 'Altrui', 0, 1);
insert into public.options (id, group_id, name, extra_price) values
  ('00000000-0000-0000-0008-0000000000e1', '00000000-0000-0000-0008-0000000000f1', 'altrui', 1.00);
insert into public.product_ingredients (id, product_id, name) values
  ('00000000-0000-0000-0008-0000000000d1', '00000000-0000-0000-0008-0000000000b3', 'altrui');

-- c1, c2 clienti; s1 staff Sede Uno; s2 staff Sede Due; ad admin; a2 admin con una sede
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0008-0000000001c1', 'c1@x.it', '{}'),
  ('00000000-0000-0000-0008-0000000001c2', 'c2@x.it', '{}'),
  ('00000000-0000-0000-0008-0000000001e1', 's1@x.it', '{}'),
  ('00000000-0000-0000-0008-0000000001e2', 's2@x.it', '{}'),
  ('00000000-0000-0000-0008-0000000001ad', 'ad@x.it', '{}'),
  ('00000000-0000-0000-0008-0000000001a2', 'a2@x.it', '{}');
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0008-0000000000a1' where id = '00000000-0000-0000-0008-0000000001e1';
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0008-0000000000a2' where id = '00000000-0000-0000-0008-0000000001e2';
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0008-0000000001ad';
update public.profiles set role = 'admin', location_id = '00000000-0000-0000-0008-0000000000a1' where id = '00000000-0000-0000-0008-0000000001a2';

-- ---------------------------------------------------------------------------
-- Helper di test (schema della transazione, annullato col rollback)
-- ---------------------------------------------------------------------------
create schema test_h;
grant usage on schema test_h to authenticated, anon;
create table test_h.ids (k text primary key, v uuid not null);
grant all on test_h.ids to authenticated;

create function test_h.id(p_k text) returns uuid language sql stable as
$$ select v from test_h.ids where k = p_k $$;

-- payload valido minimo (categoria c1), con sovrascritture
create function test_h.base(p_over jsonb default '{}') returns jsonb language sql immutable as $$
  select '{"category_id":"00000000-0000-0000-0008-0000000000c1","name":"Prova","base_price":5,"available":true,"groups":[],"ingredients":[]}'::jsonb || p_over
$$;
create function test_h.g(p_id uuid, p_name text, p_opts jsonb default '[]', p_min jsonb default '0', p_max jsonb default '2') returns jsonb
language sql immutable as $$
  select jsonb_build_object('name', p_name, 'min_select', p_min, 'max_select', p_max, 'options', p_opts)
         || case when p_id is null then '{}'::jsonb else jsonb_build_object('id', p_id) end
$$;
create function test_h.o(p_id uuid, p_name text, p_price jsonb default '1') returns jsonb language sql immutable as $$
  select jsonb_build_object('name', p_name, 'extra_price', p_price, 'available', true)
         || case when p_id is null then '{}'::jsonb else jsonb_build_object('id', p_id) end
$$;
create function test_h.i(p_id uuid, p_name text, p_removable boolean default true) returns jsonb language sql immutable as $$
  select jsonb_build_object('name', p_name, 'removable', p_removable)
         || case when p_id is null then '{}'::jsonb else jsonb_build_object('id', p_id) end
$$;
-- payload di aggiornamento del prodotto p1
create function test_h.p1(p_groups jsonb, p_ings jsonb default '[]', p_name text default 'Bacon Burger') returns jsonb
language sql stable as $$
  select test_h.base(jsonb_build_object('id', test_h.id('p1'), 'name', p_name, 'base_price', 8.5, 'groups', p_groups, 'ingredients', p_ings))
$$;
-- fotografia completa (da superutente) di un prodotto con gruppi, opzioni e ingredienti
create function test_h.snap(p uuid) returns text language sql stable security definer as $$
  select concat_ws(' | ',
    (select row(pr.*)::text from public.products pr where pr.id = p),
    (select string_agg(row(g.*)::text, ';' order by g.id) from public.option_groups g where g.product_id = p),
    (select string_agg(row(o.*)::text, ';' order by o.id) from public.options o join public.option_groups g on g.id = o.group_id where g.product_id = p),
    (select string_agg(row(i.*)::text, ';' order by i.id) from public.product_ingredients i where i.product_id = p))
$$;
create function test_h.lp_available(p_loc uuid, p_prod uuid) returns boolean language sql stable security definer as
$$ select available from public.location_products where location_id = p_loc and product_id = p_prod $$;
create function test_h.k(n int) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0008-9' || lpad(n::text, 11, '0'))::uuid $$;
create function test_h.order_b1(n int) returns uuid language sql as $$
  select public.place_order(test_h.k(n), '00000000-0000-0000-0008-0000000000a1', 'pickup', 'asap', null, '333 1234567', null, null, null,
    jsonb_build_array(jsonb_build_object('product_id', '00000000-0000-0000-0008-0000000000b1', 'quantity', 1)))
$$;
grant execute on all functions in schema test_h to authenticated, anon;

-- ===========================================================================
-- Catalogo: definer, search_path, ACL (anche degli helper interni), nessun FK dallo storico
-- ===========================================================================
select t from unnest(array['public.save_product(jsonb)', 'public.set_product_availability(uuid,uuid,boolean)']) f
  cross join lateral (values
    (is((select prosecdef from pg_proc where oid = f::regprocedure), true, f || ': security definer')),
    (ok((select 'search_path=""' = any(proconfig) from pg_proc where oid = f::regprocedure), f || ': search_path vuoto')),
    (ok((select proacl is not null from pg_proc where oid = f::regprocedure)
        and not exists (select 1 from pg_proc, aclexplode(proacl) a where pg_proc.oid = f::regprocedure and a.grantee = 0),
        f || ': nessun EXECUTE a PUBLIC')),
    (ok(not has_function_privilege('anon', f, 'execute'), f || ': anon senza EXECUTE')),
    (ok(not has_function_privilege('service_role', f, 'execute'), f || ': service_role senza EXECUTE')),
    (ok(has_function_privilege('authenticated', f, 'execute'), f || ': authenticated con EXECUTE'))
  ) v(t);

select ok((select proacl is not null from pg_proc where oid = f::regprocedure)
          and not exists (select 1 from pg_proc, aclexplode(proacl) a where pg_proc.oid = f::regprocedure and a.grantee = 0)
          and not has_function_privilege('anon', f, 'execute')
          and not has_function_privilege('authenticated', f, 'execute')
          and not has_function_privilege('service_role', f, 'execute')
          and (select 'search_path=""' = any(proconfig) from pg_proc where oid = f::regprocedure),
          f || ': helper interno, nessun client lo esegue, search_path vuoto')
  from unnest(array['public.menu_uuid(jsonb,text)', 'public.menu_name(jsonb,integer,text)', 'public.menu_text(jsonb,integer,text)',
                    'public.menu_price(jsonb,text)', 'public.menu_int(jsonb,text)', 'public.menu_bool(jsonb,text)',
                    'public.menu_array(jsonb,integer,text)']) f;

select is((select count(*) from pg_constraint where conrelid = 'public.order_items'::regclass and contype = 'f'
            and confrelid in ('public.option_groups'::regclass, 'public.options'::regclass, 'public.product_ingredients'::regclass)),
  0::bigint, 'order_items non ha FK verso gruppi, opzioni, ingredienti (lo storico usa i nomi)');
select is((select confdeltype from pg_constraint where conrelid = 'public.order_items'::regclass and contype = 'f'
            and confrelid = 'public.products'::regclass), 'n'::"char", 'order_items.product_id: on delete set null');

-- ===========================================================================
-- save_product: autorizzazione (prima di ogni controllo del payload)
-- ===========================================================================
set local role anon;
select throws_ok($$select public.save_product(test_h.base())$$, '42501', null, 'anon: save_product 42501');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok($$select public.save_product(test_h.base())$$, 'P0001', 'not_authenticated', 'senza sub: not_authenticated');
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001c1';
select throws_ok($$select public.save_product(test_h.base())$$, 'P0001', 'forbidden', 'cliente: forbidden');
select throws_ok($$select public.save_product('[]')$$, 'P0001', 'forbidden', 'cliente con payload non valido: forbidden (autorizzazione prima)');
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001e1';
select throws_ok($$select public.save_product(test_h.base())$$, 'P0001', 'forbidden', 'staff: forbidden');
reset role;
select is((select count(*) from public.products where name = 'Prova'), 0::bigint, 'nessun prodotto creato da anon/cliente/staff');

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001a2';
select lives_ok($$insert into test_h.ids select 'pa2', public.save_product(test_h.base('{"name":"Di admin con sede"}'))$$,
  'admin con una sede assegnata: save_product ok');
reset role;
select is((select name from public.products where id = test_h.id('pa2')), 'Di admin con sede', 'prodotto dell''admin con sede salvato');

-- ===========================================================================
-- save_product: creazione con 2 gruppi, 3 opzioni, 2 ingredienti
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001ad';
select lives_ok($$insert into test_h.ids select 'p1', public.save_product('{
  "category_id":"00000000-0000-0000-0008-0000000000c1","name":"  Bacon Burger  ","description":" Doppio ",
  "image_url":" https://example.com/b.png ","base_price":8.5,"available":true,
  "groups":[
    {"name":" Extra ","min_select":0,"max_select":2,"options":[
      {"name":"bacon","extra_price":1.5,"available":true},
      {"name":" uovo ","extra_price":1,"available":false}]},
    {"name":"Salsa","min_select":1,"max_select":1,"options":[{"name":"bbq","extra_price":0,"available":true}]}],
  "ingredients":[{"name":"cipolla","removable":true},{"name":"pane","removable":false}]}')$$, 'admin: crea prodotto completo');
reset role;
select is((select row(category_id, name, description, image_url, base_price, available)::text from public.products where id = test_h.id('p1')),
  '(00000000-0000-0000-0008-0000000000c1,"Bacon Burger",Doppio,https://example.com/b.png,8.50,t)', 'prodotto: campi salvati e nomi ripuliti');
select results_eq(format('select name, min_select, max_select from public.option_groups where product_id = %L order by name', test_h.id('p1')),
  $$values ('Extra'::text, 0, 2), ('Salsa'::text, 1, 1)$$, 'due gruppi esatti');
select results_eq(format('select g.name, o.name, o.extra_price, o.available from public.options o join public.option_groups g on g.id = o.group_id where g.product_id = %L order by 1, 2', test_h.id('p1')),
  $$values ('Extra'::text, 'bacon'::text, 1.50::numeric(8,2), true), ('Extra', 'uovo', 1.00, false), ('Salsa', 'bbq', 0.00, true)$$, 'tre opzioni esatte');
select results_eq(format('select name, removable from public.product_ingredients where product_id = %L order by name', test_h.id('p1')),
  $$values ('cipolla'::text, true), ('pane'::text, false)$$, 'due ingredienti esatti');

insert into test_h.ids
  select 'g_extra', id from public.option_groups where product_id = test_h.id('p1') and name = 'Extra' union all
  select 'g_salsa', id from public.option_groups where product_id = test_h.id('p1') and name = 'Salsa' union all
  select 'o_bacon', o.id from public.options o join public.option_groups g on g.id = o.group_id where g.product_id = test_h.id('p1') and o.name = 'bacon' union all
  select 'o_uovo', o.id from public.options o join public.option_groups g on g.id = o.group_id where g.product_id = test_h.id('p1') and o.name = 'uovo' union all
  select 'o_bbq', o.id from public.options o join public.option_groups g on g.id = o.group_id where g.product_id = test_h.id('p1') and o.name = 'bbq' union all
  select 'i_cipolla', id from public.product_ingredients where product_id = test_h.id('p1') and name = 'cipolla' union all
  select 'i_pane', id from public.product_ingredients where product_id = test_h.id('p1') and name = 'pane';
create table test_h.snaps (k text primary key, v text);
insert into test_h.snaps values ('p1', test_h.snap(test_h.id('p1')));

-- ===========================================================================
-- save_product: atomicità (un secondo gruppo non valido non cambia nulla)
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001ad';
select throws_ok(format('select public.save_product(%L)', test_h.p1(jsonb_build_array(
    test_h.g(test_h.id('g_extra'), 'Extra cambiato', jsonb_build_array(test_h.o(test_h.id('o_bacon'), 'bacon cambiato'), test_h.o(null, 'nuova'))),
    test_h.g(null, 'Rotto', '[]', '2', '1')), '[]', 'Nome cambiato')),
  'P0001', 'invalid_group', 'secondo gruppo non valido -> invalid_group');
reset role;
select is(test_h.snap(test_h.id('p1')), (select v from test_h.snaps where k = 'p1'), 'atomicità: prodotto, primo gruppo, opzioni e ingredienti invariati');

-- ===========================================================================
-- save_product: id duplicati, id altrui, id inesistenti -> invalid_payload (nulla cambia)
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001ad';
select throws_ok(format('select public.save_product(%L)', test_h.p1(jsonb_build_array(
    test_h.g(test_h.id('g_extra'), 'A'), test_h.g(test_h.id('g_extra'), 'B')))),
  'P0001', 'invalid_payload', 'id gruppo duplicato -> invalid_payload');
select throws_ok(format('select public.save_product(%L)', test_h.p1(jsonb_build_array(
    test_h.g(test_h.id('g_extra'), 'A', jsonb_build_array(test_h.o(test_h.id('o_bacon'), 'x'), test_h.o(test_h.id('o_bacon'), 'y')))))),
  'P0001', 'invalid_payload', 'id opzione duplicato -> invalid_payload');
select throws_ok(format('select public.save_product(%L)', test_h.p1('[]', jsonb_build_array(
    test_h.i(test_h.id('i_cipolla'), 'x'), test_h.i(test_h.id('i_cipolla'), 'y')))),
  'P0001', 'invalid_payload', 'id ingrediente duplicato -> invalid_payload');
select throws_ok(format('select public.save_product(%L)', test_h.p1(jsonb_build_array(
    test_h.g('00000000-0000-0000-0008-0000000000f1', 'Rubato')))),
  'P0001', 'invalid_payload', 'id gruppo di un altro prodotto -> invalid_payload');
select throws_ok(format('select public.save_product(%L)', test_h.p1(jsonb_build_array(
    test_h.g(test_h.id('g_extra'), 'Extra', jsonb_build_array(test_h.o('00000000-0000-0000-0008-0000000000e1', 'rubata')))))),
  'P0001', 'invalid_payload', 'id opzione di un altro prodotto -> invalid_payload');
select throws_ok(format('select public.save_product(%L)', test_h.p1(jsonb_build_array(
    test_h.g(test_h.id('g_extra'), 'Extra', jsonb_build_array(test_h.o(test_h.id('o_bbq'), 'spostata')))))),
  'P0001', 'invalid_payload', 'id opzione di un altro gruppo dello stesso prodotto -> invalid_payload');
select throws_ok(format('select public.save_product(%L)', test_h.p1(jsonb_build_array(
    test_h.g(null, 'Nuovo', jsonb_build_array(test_h.o(test_h.id('o_bacon'), 'spostata')))))),
  'P0001', 'invalid_payload', 'id opzione dentro un gruppo nuovo -> invalid_payload');
select throws_ok(format('select public.save_product(%L)', test_h.p1('[]', jsonb_build_array(test_h.i('00000000-0000-0000-0008-0000000000d1', 'rubato')))),
  'P0001', 'invalid_payload', 'id ingrediente di un altro prodotto -> invalid_payload');
select throws_ok(format('select public.save_product(%L)', test_h.p1(jsonb_build_array(test_h.g(gen_random_uuid(), 'Fantasma')))),
  'P0001', 'invalid_payload', 'id gruppo inesistente -> invalid_payload');
select throws_ok(format('select public.save_product(%L)', test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(test_h.id('g_extra'), 'X'))))),
  'P0001', 'invalid_payload', 'id gruppo esistente in un prodotto nuovo -> invalid_payload');
select throws_ok(format('select public.save_product(%L)', test_h.base(jsonb_build_object('id', gen_random_uuid()))),
  'P0001', 'invalid_payload', 'id prodotto inesistente -> invalid_payload');
reset role;
select is(test_h.snap(test_h.id('p1')), (select v from test_h.snaps where k = 'p1'), 'id rifiutati: p1 invariato');
select is(test_h.snap('00000000-0000-0000-0008-0000000000b3'),
  '(00000000-0000-0000-0008-0000000000b3,00000000-0000-0000-0008-0000000000c1,Altro,,,5.00,t) | (00000000-0000-0000-0008-0000000000f1,00000000-0000-0000-0008-0000000000b3,Altrui,0,1,,0) | (00000000-0000-0000-0008-0000000000e1,00000000-0000-0000-0008-0000000000f1,altrui,1.00,t) | (00000000-0000-0000-0008-0000000000d1,00000000-0000-0000-0008-0000000000b3,altrui,t)',
  'id rifiutati: il prodotto altrui è invariato');

-- ===========================================================================
-- save_product: aggiornamento sul posto (gli id restano) e sostituzione per payload
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001ad';
select is(public.save_product(jsonb_build_object(
    'id', test_h.id('p1'), 'category_id', '00000000-0000-0000-0008-0000000000c2', 'name', 'Bacon Burger XL',
    'description', null, 'image_url', '', 'base_price', 9, 'available', false,
    'groups', jsonb_build_array(test_h.g(test_h.id('g_extra'), 'Aggiunte', jsonb_build_array(
        test_h.o(test_h.id('o_bacon'), 'bacon croccante', '2'), test_h.o(null, 'cheddar', '0.5')), '0', '3')),
    'ingredients', jsonb_build_array(test_h.i(test_h.id('i_cipolla'), 'cipolla rossa', false), test_h.i(null, 'pomodoro')))),
  test_h.id('p1'), 'aggiornamento: restituisce lo stesso id');
reset role;
select is((select row(category_id, name, description, image_url, base_price, available)::text from public.products where id = test_h.id('p1')),
  '(00000000-0000-0000-0008-0000000000c2,"Bacon Burger XL",,,9.00,f)', 'aggiornamento: campi del prodotto (descrizione e immagine vuote -> null)');
select is((select count(*) from public.products where name like 'Bacon Burger%'), 1::bigint, 'aggiornamento: nessun prodotto duplicato');
select results_eq(format('select id, name, min_select, max_select from public.option_groups where product_id = %L', test_h.id('p1')),
  format('values (%L::uuid, %L::text, 0, 3)', test_h.id('g_extra'), 'Aggiunte'), 'gruppo Extra aggiornato sul posto (stesso id), Salsa eliminato');
select ok(not exists (select 1 from public.options where id in (test_h.id('o_bbq'), test_h.id('o_uovo'))),
  'opzioni assenti dal payload eliminate (uovo, e bbq col suo gruppo)');
select results_eq(format('select name, extra_price, available, id = %L from public.options where group_id = %L order by name', test_h.id('o_bacon'), test_h.id('g_extra')),
  $$values ('bacon croccante'::text, 2.00::numeric(8,2), true, true), ('cheddar', 0.50, true, false)$$,
  'opzioni: bacon aggiornata sul posto, cheddar inserita con un id nuovo');
select results_eq(format('select name, removable, id = %L from public.product_ingredients where product_id = %L order by name', test_h.id('i_cipolla'), test_h.id('p1')),
  $$values ('cipolla rossa'::text, false, true), ('pomodoro'::text, true, false)$$,
  'ingredienti: cipolla aggiornata sul posto, pane eliminato, pomodoro inserito');

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001ad';
select lives_ok(format('select public.save_product(%L)', test_h.p1('[]', '[]')), 'sostituzione con liste vuote');
reset role;
select is((select count(*) from public.option_groups where product_id = test_h.id('p1'))
        + (select count(*) from public.product_ingredients where product_id = test_h.id('p1')), 0::bigint,
  'liste vuote: nessun gruppo, nessun ingrediente');

-- ===========================================================================
-- save_product: payload malformati -> invalid_payload (mai errori di cast grezzi)
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001ad';
select throws_ok(format('select public.save_product(%L::jsonb)', v), 'P0001', 'invalid_payload', 'invalid_payload: ' || d)
  from (values
    ('[]', 'array invece di oggetto'),
    ('null', 'null json'),
    ('"x"', 'stringa'),
    (test_h.base('{"groups":{}}')::text, 'groups oggetto'),
    (test_h.base('{"groups":null}')::text, 'groups null'),
    ((test_h.base() - 'groups')::text, 'groups assente'),
    (test_h.base('{"ingredients":"x"}')::text, 'ingredients stringa'),
    (test_h.base('{"groups":[null]}')::text, 'gruppo null'),
    (test_h.base('{"ingredients":[null]}')::text, 'ingrediente null'),
    (test_h.base('{"ingredients":["cipolla"]}')::text, 'ingrediente stringa'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G', '[null]'))))::text, 'opzione null'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G') - 'options')))::text, 'options assente'),
    (test_h.base('{"base_price":"8.50"}')::text, 'prezzo come stringa'),
    (test_h.base('{"base_price":null}')::text, 'prezzo null'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G', '[]', '"1"'))))::text, 'min_select come stringa'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G') - 'max_select')))::text, 'max_select assente'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G', jsonb_build_array(test_h.o(null, 'o', '"1"'))))))::text, 'extra_price come stringa'),
    (test_h.base('{"available":"true"}')::text, 'available come stringa'),
    ((test_h.base() - 'available')::text, 'available assente'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G', jsonb_build_array(test_h.o(null, 'o') - 'available')))))::text, 'available dell''opzione assente'),
    (test_h.base('{"ingredients":[{"name":"x","removable":1}]}')::text, 'removable numerico'),
    (test_h.base('{"category_id":"abc"}')::text, 'category_id non uuid'),
    ((test_h.base() - 'category_id')::text, 'category_id assente'),
    (test_h.base('{"category_id":5}')::text, 'category_id numerico'),
    (test_h.base('{"id":"not-a-uuid"}')::text, 'id prodotto non uuid'),
    (test_h.base('{"groups":[{"id":"zz","name":"G","min_select":0,"max_select":1,"options":[]}]}')::text, 'id gruppo non uuid'),
    (test_h.base('{"ingredients":[{"id":12,"name":"x","removable":true}]}')::text, 'id ingrediente numerico'),
    (test_h.base('{"name":""}')::text, 'nome vuoto'),
    (test_h.base('{"name":"   "}')::text, 'nome di soli spazi'),
    (test_h.base('{"name":"\u00a0\u00a0"}')::text, 'nome di soli NBSP'),
    (test_h.base('{"name":"\t"}')::text, 'nome di soli tab'),
    (test_h.base('{"name":"\n \r\n"}')::text, 'nome di soli a capo'),
    (test_h.base('{"name":"\u2003\u3000"}')::text, 'nome di soli spazi Unicode larghi'),
    (test_h.base('{"groups":[{"name":"\u00a0","min_select":0,"max_select":1,"options":[]}]}')::text, 'nome gruppo di soli NBSP'),
    (test_h.base('{"ingredients":[{"name":"\t","removable":true}]}')::text, 'nome ingrediente di soli tab'),
    ((test_h.base() - 'name')::text, 'nome assente'),
    (test_h.base('{"name":5}')::text, 'nome numerico'),
    (test_h.base(jsonb_build_object('name', repeat('n', 201)))::text, 'nome di 201 caratteri'),
    (test_h.base(jsonb_build_object('description', repeat('d', 2001)))::text, 'descrizione di 2001 caratteri'),
    (test_h.base('{"description":5}')::text, 'descrizione numerica'),
    (test_h.base('{"image_url":"ftp://example.com/a.png"}')::text, 'immagine non http(s)'),
    (test_h.base('{"image_url":"javascript:alert(1)"}')::text, 'immagine javascript:'),
    (test_h.base('{"image_url":"https://exa mple.com"}')::text, 'immagine con spazi'),
    (test_h.base(jsonb_build_object('image_url', 'https://example.com/' || repeat('a', 1981)))::text, 'immagine di 2001 caratteri'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, ''))))::text, 'nome gruppo vuoto'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G', jsonb_build_array(test_h.o(null, ' '))))))::text, 'nome opzione vuoto'),
    (test_h.base('{"ingredients":[{"name":"","removable":true}]}')::text, 'nome ingrediente vuoto'),
    (test_h.base(jsonb_build_object('groups', (select jsonb_agg(test_h.g(null, 'G' || n)) from generate_series(1, 21) n)))::text, '21 gruppi (massimo 20)'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G', (select jsonb_agg(test_h.o(null, 'o' || n)) from generate_series(1, 51) n)))))::text, '51 opzioni in un gruppo (massimo 50)'),
    (test_h.base(jsonb_build_object('ingredients', (select jsonb_agg(test_h.i(null, 'i' || n)) from generate_series(1, 101) n)))::text, '101 ingredienti (massimo 100)')
  ) t(v, d);
select throws_ok($$select public.save_product(null)$$, 'P0001', 'invalid_payload', 'invalid_payload: payload SQL null');

-- limiti esatti ammessi
select lives_ok(format('select public.save_product(%L)', test_h.base(jsonb_build_object('name', repeat('n', 200), 'description', repeat('d', 2000),
    'image_url', 'HTTPS://example.com/' || repeat('a', 1980)))), 'nome 200, descrizione 2000, immagine 2000 caratteri: ok');
select lives_ok(format('select public.save_product(%L)', test_h.base(jsonb_build_object(
    'groups', (select jsonb_agg(test_h.g(null, 'G' || n, case when n = 1 then (select jsonb_agg(test_h.o(null, 'o' || m)) from generate_series(1, 50) m) else '[]' end))
               from generate_series(1, 20) n),
    'ingredients', (select jsonb_agg(test_h.i(null, 'i' || n)) from generate_series(1, 100) n)))),
  '20 gruppi, 50 opzioni, 100 ingredienti: ok');

-- ===========================================================================
-- save_product: prezzi, gruppi, categoria
-- ===========================================================================
select throws_ok(format('select public.save_product(%L::jsonb)', v), 'P0001', 'invalid_price', 'invalid_price: ' || d)
  from (values
    (test_h.base('{"base_price":-1}')::text, 'prezzo base negativo'),
    (test_h.base('{"base_price":-0.01}')::text, 'prezzo base -0,01'),
    (test_h.base('{"base_price":8.555}')::text, 'prezzo base con 3 decimali'),
    (test_h.base('{"base_price":0.001}')::text, 'prezzo base 0,001'),
    (test_h.base('{"base_price":1000000}')::text, 'prezzo base 1000000 (oltre numeric(8,2))'),
    (test_h.base('{"base_price":1e12}')::text, 'prezzo base 1e12'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G', jsonb_build_array(test_h.o(null, 'o', '-1'))))))::text, 'sovrapprezzo negativo'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G', jsonb_build_array(test_h.o(null, 'o', '1.005'))))))::text, 'sovrapprezzo con 3 decimali'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G', jsonb_build_array(test_h.o(null, 'o', '1000000'))))))::text, 'sovrapprezzo 1000000')
  ) t(v, d);
select lives_ok(format('select public.save_product(%L)', test_h.base(jsonb_build_object('name', 'Caro', 'base_price', 999999.99,
    'groups', jsonb_build_array(test_h.g(null, 'G', jsonb_build_array(test_h.o(null, 'o', '999999.99')))))))
  , 'prezzi 999999,99: ok (limite)');
select lives_ok(format('select public.save_product(%L)', test_h.base('{"name":"Gratis","base_price":0}')), 'prezzo 0: ok');
select lives_ok(format('select public.save_product(%L)', test_h.base('{"name":"Scala","base_price":8.500}')), 'prezzo 8.500 (zeri finali): ok, nessun arrotondamento');
reset role;
select is((select base_price from public.products where name = 'Caro'), 999999.99::numeric, 'prezzo limite salvato esatto');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001ad';

select throws_ok(format('select public.save_product(%L::jsonb)', v), 'P0001', 'invalid_group', 'invalid_group: ' || d)
  from (values
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G', '[]', '2', '1'))))::text, 'min > max'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G', '[]', '-1', '1'))))::text, 'min negativo'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G', '[]', '-2', '-1'))))::text, 'min e max negativi'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G', '[]', '0.5', '1'))))::text, 'min non intero'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G', '[]', '0', '1.5'))))::text, 'max non intero'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G', '[]', '0', '3000000000'))))::text, 'max oltre int'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G', jsonb_build_array(test_h.o(null, 'a')), '2', '3'))))::text, 'min 2 con 1 sola opzione'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G', '[]', '1', '1'))))::text, 'min 1 senza opzioni'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'G', jsonb_build_array(test_h.o(null, 'a'), test_h.o(null, 'b')), '3', '3'))))::text, 'min 3 con 2 opzioni'),
    (test_h.base(jsonb_build_object('groups', jsonb_build_array(test_h.g(null, 'Ok', jsonb_build_array(test_h.o(null, 'a')), '1', '1'), test_h.g(null, 'Ko', '[]', '1', '1'))))::text, 'secondo gruppo con min 1 senza opzioni')
  ) t(v, d);
select lives_ok(format('select public.save_product(%L)', test_h.base(jsonb_build_object('name', 'MinMax', 'groups', jsonb_build_array(test_h.g(null, 'G', jsonb_build_array(test_h.o(null, 'a')), '1', '1')))))
  , 'min = max = numero di opzioni: ok');
select lives_ok(format('select public.save_product(%L)', test_h.base(jsonb_build_object('name', 'MinOpz', 'groups', jsonb_build_array(test_h.g(null, 'G', jsonb_build_array(test_h.o(null, 'a'), test_h.o(null, 'b')), '2', '2')))))
  , 'min = numero di opzioni (2): ok');
select lives_ok(format('select public.save_product(%L)', test_h.base(jsonb_build_object('name', 'MaxGrande', 'groups', jsonb_build_array(test_h.g(null, 'G', jsonb_build_array(test_h.o(null, 'a')), '0', '5')))))
  , 'max maggiore del numero di opzioni: ok (non respinto)');
select lives_ok(format('select public.save_product(%L)', test_h.base(jsonb_build_object('name', 'MinSenzaOpz', 'groups', jsonb_build_array(test_h.g(null, 'G', '[]', '0', '3')))))
  , 'min 0 senza opzioni: ok');
select lives_ok(format('select public.save_product(%L)', test_h.base(jsonb_build_object('name', 'OpzNonDisp', 'groups', jsonb_build_array(test_h.g(null, 'G',
    jsonb_build_array(test_h.o(null, 'a') || '{"available":false}', test_h.o(null, 'b') || '{"available":false}'), '2', '2')))))
  , 'le opzioni non disponibili contano nel numero: ok');

-- spazi Unicode ai bordi: ripuliti (nome, descrizione), descrizione di soli spazi larghi -> null
select lives_ok(format('select public.save_product(%L)', test_h.base('{"name":"Rifilato\n","description":"\u00a0\t"}')), 'nome con a capo finale: ok');
select lives_ok(format('select public.save_product(%L)', test_h.base('{"name":"\u00a0\tNbsp\u3000"}')), 'nome con NBSP/tab/spazio largo ai bordi: ok');
reset role;
select is((select count(*) from public.products where name = 'Rifilato'), 1::bigint, 'nome salvato senza a capo finale');
select is((select description is null from public.products where name = 'Rifilato'), true, 'descrizione di soli NBSP/tab -> null');
select is((select count(*) from public.products where name = 'Nbsp'), 1::bigint, 'nome salvato senza NBSP/tab/spazi larghi ai bordi');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001ad';

select throws_ok(format('select public.save_product(%L)', test_h.base(jsonb_build_object('category_id', gen_random_uuid()))),
  'P0001', 'category_not_found', 'categoria inesistente -> category_not_found');
reset role;
select is((select count(*) from public.products where category_id not in (select id from public.categories)), 0::bigint, 'nessun prodotto orfano');

-- ===========================================================================
-- Storico: cancellare opzioni/gruppi o il prodotto non tocca le righe degli ordini
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001ad';
select lives_ok($$insert into test_h.ids select 'pdel', public.save_product(test_h.base(jsonb_build_object('name', 'Da cancellare',
    'groups', jsonb_build_array(test_h.g(null, 'Extra', jsonb_build_array(test_h.o(null, 'bacon', '1.5')))),
    'ingredients', jsonb_build_array(test_h.i(null, 'cipolla')))))$$, 'prodotto da cancellare creato');
reset role;
insert into public.location_products (location_id, product_id) values ('00000000-0000-0000-0008-0000000000a1', test_h.id('pdel'));
insert into test_h.ids
  select 'pdel_o', o.id from public.options o join public.option_groups g on g.id = o.group_id where g.product_id = test_h.id('pdel') union all
  select 'pdel_i', id from public.product_ingredients where product_id = test_h.id('pdel');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001c2';
select lives_ok(format('insert into test_h.ids select %L, public.place_order(%L, %L, %L, %L, null, %L, null, null, null, %L)', 'odel',
    test_h.k(1), '00000000-0000-0000-0008-0000000000a1', 'pickup', 'asap', '333 1234567',
    jsonb_build_array(jsonb_build_object('product_id', test_h.id('pdel'), 'quantity', 1,
      'option_ids', jsonb_build_array(test_h.id('pdel_o')), 'removed_ingredient_ids', jsonb_build_array(test_h.id('pdel_i'))))),
  'c2: ordine con opzione e ingrediente tolto');
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001ad';
select lives_ok(format('select public.save_product(%L)', test_h.base(jsonb_build_object('id', test_h.id('pdel'), 'name', 'Da cancellare')))
  , 'admin: toglie gruppi e ingredienti del prodotto ordinato');
select lives_ok(format('delete from public.products where id = %L', test_h.id('pdel')), 'admin: cancella il prodotto ordinato');
reset role;
select is((select count(*) from public.products where id = test_h.id('pdel')), 0::bigint, 'prodotto cancellato davvero');
select is((select row(product_id, product_name, unit_price, addons, removed_ingredients)::text from public.order_items where order_id = test_h.id('odel')),
  row(null::uuid, 'Da cancellare'::text, 5.00::numeric(8,2), jsonb_build_array(jsonb_build_object('option_id', test_h.id('pdel_o'), 'name', 'bacon', 'price', 1.50)), '["cipolla"]'::jsonb)::text,
  'riga d''ordine conservata: product_id null, nome, prezzo, aggiunte e ingredienti tolti invariati');

-- ===========================================================================
-- set_product_availability
-- ===========================================================================
set local role anon;
select throws_ok($$select public.set_product_availability('00000000-0000-0000-0008-0000000000a1', '00000000-0000-0000-0008-0000000000b1', false)$$,
  '42501', null, 'anon: set_product_availability 42501');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok($$select public.set_product_availability('00000000-0000-0000-0008-0000000000a1', '00000000-0000-0000-0008-0000000000b1', false)$$,
  'P0001', 'not_authenticated', 'senza sub: not_authenticated');
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001c1';
select throws_ok($$select public.set_product_availability('00000000-0000-0000-0008-0000000000a1', '00000000-0000-0000-0008-0000000000b1', false)$$,
  'P0001', 'forbidden', 'cliente: forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001e2';
select throws_ok($$select public.set_product_availability('00000000-0000-0000-0008-0000000000a1', '00000000-0000-0000-0008-0000000000b1', false)$$,
  'P0001', 'forbidden', 'staff di un''altra sede, riga esistente: forbidden');
select throws_ok($$select public.set_product_availability('00000000-0000-0000-0008-0000000000a1', '00000000-0000-0000-0008-0000000000b2', false)$$,
  'P0001', 'forbidden', 'staff di un''altra sede, riga inesistente: forbidden (non scopre se esiste)');
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001e1';
select throws_ok($$select public.set_product_availability(null, '00000000-0000-0000-0008-0000000000b1', false)$$,
  'P0001', 'forbidden', 'staff con sede NULL: forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001e2';
select throws_ok($$select public.set_product_availability('00000000-0000-0000-0008-0000000000a1', null, false)$$,
  'P0001', 'forbidden', 'staff di un''altra sede, prodotto NULL: forbidden (autorizzazione prima)');
select throws_ok($$select public.set_product_availability('00000000-0000-0000-0008-0000000000a1', '00000000-0000-0000-0008-0000000000b1', null)$$,
  'P0001', 'forbidden', 'staff di un''altra sede, disponibilità NULL: forbidden (autorizzazione prima)');
select throws_ok($$select public.set_product_availability(null, null, null)$$,
  'P0001', 'forbidden', 'staff, tutti NULL: forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001e1';
reset role;
select is(test_h.lp_available('00000000-0000-0000-0008-0000000000a1', '00000000-0000-0000-0008-0000000000b1'), true, 'rifiuti: riga invariata');

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001e1';
select throws_ok($$select public.set_product_availability('00000000-0000-0000-0008-0000000000a1', '00000000-0000-0000-0008-0000000000b1', null)$$,
  'P0001', 'invalid_request', 'p_available NULL: invalid_request');
select throws_ok($$select public.set_product_availability('00000000-0000-0000-0008-0000000000a1', null, false)$$,
  'P0001', 'invalid_request', 'staff della sede, prodotto NULL: invalid_request');
select throws_ok($$select public.set_product_availability('00000000-0000-0000-0008-0000000000a1', '00000000-0000-0000-0008-0000000000b2', false)$$,
  'P0001', 'product_not_in_location', 'staff della sede, prodotto non in sede: product_not_in_location');
select lives_ok($$select public.set_product_availability('00000000-0000-0000-0008-0000000000a1', '00000000-0000-0000-0008-0000000000b1', false)$$,
  'staff della propria sede: esaurito ok');
reset role;
select is(test_h.lp_available('00000000-0000-0000-0008-0000000000a1', '00000000-0000-0000-0008-0000000000b1'), false, 'staff: riga aggiornata a non disponibile');
select is(test_h.lp_available('00000000-0000-0000-0008-0000000000a2', '00000000-0000-0000-0008-0000000000b1'), true, 'solo la sede indicata cambia');

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001c1';
select throws_ok($$select test_h.order_b1(10)$$, 'P0001', 'product_unavailable', 'prodotto esaurito in sede: place_order -> product_unavailable');
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001e1';
select lives_ok($$select public.set_product_availability('00000000-0000-0000-0008-0000000000a1', '00000000-0000-0000-0008-0000000000b1', true)$$,
  'staff: di nuovo disponibile');
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001c1';
select lives_ok($$select test_h.order_b1(11)$$, 'prodotto di nuovo disponibile: place_order ok');

set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001ad';
select lives_ok($$select public.set_product_availability('00000000-0000-0000-0008-0000000000a2', '00000000-0000-0000-0008-0000000000b2', false)$$,
  'admin: qualunque sede');
select throws_ok($$select public.set_product_availability('00000000-0000-0000-0008-0000000000a1', '00000000-0000-0000-0008-0000000000b2', false)$$,
  'P0001', 'product_not_in_location', 'admin, prodotto non in sede: product_not_in_location');
select throws_ok($$select public.set_product_availability(null, '00000000-0000-0000-0008-0000000000b1', false)$$,
  'P0001', 'invalid_request', 'admin, sede NULL: invalid_request');
select throws_ok($$select public.set_product_availability('00000000-0000-0000-0008-0000000000a2', null, false)$$,
  'P0001', 'invalid_request', 'admin, prodotto NULL: invalid_request');
set local request.jwt.claim.sub = '00000000-0000-0000-0008-0000000001a2';
select lives_ok($$select public.set_product_availability('00000000-0000-0000-0008-0000000000a2', '00000000-0000-0000-0008-0000000000b1', false)$$,
  'admin con sede assegnata: anche un''altra sede');
reset role;
select is(test_h.lp_available('00000000-0000-0000-0008-0000000000a2', '00000000-0000-0000-0008-0000000000b2'), false, 'admin: riga aggiornata');
select is(test_h.lp_available('00000000-0000-0000-0008-0000000000a2', '00000000-0000-0000-0008-0000000000b1'), false, 'admin con sede: riga aggiornata');

select * from finish();
rollback;
