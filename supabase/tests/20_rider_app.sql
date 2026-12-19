begin;
create extension if not exists pgtap;
select plan(147);

-- ===========================================================================
-- 0024 (Fase 3, Blocco A): orders.ready_at, available_deliveries senza coordinate, my_deliveries,
-- chiusura della lettura diretta di orders/order_items per il rider; A5: cancellazione di un rider.
-- Fixture (superutente). Prefissi UUID: 0001 utenti, 0002 sedi, 0003 prodotti, 0007 categorie,
-- 0009 chiavi di idempotenza (= numero dell'ordine di test).
-- c1 «Mario Rossi», c2 clienti; r1, r2 rider di Lequile; r3 rider di Lecce; rd rider di Lequile
-- da cancellare (A5); e1 staff Lequile; ad admin. now() è fisso nella transazione.
-- ===========================================================================
insert into public.locations (id, name, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes) values
  ('00000000-0000-0000-0002-000000000001', 'Lequile', '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true, true, 2.00, 30),
  ('00000000-0000-0000-0002-000000000002', 'Lecce',   '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true, true, 1.00, 30);
insert into public.categories (id, name) values ('00000000-0000-0000-0007-000000000001', 'Contorni');
insert into public.products (id, category_id, name, base_price) values
  ('00000000-0000-0000-0003-000000000001', '00000000-0000-0000-0007-000000000001', 'Patatine', 3.00),
  ('00000000-0000-0000-0003-000000000002', '00000000-0000-0000-0007-000000000001', 'Bibita', 2.50);
insert into public.location_products (location_id, product_id)
  select l, p from unnest(array['00000000-0000-0000-0002-000000000001', '00000000-0000-0000-0002-000000000002']::uuid[]) l,
                   unnest(array['00000000-0000-0000-0003-000000000001', '00000000-0000-0000-0003-000000000002']::uuid[]) p;

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0001-0000000000c1', 'c1@x.it', '{"full_name":"Mario Rossi"}'),
  ('00000000-0000-0000-0001-0000000000c2', 'c2@x.it', '{"full_name":"Luigi Bianchi"}'),
  ('00000000-0000-0000-0001-0000000000a1', 'r1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a2', 'r2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a3', 'r3@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000d1', 'rider.dacancellare@x.it', '{"full_name":"Ugo Dacancellare"}'),
  ('00000000-0000-0000-0001-0000000000e1', 'e1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000ad', 'ad@x.it', '{}');
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000001'
 where id in ('00000000-0000-0000-0001-0000000000a1', '00000000-0000-0000-0001-0000000000a2');
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000002' where id = '00000000-0000-0000-0001-0000000000a3';
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000001', phone = '347 1112223'
 where id = '00000000-0000-0000-0001-0000000000d1';
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000e1';
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0001-0000000000ad';

create schema test_h;
grant usage on schema test_h to authenticated, anon;
create function test_h.k(n int) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0009-' || lpad(n::text, 12, '0'))::uuid $$;
-- FIXTURE: l'ordine appena creato passa ad 'accettato' (limite di 3 ordini 'nuovo' per cliente)
create function test_h.accepted(p_id uuid) returns uuid language sql security definer as
$$ update public.orders set status = 'accettato' where id = p_id returning id $$;
-- ordine n come utente corrente: 2 Patatine (6.00) + 1 Bibita (2.50) = 8.50 + consegna
create function test_h.po(n int, p_type text default 'delivery', p_loc uuid default '00000000-0000-0000-0002-000000000001') returns uuid
language sql as $$
  select test_h.accepted(public.place_order(
    p_idempotency_key => test_h.k(n), p_location_id => p_loc, p_type => p_type::public.order_type,
    p_time_mode => 'asap', p_requested_time => null, p_phone => '333 1234567', p_email => null,
    p_address => 'Via Roma ' || n || ', Lequile', p_note => 'Senza sale per la cucina',
    p_items => jsonb_build_array(
      jsonb_build_object('product_id', '00000000-0000-0000-0003-000000000001', 'quantity', 2),
      jsonb_build_object('product_id', '00000000-0000-0000-0003-000000000002', 'quantity', 1)),
    p_reward_id => null, p_customer_name => null, p_address_notes => 'Scala B, citofono ' || n,
    p_dest_lat => 40.30 + n / 1000.0, p_dest_lng => 18.13))
$$;
create function test_h.oid(n int) returns uuid language sql stable security definer as
$$ select id from public.orders where idempotency_key = test_h.k(n) $$;
create function test_h.o(n int) returns public.orders language sql stable security definer as
$$ select * from public.orders where idempotency_key = test_h.k(n) $$;
-- FIXTURE: porta l'ordine n a 'pronto' (dallo stato in cui è) con orario promesso now() + p_min
create function test_h.ready(n int, p_min int default 0) returns void language sql security definer as
$$ update public.orders set status = 'pronto', promised_time = now() + make_interval(mins => p_min) where idempotency_key = test_h.k(n) $$;
create function test_h.set_status(n int, p_status text) returns void language sql security definer as
$$ update public.orders set status = p_status::public.order_status where idempotency_key = test_h.k(n) $$;
-- id delle consegne restituite da my_deliveries per il chiamante, in ordine
create function test_h.mine() returns uuid[] language sql stable as
$$ select coalesce(array_agg(d.id), '{}') from public.my_deliveries() d $$;
-- tabelle (public e auth) in cui una riga, letta come testo, contiene p_text (ignora maiuscole)
create function test_h.leaks(p_text text) returns text language plpgsql stable security definer as $$
declare
  t record;
  n bigint;
  r text := '';
begin
  for t in select c.oid::regclass::text as name from pg_class c join pg_namespace s on s.oid = c.relnamespace
            where s.nspname in ('public', 'auth') and c.relkind in ('r', 'p') order by 1 loop
    execute format('select count(*) from %s x where x::text ilike %L', t.name, '%' || p_text || '%') into n;
    if n > 0 then r := r || t.name || ':' || n || ' '; end if;
  end loop;
  return nullif(btrim(r), '');
end $$;
grant execute on all functions in schema test_h to authenticated, anon;

-- ===========================================================================
-- Catalogo
-- ===========================================================================
select has_column('public', 'orders', 'ready_at', 'orders.ready_at');
select col_type_is('public', 'orders', 'ready_at', 'timestamp with time zone', 'orders.ready_at è timestamptz');
select col_is_null('public', 'orders', 'ready_at', 'orders.ready_at ammessa nulla (ordini precedenti, asporto)');
select has_trigger('public', 'orders', 'orders_set_ready_at', 'trigger orders_set_ready_at');
select ok((select tgtype & 2 = 2 and tgtype & 16 = 16 from pg_trigger where tgname = 'orders_set_ready_at'), 'orders_set_ready_at: BEFORE UPDATE');
select is((select pg_get_triggerdef(oid) ~ 'UPDATE OF status' from pg_trigger where tgname = 'orders_set_ready_at'), true, 'orders_set_ready_at: solo UPDATE OF status');
select is((select proacl::text from pg_proc where oid = 'public.set_order_ready_at()'::regprocedure), '{postgres=X/postgres}',
  'set_order_ready_at: nessun EXECUTE a PUBLIC, anon, authenticated, service_role');
select ok((select 'search_path=""' = any(proconfig) from pg_proc where oid = 'public.set_order_ready_at()'::regprocedure), 'set_order_ready_at: search_path vuoto');

select ok((select prosecdef and 'search_path=""' = any(proconfig) and provolatile = 's' from pg_proc where oid = f::regprocedure),
  f || ': security definer, stable, search_path vuoto')
  from unnest(array['public.available_deliveries()', 'public.my_deliveries()']) f;
select is((select proacl::text from pg_proc where oid = f::regprocedure), '{postgres=X/postgres,authenticated=X/postgres}',
  f || ': EXECUTE solo a authenticated (niente PUBLIC/anon/service_role)')
  from unnest(array['public.available_deliveries()', 'public.my_deliveries()']) f;
select is((select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname = f), 1::bigint, f || ': una sola funzione')
  from unnest(array['available_deliveries', 'my_deliveries']) f;
select is(pg_get_function_result('public.available_deliveries()'::regprocedure),
  'TABLE(id uuid, customer_name text, address text, requested_time timestamp with time zone, promised_time timestamp with time zone, items_count integer, total numeric, ready_at timestamp with time zone)',
  'available_deliveries: colonne esatte (senza dest_lat, dest_lng, created_at; con ready_at)');
select is(pg_get_function_result('public.my_deliveries()'::regprocedure),
  'TABLE(id uuid, status text, customer_name text, phone text, address text, address_notes text, dest_lat double precision, dest_lng double precision, total numeric, requested_time timestamp with time zone, promised_time timestamp with time zone, claimed_at timestamp with time zone, delivered_at timestamp with time zone, paid_with text, items jsonb)',
  'my_deliveries: colonne esatte del contratto');
select ok(pg_get_function_result('public.my_deliveries()'::regprocedure) !~* c, 'my_deliveries: nessuna colonna ' || c)
  from unnest(array['email', 'user_id', '\mnote\M', 'idempotency', 'rider_id', 'unit_price', 'product_id', 'location_id']) c;
select ok(pg_get_function_result('public.available_deliveries()'::regprocedure) !~* c, 'available_deliveries: nessuna colonna ' || c)
  from unnest(array['dest_lat', 'dest_lng', 'phone', 'email', 'note', 'created_at', 'user_id']) c;
select is((select count(*) from pg_policies where schemaname = 'public' and policyname in ('orders_select_rider', 'order_items_select_rider')), 0::bigint,
  'policy orders_select_rider e order_items_select_rider tolte');
select is((select string_agg(policyname, ',' order by policyname) from pg_policies where schemaname = 'public' and tablename in ('orders', 'order_items')),
  'order_items_select,orders_select', 'orders/order_items: restano solo le policy di 0003 (cliente, staff, admin)');
select is((select string_agg(policyname, ',') from pg_policies where schemaname = 'public' and tablename = 'rider_locations'), 'rider_locations_select',
  'rider_locations: policy invariata');

-- ===========================================================================
-- ready_at
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select isnt(test_h.po(n), null::uuid, 'c1 crea l''ordine ' || n) from generate_series(1, 3) n;
select isnt(test_h.po(4, 'pickup'), null::uuid, 'c1 crea l''asporto 4');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select isnt(test_h.po(n), null::uuid, 'c2 crea l''ordine ' || n) from generate_series(5, 7) n;
select isnt(test_h.po(8, 'delivery', '00000000-0000-0000-0002-000000000002'), null::uuid, 'c2 crea l''ordine 8 a Lecce');
reset role;
select is((test_h.o(1)).ready_at, null::timestamptz, 'ordine accettato: ready_at nulla');
-- percorso vero dello staff fino a pronto
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.set_order_status(%L, ''in_preparazione'')', test_h.oid(1)), 'staff: ordine 1 in preparazione');
select is((test_h.o(1)).ready_at, null::timestamptz, 'in preparazione: ready_at ancora nulla');
select lives_ok(format('select public.set_order_status(%L, ''pronto'')', test_h.oid(1)), 'staff: ordine 1 pronto');
select is((test_h.o(1)).ready_at, now(), 'consegna pronta dallo staff: ready_at = adesso');
select lives_ok(format('select public.set_order_status(%L, ''in_preparazione'')', test_h.oid(4)), 'staff: asporto 4 in preparazione');
select lives_ok(format('select public.set_order_status(%L, ''pronto'')', test_h.oid(4)), 'staff: asporto 4 pronto');
select is((test_h.o(4)).ready_at, null::timestamptz, 'asporto pronto: ready_at resta nulla');
reset role;
-- da pronto a pronto (correzione da SQL): non cambia
update public.orders set ready_at = now() - interval '10 minutes' where id = test_h.oid(1);
select test_h.set_status(1, 'pronto');
select is((test_h.o(1)).ready_at, now() - interval '10 minutes', 'da pronto a pronto: ready_at invariata');
update public.orders set promised_time = now() + interval '65 minutes' where id = test_h.oid(1);
select is((test_h.o(1)).ready_at, now() - interval '10 minutes', 'altro aggiornamento con ordine pronto: ready_at invariata');
select test_h.ready(n, 10 * n) from generate_series(2, 3) n;
select test_h.ready(n, 10 * n) from generate_series(5, 8) n;
select is((test_h.o(n)).ready_at, now(), 'ordine ' || n || ' pronto: ready_at = adesso') from unnest(array[2, 3, 5, 6, 7, 8]) n;

-- ===========================================================================
-- available_deliveries (nuova forma)
-- ===========================================================================
set local role anon;
select throws_ok($$select * from public.available_deliveries()$$, '42501', 'permission denied for function available_deliveries', 'anon: negato');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok($$select * from public.available_deliveries()$$, 'P0001', 'not_authenticated', 'senza sessione -> not_authenticated');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok($$select * from public.available_deliveries()$$, 'P0001', 'forbidden', 'cliente -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok($$select * from public.available_deliveries()$$, 'P0001', 'forbidden', 'staff -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok($$select * from public.available_deliveries()$$, 'P0001', 'forbidden', 'admin -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok($$select * from public.available_deliveries()$$, 'P0001', 'not_in_shift', 'rider fuori turno -> not_in_shift');
select lives_ok($$select public.start_shift()$$, 'r1 apre il turno');
-- ordinamento invariato: promised_time (ordine 1 fra un'ora, gli altri fra 10*n minuti)
select is((select array_agg(d.id) from public.available_deliveries() d),
  array[test_h.oid(2), test_h.oid(3), test_h.oid(5), test_h.oid(6), test_h.oid(1), test_h.oid(7)],
  'r1: consegne pronte di Lequile per orario (niente asporto, niente Lecce)');
select is((select array_agg(k order by k) from public.available_deliveries() d, jsonb_object_keys(to_jsonb(d)) k where d.id = test_h.oid(2)),
  array['address', 'customer_name', 'id', 'items_count', 'promised_time', 'ready_at', 'requested_time', 'total'],
  'elenco: solo le chiavi del contratto');
select is((select d.customer_name || '|' || d.address || '|' || d.items_count || '|' || d.total || '|' || (d.ready_at = now())
             from public.available_deliveries() d where d.id = test_h.oid(2)),
  'Mario Rossi|Via Roma 2, Lequile|2|10.50|true', 'elenco: nome, via, righe, totale, ready_at');
select is((select d.ready_at from public.available_deliveries() d where d.id = test_h.oid(1)), now() - interval '10 minutes',
  'elenco: ready_at dell''ordine (pronto da 10 minuti)');
select ok(not exists (select 1 from public.available_deliveries() d where to_jsonb(d)::text ~* '(333 1234567|Scala|citofono|Senza sale|c1@x|40\.30|18\.13)'),
  'elenco: niente telefono, note, nota, email, coordinate');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a3';
select lives_ok($$select public.start_shift()$$, 'r3 (Lecce) apre il turno');
select is((select array_agg(d.id) from public.available_deliveries() d), array[test_h.oid(8)], 'r3 vede solo la consegna di Lecce');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select lives_ok($$select public.start_shift()$$, 'r2 apre il turno');

-- ===========================================================================
-- my_deliveries e lettura diretta
-- ===========================================================================
reset role;
set local role anon;
select throws_ok($$select * from public.my_deliveries()$$, '42501', 'permission denied for function my_deliveries', 'anon: my_deliveries negato');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok($$select * from public.my_deliveries()$$, 'P0001', 'not_authenticated', 'my_deliveries senza sessione -> not_authenticated');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is(test_h.mine(), '{}'::uuid[], 'r1 senza consegne: elenco vuoto');
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(2)), 'r1 prende l''ordine 2');
reset role;
-- FIXTURE: righe dell'ordine 2 in ordine diverso da quello di inserimento (position decide)
update public.order_items set position = 3 where order_id = test_h.oid(2) and position = 1;
update public.order_items set position = 1 where order_id = test_h.oid(2) and position = 2;
-- formato vero di place_order (0003): {option_id, name, price}; removed_ingredients = nomi
update public.order_items set addons = '[{"option_id":"00000000-0000-0000-0005-000000000001","name":"Salsa","price":0.5},{"option_id":"00000000-0000-0000-0005-000000000002","name":"Cheddar","price":1.0}]',
       removed_ingredients = '["sale"]'
 where order_id = test_h.oid(2) and product_name = 'Patatine';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is(test_h.mine(), array[test_h.oid(2)], 'r1 vede la consegna presa');
select is((select d.status || '|' || d.customer_name || '|' || d.phone || '|' || d.address || '|' || d.address_notes || '|'
               || d.dest_lat || '|' || d.dest_lng || '|' || d.total || '|' || (d.claimed_at = now()) || '|'
               || coalesce(d.delivered_at::text, 'null') || '|' || coalesce(d.paid_with, 'null') || '|' || (d.promised_time = now() + interval '20 minutes')
               || '|' || coalesce(d.requested_time::text, 'null')
             from public.my_deliveries() d),
  'in_consegna|Mario Rossi|333 1234567|Via Roma 2, Lequile|Scala B, citofono 2|40.302|18.13|10.50|true|null|null|true|null',
  'my_deliveries: dati completi per portare la consegna');
select is((select d.items from public.my_deliveries() d),
  '[{"addons": [], "quantity": 1, "is_reward": false, "product_name": "Bibita", "removed_ingredients": []}, {"addons": ["Salsa", "Cheddar"], "quantity": 2, "is_reward": false, "product_name": "Patatine", "removed_ingredients": ["sale"]}]'::jsonb,
  'my_deliveries: righe per position con nome, quantità, aggiunte (solo i nomi, in ordine), ingredienti tolti, premio');
select ok(not exists (select 1 from public.my_deliveries() d where d.items::text ~ '(option_id|price|0005-0000)'),
  'my_deliveries: aggiunte senza id né prezzi');
select is((select array_agg(k order by k) from public.my_deliveries() d, jsonb_object_keys(to_jsonb(d)) k),
  array['address', 'address_notes', 'claimed_at', 'customer_name', 'delivered_at', 'dest_lat', 'dest_lng', 'id', 'items', 'paid_with',
        'phone', 'promised_time', 'requested_time', 'status', 'total'],
  'my_deliveries: solo le chiavi del contratto');
select ok(not exists (select 1 from public.my_deliveries() d
                       where to_jsonb(d)::text ~* ('(c1@x|Senza sale|' || test_h.k(2) || '|00000000-0000-0000-0001-0000000000c1|unit_price|00000000-0000-0000-0003)')),
  'my_deliveries: niente email, nota per la cucina, idempotency_key, user_id, prezzi unitari, product_id');
-- lettura diretta chiusa, anche della propria consegna
select is((select count(*) from public.orders), 0::bigint, 'r1: nessun ordine leggibile direttamente (nemmeno il proprio)');
select is((select count(*) from public.orders where id = test_h.oid(2)), 0::bigint, 'r1: la propria consegna non si legge da orders');
select is((select count(*) from public.order_items), 0::bigint, 'r1: nessuna riga leggibile direttamente');
select throws_ok(format('update public.orders set status = ''completato'' where id = %L', test_h.oid(2)), '42501', 'permission denied for table orders',
  'r1: UPDATE diretto su orders ancora negato');
-- gli altri non vedono la consegna di r1
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select is(test_h.mine(), '{}'::uuid[], 'r2 (stessa sede) non vede la consegna di r1');
select is((select count(*) from public.orders), 0::bigint, 'r2: nessun ordine leggibile direttamente');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a3';
select is(test_h.mine(), '{}'::uuid[], 'r3 (altra sede) non vede la consegna di r1');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is(test_h.mine(), '{}'::uuid[], 'il cliente dell''ordine: my_deliveries vuoto');
select is((select array_agg(id order by id) from public.orders),
  (select array_agg(x order by x) from unnest(array[test_h.oid(1), test_h.oid(2), test_h.oid(3), test_h.oid(4)]) x), 'il cliente legge ancora i propri ordini');
select is((select count(*) from public.order_items where order_id = test_h.oid(2)), 2::bigint, 'il cliente legge ancora le righe del proprio ordine');
select is((select rider_id from public.orders where id = test_h.oid(2)), '00000000-0000-0000-0001-0000000000a1'::uuid, 'il cliente vede ancora che c''è un rider (M6)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is(test_h.mine(), '{}'::uuid[], 'staff: my_deliveries vuoto');
select is((select count(*) from public.orders), 7::bigint, 'lo staff di Lequile legge ancora tutti gli ordini della sede');
select is((select count(*) from public.order_items where order_id = test_h.oid(2)), 2::bigint, 'lo staff legge ancora le righe');
select is((select phone from public.orders where id = test_h.oid(2)), '333 1234567', 'lo staff legge ancora i dati completi');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is(test_h.mine(), '{}'::uuid[], 'admin: my_deliveries vuoto');
select is((select count(*) from public.orders), 8::bigint, 'l''admin legge ancora tutti gli ordini');
-- un rider che ordina come cliente legge il proprio ordine (ramo user_id di 0003)
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select isnt(test_h.po(9), null::uuid, 'r2 ordina come cliente');
select is((select array_agg(id) from public.orders), array[test_h.oid(9)], 'r2 legge da orders solo il proprio ordine da cliente');
select is(test_h.mine(), '{}'::uuid[], 'il proprio ordine da cliente non è una consegna di r2');

-- ordinamento, finestra delle 12 ore, conclusa, annullata, rilasciata
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(n)), 'r1 prende l''ordine ' || n) from unnest(array[3, 5, 6, 7]) n;
reset role;
-- FIXTURE: orari di presa diversi
update public.orders set rider_claimed_at = now() - interval '30 minutes' where id = test_h.oid(3);
update public.orders set rider_claimed_at = now() - interval '40 minutes' where id = test_h.oid(5);
update public.orders set rider_claimed_at = now() - interval '2 hours' where id = test_h.oid(6);
update public.orders set rider_claimed_at = now() - interval '3 hours' where id = test_h.oid(7);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is(test_h.mine(), array[test_h.oid(7), test_h.oid(6), test_h.oid(5), test_h.oid(3), test_h.oid(2)],
  'in corso: dalla presa più vecchia alla più recente');
select lives_ok(format('select public.complete_delivery(%L, ''cash'')', test_h.oid(6)), 'r1 consegna il 6 (contanti)');
select lives_ok(format('select public.complete_delivery(%L, ''pos'')', test_h.oid(7)), 'r1 consegna il 7 (POS)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.cancel_order(%L)', test_h.oid(5)), 'lo staff annulla il 5 in consegna');
select lives_ok(format('select public.release_delivery(%L)', test_h.oid(3)), 'lo staff rilascia il 3');
reset role;
-- FIXTURE: il 7 consegnato 10 minuti fa, il 6 adesso
update public.orders set delivered_at = now() - interval '10 minutes' where id = test_h.oid(7);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is(test_h.mine(), array[test_h.oid(2), test_h.oid(6), test_h.oid(7), test_h.oid(5)],
  'in corso prima; poi concluse/annullate dalla più recente (6 adesso, 7 10 min fa, 5 annullato con presa 40 min fa); il rilasciato 3 sparisce');
select is((select string_agg(d.status || ':' || coalesce(d.paid_with, '-'), ',') from public.my_deliveries() d),
  'in_consegna:-,completato:cash,completato:pos,annullato:-', 'stato e pagamento di ogni consegna');
select is((select (d.delivered_at = now())::text from public.my_deliveries() d where d.id = test_h.oid(6)), 'true', 'delivered_at della consegna conclusa');
select is((select string_agg(d.status || ':' || coalesce(d.phone, '-') || ':' || coalesce(d.address_notes, '-') || ':' || coalesce(d.dest_lat::text, '-')
                            || ':' || coalesce(d.dest_lng::text, '-') || ':' || (d.address is not null) || ':' || (d.customer_name is not null), ',')
             from public.my_deliveries() d where d.id in (test_h.oid(2), test_h.oid(6), test_h.oid(5))),
  'in_consegna:333 1234567:Scala B, citofono 2:40.302:18.13:true:true,completato:-:-:-:-:true:true,annullato:-:-:-:-:true:true',
  'telefono, note dell''indirizzo e coordinate solo per la consegna in corso; nome e via restano');
reset role;
update public.orders set rider_claimed_at = now() - interval '11 hours 59 minutes' where id = test_h.oid(6);
update public.orders set rider_claimed_at = now() - interval '12 hours 1 minute', delivered_at = now() - interval '12 hours' where id = test_h.oid(7);
update public.orders set rider_claimed_at = now() - interval '13 hours' where id = test_h.oid(2);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is(test_h.mine(), array[test_h.oid(2), test_h.oid(6), test_h.oid(5)],
  'finestra: in corso presa 13 h fa sì, conclusa presa 11h59m fa sì, conclusa presa 12h01m fa no');
-- rider retrocesso a cliente a metà consegna: legge e conclude
reset role;
update public.profiles set role = 'customer' where id = '00000000-0000-0000-0001-0000000000a1';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is(test_h.mine(), array[test_h.oid(2), test_h.oid(6), test_h.oid(5)], 'rider retrocesso: vede ancora le sue consegne (nessun controllo di ruolo)');
select lives_ok(format('select public.complete_delivery(%L, ''cash'')', test_h.oid(2)), 'rider retrocesso: conclude la consegna in corso');
select is(test_h.mine(), array[test_h.oid(6), test_h.oid(5)], 'rider retrocesso: la consegna presa 13 h fa, conclusa, sparisce');
select is((select count(*) from public.orders), 0::bigint, 'rider retrocesso: nessuna lettura diretta');
reset role;
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000a1';

-- ===========================================================================
-- A5: cancellazione di un rider (Dashboard -> Delete user = delete da auth.users)
-- rd: turno aperto, due consegne concluse (contanti e POS), una in corso con posizione, token push
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select isnt(test_h.po(n), null::uuid, 'c2 crea l''ordine ' || n) from generate_series(11, 13) n;
reset role;
insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000d1', 'tok-rider-da-cancellare', 'android', 'rider');
-- FIXTURE: rd ha anche una riga di consenso (come se avesse usato l'app clienti)
insert into public.consent_log (user_id, granted, policy_version) values ('00000000-0000-0000-0001-0000000000d1', true, 'marketing-test');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000d1';
select lives_ok($$select public.start_shift()$$, 'rd apre il turno (prima che gli ordini siano pronti: riceve gli avvisi)');
reset role;
select test_h.ready(n) from generate_series(11, 13) n;
select is((select count(*) from public.notifications_outbox where user_id = '00000000-0000-0000-0001-0000000000d1' and kind = 'delivery_available'),
  3::bigint, 'rd ha 3 avvisi delivery_available in coda');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000d1';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(n)), 'rd prende l''ordine ' || n) from generate_series(11, 13) n;
select lives_ok(format('select public.complete_delivery(%L, ''cash'')', test_h.oid(11)), 'rd consegna l''11 (contanti)');
select lives_ok(format('select public.complete_delivery(%L, ''pos'')', test_h.oid(12)), 'rd consegna il 12 (POS)');
select lives_ok(format('select public.push_location(%L, 40.35, 18.20, 12, 90, 5)', test_h.oid(13)), 'rd invia la posizione per il 13');
reset role;
create temp table rd_shift on commit drop as
  select id from public.rider_shifts where rider_id = '00000000-0000-0000-0001-0000000000d1' and ended_at is null;
grant select on rd_shift to authenticated;
select is(test_h.leaks('00000000-0000-0000-0001-0000000000d1'),
  'auth.users:1 consent_log:1 notifications_outbox:3 orders:3 profiles:1 push_tokens:1 rider_events:5 rider_locations:1 rider_shifts:1',
  'prima della cancellazione: l''id di rd compare in utente, profilo, consenso, coda push, token, turno, consegne, eventi e posizione');
delete from auth.users where id = '00000000-0000-0000-0001-0000000000d1';
select is(test_h.leaks('00000000-0000-0000-0001-0000000000d1'), null, 'dopo la cancellazione: l''id di rd non compare più in nessuna tabella');
select is(test_h.leaks(v), null, 'dopo la cancellazione: nessuna traccia di ' || v)
  from unnest(array['rider.dacancellare@x.it', 'Dacancellare', '347 1112223', 'tok-rider-da-cancellare']) v;
select is((select coalesce(rider_id::text, 'null') || '|' || (ended_at = now()) from public.rider_shifts where id = (select id from rd_shift)),
  'null|true', 'il turno resta senza rider ed è chiuso adesso (trigger di 0010)');
select is((select string_agg(status || ':' || coalesce(rider_id::text, 'null') || ':' || (rider_shift_id = (select id from rd_shift)), ',' order by idempotency_key)
             from public.orders where idempotency_key in (test_h.k(11), test_h.k(12), test_h.k(13))),
  'completato:null:true,completato:null:true,in_consegna:null:true', 'consegne senza rider ma ancora legate al turno');
select is((select count(*) || '|' || count(*) filter (where rider_id is null and actor_id is null) from public.rider_events
            where order_id in (test_h.oid(11), test_h.oid(12), test_h.oid(13))),
  '5|5', 'eventi conservati senza rider né autore');
select is((select count(*) from public.rider_locations where order_id = test_h.oid(13)), 0::bigint, 'posizione cancellata');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is((select public.shift_report_summary(id) - 'shift_id' - 'started_at' - 'ended_at' from rd_shift),
  '{"partial": false, "cancelled": 0, "pos_total": 10.50, "cash_total": 10.50, "deliveries": 2, "in_progress": 1, "unspecified_total": 0.00, "avg_duration_seconds": 0}'::jsonb,
  'report del turno ancora calcolabile dallo staff');
select is((select string_agg(r.customer_name || ':' || r.status || ':' || coalesce(r.paid_with, '-'), ',' order by r.order_id)
             from rd_shift, public.shift_report_rows(rd_shift.id) r),
  (select string_agg('Luigi Bianchi:' || s || ':' || p, ',' order by i)
     from (values (test_h.oid(11), 'completato', 'cash'), (test_h.oid(12), 'completato', 'pos'), (test_h.oid(13), 'in_consegna', '-')) v(i, s, p)),
  'righe del report con il nome del cliente');
select ok(not exists (select 1 from rd_shift, public.shift_report_rows(rd_shift.id) r where to_jsonb(r)::text ~* 'Dacancellare|d1@|0001-0000000000d1'),
  'nessun dato del rider nel report');
select lives_ok(format('select public.release_delivery(%L)', test_h.oid(13)), 'lo staff rilascia la consegna rimasta senza rider');
reset role;
select is((test_h.o(13)).status::text || '|' || coalesce((test_h.o(13)).rider_shift_id::text, 'null'), 'pronto|null', 'la consegna torna pronta per un altro rider');

select * from finish();
rollback;
