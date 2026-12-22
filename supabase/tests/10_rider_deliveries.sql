begin;
create extension if not exists pgtap;
create extension if not exists pgrowlocks; -- solo per verificare i blocchi di riga
select plan(262);

-- 0029: place_order accoda ora anche 'order_received' (coperto da 25_order_received_push.sql). Questo file
-- verifica i soli flussi del workflow e conta le righe outbox: il trigger di test scarta quelle righe.
create function pg_temp.drop_order_received() returns trigger language plpgsql as $f$ begin return null; end $f$;
create trigger zz_test_drop_order_received before insert on public.notifications_outbox
  for each row when (new.kind = 'order_received') execute function pg_temp.drop_order_received();

-- ===========================================================================
-- Fixture (superutente). Prefissi UUID: 0001 utenti, 0002 sedi, 0003 prodotti, 0007 categorie,
-- 0009 chiavi di idempotenza (= numero dell'ordine di test).
-- c1 (nome "Mario Rossi"), c2 (senza nome) clienti; r1, r2, r4 rider di Lequile (r4 mai in
-- turno); r3 rider di Lecce; e1 staff Lequile; e2 staff Lecce; ad admin.
-- Gli ordini nascono da place_order (come cliente); lo stato 'pronto' è una fixture da
-- superutente (il percorso degli stati è già coperto da 04_workflow). now() è fisso.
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
-- regola fedeltà nota: 1 punto per euro (le eventuali regole attive vengono disattivate)
update public.loyalty_rules set active = false where active;
insert into public.loyalty_rules (mode, points_per_unit) values ('per_euro', 1);

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0001-0000000000c1', 'c1@x.it', '{"full_name":"Mario Rossi"}'),
  ('00000000-0000-0000-0001-0000000000c2', 'c2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a1', 'r1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a2', 'r2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a3', 'r3@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a4', 'r4@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000e1', 'e1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000e2', 'e2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000ad', 'ad@x.it', '{}');
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000001'
 where id in ('00000000-0000-0000-0001-0000000000a1', '00000000-0000-0000-0001-0000000000a2', '00000000-0000-0000-0001-0000000000a4');
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000002' where id = '00000000-0000-0000-0001-0000000000a3';
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000e1';
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000002' where id = '00000000-0000-0000-0001-0000000000e2';
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0001-0000000000ad';

-- ---------------------------------------------------------------------------
-- Helper di test (schema della transazione, annullato col rollback)
-- ---------------------------------------------------------------------------
create schema test_h;
grant usage on schema test_h to authenticated, anon;

create function test_h.k(n int) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0009-' || lpad(n::text, 12, '0'))::uuid $$;
-- FIXTURE: l'ordine appena creato passa ad 'accettato' (così il limite di 3 ordini 'nuovo' per
-- cliente non interferisce; il percorso degli stati è coperto da 04_workflow)
create function test_h.accepted(p_id uuid) returns uuid language sql security definer as
$$ update public.orders set status = 'accettato' where id = p_id returning id $$;
-- ordine n come utente corrente: 2 Patatine (6.00) + 1 Bibita (2.50) = 8.50 + consegna
create function test_h.po(n int, p_type text default 'delivery', p_loc uuid default '00000000-0000-0000-0002-000000000001',
  p_name text default null, p_notes text default null, p_lat double precision default null, p_lng double precision default null) returns uuid
language sql as $$
  select test_h.accepted(public.place_order(
    p_idempotency_key => test_h.k(n), p_location_id => p_loc, p_type => p_type::public.order_type,
    p_time_mode => 'asap', p_requested_time => null, p_phone => '333 1234567', p_email => null,
    p_address => 'Via Roma 1, Lequile', p_note => 'Suonare due volte',
    p_items => jsonb_build_array(
      jsonb_build_object('product_id', '00000000-0000-0000-0003-000000000001', 'quantity', 2),
      jsonb_build_object('product_id', '00000000-0000-0000-0003-000000000002', 'quantity', 1)),
    p_reward_id => null, p_customer_name => p_name, p_address_notes => p_notes, p_dest_lat => p_lat, p_dest_lng => p_lng))
$$;
-- letture da superutente (ignorano RLS)
create function test_h.oid(n int) returns uuid language sql stable security definer as
$$ select id from public.orders where idempotency_key = test_h.k(n) $$;
create function test_h.o(n int) returns public.orders language sql stable security definer as
$$ select * from public.orders where idempotency_key = test_h.k(n) $$;
create function test_h.st(n int) returns text language sql stable security definer as
$$ select status::text from public.orders where idempotency_key = test_h.k(n) $$;
-- stato rider dell'ordine: status|rider(ultime 2 cifre)|turno=turno aperto del rider|claim=now|delivered=now|paid_with
create function test_h.rs(n int) returns text language sql stable security definer as $$
  select o.status::text || '|' || coalesce(right(o.rider_id::text, 2), '-') || '|'
      || coalesce((o.rider_shift_id = (select s.id from public.rider_shifts s where s.rider_id = o.rider_id and s.ended_at is null))::text, '-') || '|'
      || coalesce((o.rider_claimed_at = now())::text, '-') || '|' || coalesce((o.delivered_at = now())::text, '-') || '|'
      || coalesce(o.paid_with, '-')
    from public.orders o where o.idempotency_key = test_h.k(n)
$$;
-- righe outbox dell'ordine n come 'kind:status:app:cliente(ultime 2 cifre)' in ordine alfabetico
create function test_h.ob(n int) returns text[] language sql stable security definer as $$
  select coalesce(array_agg(x order by x), '{}') from (
    select kind || ':' || coalesce(payload ->> 'status', '') || ':' || app || ':' || right(user_id::text, 2) as x
      from public.notifications_outbox where payload ->> 'order_id' = test_h.oid(n)::text) s
$$;
-- eventi rider dell'ordine n come 'kind:rider:actor' (ultime 2 cifre) in ordine alfabetico
create function test_h.ev(n int) returns text[] language sql stable security definer as $$
  select coalesce(array_agg(x order by x), '{}') from (
    select kind || ':' || coalesce(right(rider_id::text, 2), '-') || ':' || coalesce(right(actor_id::text, 2), '-') || ':' || (at = now())::text as x
      from public.rider_events where order_id = test_h.oid(n)) s
$$;
create function test_h.n_events() returns bigint language sql stable security definer as $$ select count(*) from public.rider_events $$;
create function test_h.n_outbox() returns bigint language sql stable security definer as $$ select count(*) from public.notifications_outbox $$;
create function test_h.points(n int) returns int language sql stable security definer as
$$ select coalesce(sum(delta), 0)::int from public.loyalty_ledger where order_id = test_h.oid(n) and reason = 'order_earn' $$;
-- FIXTURE: porta l'ordine n a 'pronto' con orario promesso now() + p_min minuti
create function test_h.ready(n int, p_min int) returns void language sql security definer as
$$ update public.orders set status = 'pronto', promised_time = now() + make_interval(mins => p_min) where idempotency_key = test_h.k(n) $$;
create function test_h.open_shift(p_rider uuid) returns uuid language sql stable security definer as
$$ select id from public.rider_shifts where rider_id = p_rider and ended_at is null $$;
grant execute on all functions in schema test_h to authenticated, anon;

-- ===========================================================================
-- Catalogo
-- ===========================================================================
select has_column('public', 'orders', c, 'orders.' || c)
  from unnest(array['customer_name', 'address_notes', 'dest_lat', 'dest_lng', 'rider_id', 'rider_shift_id',
                    'rider_claimed_at', 'delivered_at', 'paid_with', 'near_notified_at']) c;
select col_type_is('public', 'orders', c, t, 'orders.' || c || ' è ' || t)
  from (values ('customer_name', 'text'), ('address_notes', 'text'), ('dest_lat', 'double precision'), ('dest_lng', 'double precision'),
               ('rider_id', 'uuid'), ('rider_shift_id', 'uuid'), ('rider_claimed_at', 'timestamp with time zone'),
               ('delivered_at', 'timestamp with time zone'), ('paid_with', 'text'), ('near_notified_at', 'timestamp with time zone')) v(c, t);
select fk_ok('public', 'orders', 'rider_id', 'auth', 'users', 'id', 'orders.rider_id -> auth.users');
select fk_ok('public', 'orders', 'rider_shift_id', 'public', 'rider_shifts', 'id', 'orders.rider_shift_id -> rider_shifts');
select is((select confdeltype::text from pg_constraint where conrelid = 'public.orders'::regclass and contype = 'f' and conkey = array[
            (select attnum from pg_attribute where attrelid = 'public.orders'::regclass and attname = c)]), 'n', 'orders.' || c || ': on delete set null')
  from unnest(array['rider_id', 'rider_shift_id']) c;
select has_table('public', 'rider_events', 'tabella rider_events');
select columns_are('public', 'rider_events', array['id', 'order_id', 'rider_id', 'kind', 'at', 'actor_id'], 'rider_events: colonne esatte');
select fk_ok('public', 'rider_events', 'order_id', 'public', 'orders', 'id', 'rider_events.order_id -> orders');
select is((select relrowsecurity from pg_class where oid = 'public.rider_events'::regclass), true, 'RLS abilitata su rider_events');
select ok(has_table_privilege('authenticated', 'public.rider_events', 'select')
      and not has_table_privilege('authenticated', 'public.rider_events', 'insert,update,delete,truncate,references,trigger'),
  'authenticated: solo SELECT su rider_events');
select ok(not has_table_privilege('anon', 'public.rider_events', 'select,insert,update,delete,truncate,references,trigger'), 'anon senza privilegi su rider_events');
select is((select count(*) from pg_policies where schemaname = 'public' and tablename in ('orders', 'order_items', 'rider_events') and cmd <> 'SELECT'), 0::bigint,
  'nessuna policy di scrittura su orders, order_items, rider_events');
select ok(not has_table_privilege('authenticated', 'public.orders', 'insert,update,delete,truncate,references,trigger'), 'authenticated: ancora solo SELECT su orders');

-- place_order: una sola firma (quella vecchia rimossa); dal 0021 16 parametri, 6 con default
select is((select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname = 'place_order'), 1::bigint, 'place_order: una sola funzione');
select is((select pg_get_function_identity_arguments(oid) from pg_proc where pronamespace = 'public'::regnamespace and proname = 'place_order'),
  'p_idempotency_key uuid, p_location_id uuid, p_type order_type, p_time_mode time_mode, p_requested_time timestamp with time zone, p_phone text, p_email text, p_address text, p_note text, p_items jsonb, p_reward_id uuid, p_customer_name text, p_address_notes text, p_dest_lat double precision, p_dest_lng double precision, p_zone_id uuid',
  'place_order: firma nuova con i parametri in coda (p_zone_id dal 0021)');
select is((select pronargdefaults::int from pg_proc where pronamespace = 'public'::regnamespace and proname = 'place_order'), 6, 'place_order: 6 parametri con default (p_zone_id dal 0021)');

-- funzioni nuove e ridefinite: definer, search_path vuoto, ACL esatte
select ok((select prosecdef and 'search_path=""' = any(proconfig) from pg_proc where oid = f::regprocedure), f || ': security definer e search_path vuoto')
  from unnest(array['public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)',
                    'public.available_deliveries()', 'public.claim_delivery(uuid)', 'public.release_delivery(uuid)', 'public.complete_delivery(uuid,text)']) f;
select is((select proacl::text from pg_proc where oid = f::regprocedure), '{postgres=X/postgres,authenticated=X/postgres}',
  f || ': EXECUTE solo a authenticated (niente PUBLIC/anon/service_role)')
  from unnest(array['public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)',
                    'public.available_deliveries()', 'public.claim_delivery(uuid)', 'public.release_delivery(uuid)', 'public.complete_delivery(uuid,text)']) f;
select is((select prorettype::regtype::text from pg_proc where oid = f::regprocedure), 'void', f || ' restituisce void')
  from unnest(array['public.claim_delivery(uuid)', 'public.release_delivery(uuid)', 'public.complete_delivery(uuid,text)']) f;
-- blocco FOR UPDATE della riga dell'ordine (sorgente: dentro una sola transazione pgrowlocks non
-- distingue i blocchi già presi; il comportamento fra sessioni è provato in scripts/e2e-sql.sh)
select ok((select prosrc ~* 'from\s+public\.orders\s+o\s+where\s+o\.id\s*=\s*p_order_id\s+for\s+update' from pg_proc where oid = f::regprocedure),
  f || ': SELECT ... FOR UPDATE della riga dell''ordine (sorgente)')
  from unnest(array['public.claim_delivery(uuid)', 'public.release_delivery(uuid)', 'public.complete_delivery(uuid,text)',
                    'public.set_order_status(uuid,public.order_status)', 'public.apply_order_cancel(uuid)']) f;
select is((select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname = f), 1::bigint, f || ': una sola funzione (nessun overload)')
  from unnest(array['set_order_status', 'apply_order_cancel']) f;
select is((select proacl::text from pg_proc where oid = f::regprocedure), a, f || ': ACL invariate')
  from (values ('public.set_order_status(uuid,public.order_status)', '{postgres=X/postgres,authenticated=X/postgres}'),
               ('public.apply_order_cancel(uuid)', '{postgres=X/postgres}')) v(f, a);
select is((select pg_get_function_result('public.available_deliveries()'::regprocedure)),
  'TABLE(id uuid, customer_name text, address text, requested_time timestamp with time zone, promised_time timestamp with time zone, items_count integer, total numeric, ready_at timestamp with time zone)',
  'available_deliveries: colonne esatte (nessun telefono, email, nota, address_notes; dal 0024 niente coordinate né created_at, con ready_at)');

-- ===========================================================================
-- Vincoli sulle colonne nuove (superutente)
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select lives_ok($$select test_h.po(90)$$, 'ordine 90 per le prove dei vincoli');
reset role;
select throws_ok(format('update public.orders set dest_lat = 40 where id = %L', test_h.oid(90)), '23514', null, 'solo dest_lat senza dest_lng respinto');
select throws_ok(format('update public.orders set dest_lat = 91, dest_lng = 18 where id = %L', test_h.oid(90)), '23514', null, 'dest_lat 91 respinto');
select throws_ok(format('update public.orders set dest_lat = 40, dest_lng = -180.5 where id = %L', test_h.oid(90)), '23514', null, 'dest_lng -180.5 respinto');
select throws_ok(format('update public.orders set dest_lat = ''NaN'', dest_lng = 18 where id = %L', test_h.oid(90)), '23514', null, 'dest_lat NaN respinto');
select throws_ok(format('update public.orders set paid_with = ''card'' where id = %L', test_h.oid(90)), '23514', null, 'paid_with fuori elenco respinto');
select throws_ok(format('update public.orders set address_notes = repeat(''x'', 301) where id = %L', test_h.oid(90)), '23514', null, 'address_notes oltre 300 respinto');
select throws_ok(format('update public.orders set customer_name = repeat(''x'', 101) where id = %L', test_h.oid(90)), '23514', null, 'customer_name oltre 100 respinto');
select throws_ok(format('insert into public.rider_events (order_id, kind) values (%L, ''pickup'')', test_h.oid(90)), '23514', null, 'rider_events.kind fuori elenco respinto');
select lives_ok(format('update public.orders set dest_lat = -90, dest_lng = 180, paid_with = ''pos'' where id = %L', test_h.oid(90)), 'estremi -90/180 e paid_with pos ammessi');

-- ===========================================================================
-- place_order: nome cliente, note indirizzo, coordinate
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select lives_ok($$select test_h.po(1, p_notes => '  Scala B, citofono Rossi  ', p_lat => 40.35, p_lng => 18.15)$$, 'c1: ordine 1 con note e coordinate');
select is((select customer_name || '|' || address_notes || '|' || dest_lat || '|' || dest_lng from public.orders where id = test_h.oid(1)),
  'Mario Rossi|Scala B, citofono Rossi|40.35|18.15', 'ordine 1: nome dal profilo, note ripulite, coordinate salvate (letto dal cliente)');
select lives_ok($$select test_h.po(2, p_name => '  Luigi Bianchi ')$$, 'c1: ordine 2 con nome esplicito');
select is((select customer_name || '|' || coalesce(address_notes, 'null') || '|' || coalesce(dest_lat::text, 'null') from public.orders where id = test_h.oid(2)),
  'Luigi Bianchi|null|null', 'ordine 2: nome del parametro (trim), niente note né coordinate');
select lives_ok($$select test_h.po(3, p_type => 'pickup', p_notes => 'Scala C', p_lat => 40, p_lng => 18)$$, 'c1: ordine 3 in asporto con note e coordinate');
select is((select coalesce(address, 'null') || '|' || coalesce(address_notes, 'null') || '|' || coalesce(dest_lat::text, 'null') || '|' || coalesce(dest_lng::text, 'null')
             from public.orders where id = test_h.oid(3)),
  'null|null|null|null', 'asporto: indirizzo, note e coordinate ignorati (come l''indirizzo)');
select lives_ok($$select test_h.po(4, p_name => '   ', p_notes => '   ')$$, 'c1: nome e note di soli spazi');
select is((select customer_name || '|' || coalesce(address_notes, 'null') from public.orders where id = test_h.oid(4)),
  'Mario Rossi|null', 'nome di soli spazi -> nome del profilo; note vuote -> null');
select lives_ok($$select test_h.po(5, p_name => ' ' || repeat('n', 100) || ' ', p_lat => 90, p_lng => -180)$$, 'nome di 100 caratteri (dopo il trim) e coordinate estreme ammessi');
select throws_ok($$select test_h.po(6, p_name => repeat('n', 101))$$, 'P0001', 'invalid_request', 'nome oltre 100 caratteri -> invalid_request');
select throws_ok($$select test_h.po(6, p_notes => repeat('x', 301))$$, 'P0001', 'invalid_request', 'note oltre 300 caratteri -> invalid_request');
select throws_ok($$select test_h.po(6, p_lat => 40)$$, 'P0001', 'invalid_request', 'solo latitudine -> invalid_request');
select throws_ok($$select test_h.po(6, p_lng => 18)$$, 'P0001', 'invalid_request', 'solo longitudine -> invalid_request');
select throws_ok($$select test_h.po(6, p_lat => 90.0001, p_lng => 18)$$, 'P0001', 'invalid_request', 'latitudine fuori intervallo -> invalid_request');
select throws_ok($$select test_h.po(6, p_lat => 40, p_lng => 180.0001)$$, 'P0001', 'invalid_request', 'longitudine fuori intervallo -> invalid_request');
select throws_ok($$select test_h.po(6, p_lat => 'NaN', p_lng => 18)$$, 'P0001', 'invalid_request', 'latitudine NaN -> invalid_request');
select throws_ok($$select test_h.po(6, p_lat => 40, p_lng => 'Infinity')$$, 'P0001', 'invalid_request', 'longitudine infinita -> invalid_request');
select throws_ok($$select test_h.po(6, p_type => 'pickup', p_lat => 40)$$, 'P0001', 'invalid_request', 'coordinate incomplete respinte anche in asporto');
select is(test_h.oid(6), null::uuid, 'nessun ordine 6 creato dai tentativi respinti');
-- chiamata con la vecchia lista di argomenti (posizionale, 10 e 11 argomenti): i default bastano
select lives_ok(format($$select public.place_order(%L, '00000000-0000-0000-0002-000000000001', 'delivery', 'asap', null, '333', null, 'Via X', null,
  '[{"product_id":"00000000-0000-0000-0003-000000000001","quantity":1}]'::jsonb)$$, test_h.k(7)), 'chiamata posizionale a 10 argomenti ancora valida');
select lives_ok(format($$select public.place_order(%L, '00000000-0000-0000-0002-000000000001', 'delivery', 'asap', null, '333', null, 'Via X', null,
  '[{"product_id":"00000000-0000-0000-0003-000000000001","quantity":1}]'::jsonb, null)$$, test_h.k(8)), 'chiamata posizionale a 11 argomenti ancora valida');
select is((select customer_name from public.orders where id = test_h.oid(7)), 'Mario Rossi', 'chiamata vecchia: nome dal profilo');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select lives_ok($$select test_h.po(9)$$, 'c2 (profilo senza nome): ordine 9');
select is((select customer_name from public.orders where id = test_h.oid(9)), null::text, 'profilo senza nome e nessun parametro -> customer_name null');
reset role;
update public.profiles set full_name = '  ' || repeat('m', 120) where id = '00000000-0000-0000-0001-0000000000c2';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select lives_ok($$select test_h.po(10)$$, 'c2 con nome del profilo di 120 caratteri: ordine 10');
select is((select customer_name from public.orders where id = test_h.oid(10)), repeat('m', 100), 'nome del profilo ripulito e troncato a 100 caratteri');
-- customer_name visibile a chi già vede l'ordine
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is((select customer_name from public.orders where id = test_h.oid(1)), 'Mario Rossi', 'staff della sede legge customer_name');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select is((select count(*) from public.orders where id = test_h.oid(1)), 0::bigint, 'staff di un''altra sede non vede l''ordine');
reset role;

-- ===========================================================================
-- Ordini per le consegne. Lequile: 1 (pronto +30), 2 (pronto +10), 3 asporto pronto, 4 in
-- preparazione, 11 (pronto +20), 12 (pronto +40), 13 (pronto +50), 14 (pronto +60). Lecce: 15.
-- Gli ordini di prova che non servono più si chiudono come fixture.
-- ===========================================================================
update public.orders set status = 'completato' where idempotency_key in (test_h.k(5), test_h.k(7), test_h.k(8), test_h.k(9), test_h.k(10), test_h.k(90));
select test_h.ready(1, 30), test_h.ready(2, 10), test_h.ready(3, 15);
update public.orders set status = 'in_preparazione' where idempotency_key = test_h.k(4);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select lives_ok($$select test_h.po(11), test_h.po(12), test_h.po(13)$$, 'c2: ordini 11, 12, 13');
select lives_ok($$select test_h.po(15, p_loc => '00000000-0000-0000-0002-000000000002')$$, 'c2: ordine 15 a Lecce');
reset role;
select test_h.ready(11, 20), test_h.ready(12, 40), test_h.ready(13, 50), test_h.ready(15, 5);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select lives_ok($$select test_h.po(14)$$, 'c1: ordine 14');
reset role;
select test_h.ready(14, 60);

-- turni: r1, r2, r3 in turno; r4 no
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok($$select public.start_shift()$$, 'r1 in turno');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select lives_ok($$select public.start_shift()$$, 'r2 in turno');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a3';
select lives_ok($$select public.start_shift()$$, 'r3 (Lecce) in turno');

-- ===========================================================================
-- available_deliveries
-- ===========================================================================
reset role;
set local role anon;
select throws_ok($$select * from public.available_deliveries()$$, '42501', 'permission denied for function available_deliveries', 'anon: available_deliveries negato');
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
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a4';
select throws_ok($$select * from public.available_deliveries()$$, 'P0001', 'not_in_shift', 'rider fuori turno -> not_in_shift');

set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is((select array_agg(d.id) from public.available_deliveries() d),
  array[test_h.oid(2), test_h.oid(11), test_h.oid(1), test_h.oid(12), test_h.oid(13), test_h.oid(14)],
  'r1: consegne pronte e libere di Lequile, ordinate per orario promesso (niente asporto, niente in preparazione, niente Lecce)');
select is((select d.customer_name || '|' || d.address || '|' || d.items_count || '|' || d.total || '|'
                  || (d.promised_time = now() + interval '30 minutes') || '|' || coalesce(d.requested_time::text, 'null') || '|' || (d.ready_at = now())
             from public.available_deliveries() d where d.id = test_h.oid(1)),
  'Mario Rossi|Via Roma 1, Lequile|2|10.50|true|null|true', 'ordine 1: nome, via SENZA note, 2 righe, totale 8.50+2.00, orari, pronto da adesso (0024: niente coordinate)');
select ok(not exists (select 1 from public.available_deliveries() d where to_jsonb(d)::text ~* '(333 1234567|Suonare|Scala B|citofono|c1@x)'),
  'elenco senza telefono, nota, note indirizzo, email');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a3';
select is((select array_agg(d.id) from public.available_deliveries() d), array[test_h.oid(15)], 'r3 (Lecce) vede solo le consegne di Lecce');
-- difesa in profondità: un ordine 'pronto' che avesse comunque un rider (stato incoerente, non
-- raggiungibile con le RPC) non compare nell'elenco
reset role;
update public.orders set rider_id = '00000000-0000-0000-0001-0000000000a2' where id = test_h.oid(14); -- FIXTURE incoerente
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is((select array_agg(d.id) from public.available_deliveries() d),
  array[test_h.oid(2), test_h.oid(11), test_h.oid(1), test_h.oid(12), test_h.oid(13)], 'ordine pronto con un rider già indicato: escluso dall''elenco');
reset role;
update public.orders set rider_id = null where id = test_h.oid(14);
set local role authenticated;

-- il rider non legge direttamente gli ordini non assegnati
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is((select count(*) from public.orders), 0::bigint, 'r1: nessun ordine leggibile direttamente prima di un''accettazione');
select is((select count(*) from public.order_items), 0::bigint, 'r1: nessuna riga d''ordine leggibile direttamente');

-- ===========================================================================
-- claim_delivery: matrice di autorizzazione
-- ===========================================================================
reset role;
set local role anon;
select throws_ok(format('select public.claim_delivery(%L)', test_h.oid(1)), '42501', 'permission denied for function claim_delivery', 'anon: claim_delivery negato');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok(format('select public.claim_delivery(%L)', test_h.oid(1)), 'P0001', 'not_authenticated', 'senza sessione -> not_authenticated');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok(format('select public.claim_delivery(%L)', test_h.oid(1)), 'P0001', 'forbidden', 'cliente (anche dell''ordine) -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok(format('select public.claim_delivery(%L)', test_h.oid(1)), 'P0001', 'forbidden', 'staff della sede -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok(format('select public.claim_delivery(%L)', test_h.oid(1)), 'P0001', 'forbidden', 'admin -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a4';
select throws_ok(format('select public.claim_delivery(%L)', test_h.oid(1)), 'P0001', 'not_in_shift', 'rider fuori turno -> not_in_shift');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a3';
select throws_ok(format('select public.claim_delivery(%L)', test_h.oid(1)), 'P0001', 'forbidden', 'rider di Lecce su ordine di Lequile -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok($$select public.claim_delivery('00000000-0000-0000-0000-00000000ffff')$$, 'P0001', 'order_not_found', 'ordine inesistente -> order_not_found');
select throws_ok($$select public.claim_delivery(null)$$, 'P0001', 'order_not_found', 'ordine null -> order_not_found');
select throws_ok(format('select public.claim_delivery(%L)', test_h.oid(15)), 'P0001', 'forbidden', 'r1 su ordine di Lecce -> forbidden');
select throws_ok(format('select public.claim_delivery(%L)', test_h.oid(3)), 'P0001', 'invalid_transition', 'asporto pronto -> invalid_transition');
select throws_ok(format('select public.claim_delivery(%L)', test_h.oid(4)), 'P0001', 'invalid_transition', 'consegna in preparazione -> invalid_transition');
select is(test_h.rs(1) || '#' || test_h.rs(3) || '#' || test_h.rs(4) || '#' || test_h.rs(15),
  'pronto|-|-|-|-|-#pronto|-|-|-|-|-#in_preparazione|-|-|-|-|-#pronto|-|-|-|-|-', 'nessun ordine modificato dai tentativi respinti');
select is(test_h.n_events(), 0::bigint, 'nessun evento rider dai tentativi respinti');

-- r1 prende l'ordine 1
create temp table outbox_before on commit drop as select test_h.n_outbox() as n;
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(1)), 'r1 prende l''ordine 1');
select is(test_h.rs(1), 'in_consegna|a1|true|true|-|-', 'ordine 1: in_consegna, rider r1, turno aperto di r1, claim adesso');
select is(test_h.ob(1), array['order_status:in_consegna:customer:c1'], 'claim: una sola notifica order_status (in_consegna) al cliente');
select is(test_h.n_outbox() - (select n from outbox_before), 1::bigint, 'claim: nessun''altra riga in coda');
select is(test_h.ev(1), array['claim:a1:a1:true'], 'claim: evento rider (rider r1, autore r1, adesso)');
reset role;
select is((select 'For Update' = any(r.modes) from pgrowlocks('public.orders') r join public.orders o on o.ctid = r.locked_row where o.id = test_h.oid(1)), true,
  'claim_delivery blocca la riga dell''ordine con SELECT ... FOR UPDATE');
select is((select 'For Share' = any(r.modes) from pgrowlocks('public.rider_shifts') r join public.rider_shifts s on s.ctid = r.locked_row
            where s.id = test_h.open_shift('00000000-0000-0000-0001-0000000000a1')), true,
  'claim_delivery blocca il turno del rider in FOR SHARE (end_shift concorrente aspetta)');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select throws_ok(format('select public.claim_delivery(%L)', test_h.oid(1)), 'P0001', 'already_claimed', 'r2 sullo stesso ordine -> already_claimed');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok(format('select public.claim_delivery(%L)', test_h.oid(1)), 'P0001', 'already_claimed', 'r1 di nuovo sullo stesso ordine -> already_claimed');
select is(test_h.ev(1), array['claim:a1:a1:true'], 'nessun evento in più dai tentativi respinti');

-- Dopo la presa: dati per portarla SOLO dei propri ordini, da my_deliveries (0024: niente più
-- lettura diretta di orders/order_items, quindi niente email né nota per la cucina)
select is((select array_agg(d.id) from public.my_deliveries() d), array[test_h.oid(1)], 'r1: my_deliveries ha solo l''ordine assegnato');
select is((select d.phone || '|' || d.address || '|' || d.address_notes from public.my_deliveries() d where d.id = test_h.oid(1)),
  '333 1234567|Via Roma 1, Lequile|Scala B, citofono Rossi', 'r1: telefono, indirizzo e note dell''ordine assegnato');
select is((select jsonb_array_length(d.items) from public.my_deliveries() d where d.id = test_h.oid(1)), 2, 'r1: le righe dell''ordine assegnato');
select is((select count(*) from public.orders), 0::bigint, 'r1: dal 0024 nessuna lettura diretta, nemmeno dell''ordine assegnato');
select is((select count(*) from public.order_items), 0::bigint, 'r1: dal 0024 nessuna riga leggibile direttamente');
select is((select count(*) from public.rider_events), 0::bigint, 'r1 non legge rider_events (solo staff/admin)');
select throws_ok(format('update public.orders set status = ''completato'' where id = %L', test_h.oid(1)), '42501', 'permission denied for table orders', 'r1: UPDATE diretto su orders negato');
select throws_ok(format('insert into public.rider_events (order_id, kind) values (%L, ''claim'')', test_h.oid(1)), '42501', 'permission denied for table rider_events', 'r1: INSERT su rider_events negato');
select is((select array_agg(d.id) from public.available_deliveries() d), array[test_h.oid(2), test_h.oid(11), test_h.oid(12), test_h.oid(13), test_h.oid(14)],
  'l''ordine preso sparisce dall''elenco');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select is((select count(*) from public.orders), 0::bigint, 'r2 non legge l''ordine preso da r1');
select is((select count(*) from public.order_items), 0::bigint, 'r2 non legge le righe dell''ordine di r1');
-- rider_events: staff della sede e admin sì; staff altra sede, cliente no
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is((select count(*) from public.rider_events where order_id = test_h.oid(1)), 1::bigint, 'staff Lequile legge l''evento');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is((select count(*) from public.rider_events where order_id = test_h.oid(1)), 1::bigint, 'admin legge l''evento');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select is((select count(*) from public.rider_events), 0::bigint, 'staff Lecce non legge eventi di Lequile');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is((select count(*) from public.rider_events), 0::bigint, 'il cliente non legge rider_events');
select is((select rider_id from public.orders where id = test_h.oid(1)), '00000000-0000-0000-0001-0000000000a1'::uuid, 'il cliente vede che l''ordine ha un rider');
reset role;
set local role anon;
select throws_ok($$select count(*) from public.rider_events$$, '42501', 'permission denied for table rider_events', 'anon: SELECT su rider_events negata');
reset role;

-- turno con consegna in corso: né end_shift né close_shift
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok($$select public.end_shift()$$, 'P0001', 'delivery_in_progress', 'r1 con consegna in corso: end_shift -> delivery_in_progress');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok($$select public.close_shift('00000000-0000-0000-0001-0000000000a1')$$, 'P0001', 'delivery_in_progress', 'staff: close_shift di r1 -> delivery_in_progress');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok($$select public.close_shift('00000000-0000-0000-0001-0000000000a1')$$, 'P0001', 'delivery_in_progress', 'admin: close_shift di r1 -> delivery_in_progress');
select isnt(test_h.open_shift('00000000-0000-0000-0001-0000000000a1'), null::uuid, 'il turno di r1 resta aperto');

-- ===========================================================================
-- release_delivery
-- ===========================================================================
reset role;
set local role anon;
select throws_ok(format('select public.release_delivery(%L)', test_h.oid(1)), '42501', 'permission denied for function release_delivery', 'anon: release_delivery negato');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok(format('select public.release_delivery(%L)', test_h.oid(1)), 'P0001', 'not_authenticated', 'senza sessione -> not_authenticated');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok(format('select public.release_delivery(%L)', test_h.oid(1)), 'P0001', 'forbidden', 'cliente dell''ordine -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select throws_ok(format('select public.release_delivery(%L)', test_h.oid(1)), 'P0001', 'forbidden', 'un altro rider -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select throws_ok(format('select public.release_delivery(%L)', test_h.oid(1)), 'P0001', 'forbidden', 'staff di un''altra sede -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok($$select public.release_delivery('00000000-0000-0000-0000-00000000ffff')$$, 'P0001', 'order_not_found', 'ordine inesistente -> order_not_found');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok(format('select public.release_delivery(%L)', test_h.oid(2)), 'P0001', 'invalid_transition', 'staff: ordine pronto senza rider -> invalid_transition');
select is(test_h.rs(1), 'in_consegna|a1|true|true|-|-', 'ordine 1 invariato dopo i tentativi respinti');

create temp table outbox_before_rel on commit drop as select test_h.n_outbox() as n;
reset role;
update public.orders set near_notified_at = now() where id = test_h.oid(1); -- FIXTURE: avviso "rider vicino" già dato
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.release_delivery(%L)', test_h.oid(1)), 'r1 rilascia la propria consegna');
select is(test_h.rs(1), 'pronto|-|-|-|-|-', 'ordine 1 di nuovo pronto, senza rider, turno e orario di presa');
select is((test_h.o(1)).near_notified_at, null::timestamptz, 'rilascio: near_notified_at azzerato (il prossimo rider riavvisa)');
select is(test_h.n_outbox() - (select n from outbox_before_rel), 0::bigint, 'rilascio: nessuna notifica al cliente');
select is(test_h.ev(1), array['claim:a1:a1:true', 'release:a1:a1:true'], 'rilascio: evento release (rider r1, autore r1)');
select is((select count(*) from public.my_deliveries()), 0::bigint, 'r1 dopo il rilascio non vede più l''ordine');
select throws_ok(format('select public.release_delivery(%L)', test_h.oid(1)), 'P0001', 'forbidden', 'r1: secondo rilascio (non è più suo) -> forbidden');
select is((select array_agg(d.id) from public.available_deliveries() d),
  array[test_h.oid(2), test_h.oid(11), test_h.oid(1), test_h.oid(12), test_h.oid(13), test_h.oid(14)], 'l''ordine rilasciato torna nell''elenco');
select lives_ok($$select public.end_shift()$$, 'r1 senza consegne in corso chiude il turno');
select throws_ok(format('select public.claim_delivery(%L)', test_h.oid(1)), 'P0001', 'not_in_shift', 'r1 fuori turno: claim -> not_in_shift');
select throws_ok($$select * from public.available_deliveries()$$, 'P0001', 'not_in_shift', 'r1 fuori turno: elenco -> not_in_shift');
select lives_ok($$select public.start_shift()$$, 'r1 riapre il turno');

-- lo staff della sede e l'admin rilasciano consegne di un rider
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(11)), 'r2 prende l''ordine 11');
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(12)), 'r2 prende anche l''ordine 12');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.release_delivery(%L)', test_h.oid(11)), 'staff Lequile rilascia la consegna di r2');
select is(test_h.ev(11), array['claim:a2:a2:true', 'release:a2:e1:true'], 'evento release con rider r2 e autore lo staff');
select throws_ok(format('select public.release_delivery(%L)', test_h.oid(11)), 'P0001', 'invalid_transition', 'secondo rilascio dello staff -> invalid_transition');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok(format('select public.release_delivery(%L)', test_h.oid(12)), 'l''admin rilascia la consegna di r2');
select is(test_h.ev(12), array['claim:a2:a2:true', 'release:a2:ad:true'], 'evento release con autore l''admin');
select is(test_h.rs(11) || '#' || test_h.rs(12), 'pronto|-|-|-|-|-#pronto|-|-|-|-|-', 'ordini 11 e 12 di nuovo pronti');
-- consegna messa in_consegna dallo staff senza rider (clic sbagliato nel pannello): nessun rider
-- può prenderla né rilasciarla; staff della sede e admin possono riportarla a 'pronto'
reset role;
update public.orders set status = 'in_consegna' where id = test_h.oid(14); -- FIXTURE: percorso staff senza rider
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok(format('select public.claim_delivery(%L)', test_h.oid(14)), 'P0001', 'invalid_transition', 'in_consegna senza rider: claim -> invalid_transition');
select throws_ok(format('select public.release_delivery(%L)', test_h.oid(14)), 'P0001', 'forbidden', 'in_consegna senza rider: un rider non può rilasciarla');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select throws_ok(format('select public.release_delivery(%L)', test_h.oid(14)), 'P0001', 'forbidden', 'in_consegna senza rider: staff di un''altra sede -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.release_delivery(%L)', test_h.oid(14)), 'in_consegna senza rider: lo staff della sede la riporta a pronto');
select is(test_h.rs(14) || '#' || array_to_string(test_h.ev(14), ','), 'pronto|-|-|-|-|-#release:-:e1:true', 'ordine 14 di nuovo pronto; evento release senza rider, autore lo staff');
reset role;
update public.orders set status = 'in_consegna' where id = test_h.oid(14); -- FIXTURE: di nuovo in consegna senza rider
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok(format('select public.release_delivery(%L)', test_h.oid(14)), 'in_consegna senza rider: anche l''admin la riporta a pronto');
select is(test_h.st(14), 'pronto', 'ordine 14 pronto');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';

-- ===========================================================================
-- complete_delivery
-- ===========================================================================
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(1)), 'r1 riprende l''ordine 1');
reset role;
set local role anon;
select throws_ok(format('select public.complete_delivery(%L, ''cash'')', test_h.oid(1)), '42501', 'permission denied for function complete_delivery', 'anon: complete_delivery negato');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok(format('select public.complete_delivery(%L, ''cash'')', test_h.oid(1)), 'P0001', 'not_authenticated', 'senza sessione -> not_authenticated');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok(format('select public.complete_delivery(%L, ''cash'')', test_h.oid(1)), 'P0001', 'forbidden', 'cliente dell''ordine -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok(format('select public.complete_delivery(%L, ''cash'')', test_h.oid(1)), 'P0001', 'forbidden', 'staff della sede -> forbidden (usa set_order_status)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok(format('select public.complete_delivery(%L, ''cash'')', test_h.oid(1)), 'P0001', 'forbidden', 'admin -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select throws_ok(format('select public.complete_delivery(%L, ''cash'')', test_h.oid(1)), 'P0001', 'forbidden', 'un altro rider -> forbidden');
select throws_ok(format('select public.complete_delivery(%L, ''cash'')', test_h.oid(2)), 'P0001', 'forbidden', 'rider su consegna libera (non sua) -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok($$select public.complete_delivery('00000000-0000-0000-0000-00000000ffff', 'cash')$$, 'P0001', 'order_not_found', 'ordine inesistente -> order_not_found');
select throws_ok(format('select public.complete_delivery(%L, ''card'')', test_h.oid(1)), 'P0001', 'invalid_payment', 'paid_with card -> invalid_payment');
select throws_ok(format('select public.complete_delivery(%L, ''CASH'')', test_h.oid(1)), 'P0001', 'invalid_payment', 'paid_with CASH (maiuscolo) -> invalid_payment');
select throws_ok(format('select public.complete_delivery(%L, null)', test_h.oid(1)), 'P0001', 'invalid_payment', 'paid_with null -> invalid_payment');
select throws_ok(format('select public.complete_delivery(%L, '''')', test_h.oid(1)), 'P0001', 'invalid_payment', 'paid_with vuoto -> invalid_payment');
select is(test_h.rs(1), 'in_consegna|a1|true|true|-|-', 'ordine 1 invariato dopo i tentativi respinti');
select is(test_h.points(1), 0, 'nessun punto prima del completamento');

select lives_ok(format('select public.complete_delivery(%L, ''cash'')', test_h.oid(1)), 'r1 consegna l''ordine 1 pagato in contanti');
select is(test_h.rs(1), 'completato|a1|true|true|true|cash', 'ordine 1: completato, rider e turno conservati, consegnato adesso, contanti');
-- stessi effetti del percorso esistente: punti (floor(8.50 x 1) = 8, consegna esclusa) e notifica
select is(test_h.points(1), 8, 'punti accreditati come con set_order_status: floor(8.50) = 8');
select is(test_h.ob(1), array['order_status:completato:customer:c1', 'order_status:in_consegna:customer:c1', 'order_status:in_consegna:customer:c1'],
  'notifiche: due presa in carico (claim, riclaim) e un completato; nessuna per il rilascio');
select is(test_h.ev(1), array['claim:a1:a1:true', 'claim:a1:a1:true', 'complete:a1:a1:true', 'release:a1:a1:true'], 'eventi: claim, release, claim, complete');
select throws_ok(format('select public.complete_delivery(%L, ''cash'')', test_h.oid(1)), 'P0001', 'invalid_transition', 'secondo completamento -> invalid_transition');
select throws_ok(format('select public.release_delivery(%L)', test_h.oid(1)), 'P0001', 'invalid_transition', 'rilascio di una consegna completata -> invalid_transition');
select is(test_h.points(1), 8, 'nessun accredito doppio');
select is((select count(*) from public.my_deliveries() d where d.id = test_h.oid(1)), 1::bigint, 'r1 vede ancora la consegna appena completata (finestra di 12 ore)');
select lives_ok($$select public.end_shift()$$, 'r1 a consegna completata può chiudere il turno');
select lives_ok($$select public.start_shift()$$, 'r1 riapre il turno');

-- POS
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(13)), 'r1 prende l''ordine 13');
select lives_ok(format('select public.complete_delivery(%L, ''pos'')', test_h.oid(13)), 'r1 consegna l''ordine 13 pagato con POS');
select is(test_h.rs(13), 'completato|a1|true|true|true|pos', 'ordine 13: completato con POS');
select is(test_h.points(13), 8, 'ordine 13: 8 punti al cliente c2');

-- annullo dello staff durante la consegna: il rider non può più completare né rilasciare
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(12)), 'r1 prende l''ordine 12');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.cancel_order(%L)', test_h.oid(12)), 'lo staff annulla l''ordine 12 in consegna');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok(format('select public.complete_delivery(%L, ''cash'')', test_h.oid(12)), 'P0001', 'invalid_transition', 'ordine annullato: complete -> invalid_transition');
select throws_ok(format('select public.release_delivery(%L)', test_h.oid(12)), 'P0001', 'invalid_transition', 'ordine annullato: release -> invalid_transition');
select is(test_h.points(12), 0, 'ordine annullato: nessun punto');
select is(test_h.ev(12), array['cancel:a1:e1:true', 'claim:a1:a1:true', 'claim:a2:a2:true', 'release:a2:ad:true'],
  'annullo dello staff durante la consegna: evento cancel con rider r1 e autore lo staff');
select is(test_h.rs(12), 'annullato|a1|true|true|-|-', 'ordine annullato: il rider resta sull''ordine (vede l''annullo)');
select lives_ok($$select public.end_shift()$$, 'consegna annullata: r1 può chiudere il turno');

-- annullo (set_order_status 'annullato') di una consegna senza rider: nessun evento
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.set_order_status(%L, ''annullato'')', test_h.oid(11)), 'lo staff annulla l''ordine 11 (pronto, senza rider)');
select is(test_h.ev(11), array['claim:a2:a2:true', 'release:a2:e1:true'], 'annullo senza rider: nessun evento cancel');

-- percorso staff: set_order_status completato su consegna presa da un rider: delivered_at ed
-- evento 'complete' con l'autore; paid_with resta null ("non indicato")
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(2)), 'r2 prende l''ordine 2');
create temp table outbox_before_staff on commit drop as select test_h.n_outbox() as n;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.set_order_status(%L, ''completato'')', test_h.oid(2)), 'lo staff completa dal pannello la consegna di r2');
select is(test_h.rs(2), 'completato|a2|true|true|true|-', 'percorso staff: consegnato adesso, paid_with non indicato');
select is(test_h.ev(2), array['claim:a2:a2:true', 'complete:a2:e1:true'], 'percorso staff: evento complete con rider r2 e autore lo staff');
select is(test_h.points(2), 8, 'percorso staff: punti accreditati come prima');
select is(test_h.n_outbox() - (select n from outbox_before_staff), 1::bigint, 'percorso staff: una sola notifica, come prima');
-- asporto completato dallo staff: nessun evento, nessun delivered_at
select lives_ok(format('select public.set_order_status(%L, ''completato'')', test_h.oid(3)), 'lo staff completa l''asporto 3');
select is(test_h.rs(3) || '#' || cardinality(test_h.ev(3)), 'completato|-|-|-|-|-#0', 'asporto: nessun delivered_at, nessun evento');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select throws_ok(format('select public.complete_delivery(%L, ''pos'')', test_h.oid(2)), 'P0001', 'invalid_transition', 'già completato dallo staff: complete -> invalid_transition');

-- ===========================================================================
-- Privacy: il rider legge i dati completi solo della consegna in corso e per 12 ore dalla presa
-- ===========================================================================
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok($$select public.start_shift()$$, 'r1 riapre il turno');
reset role;
-- ordine 15 (Lecce) spostato a Lequile come fixture, poi preso da r1
update public.orders set location_id = '00000000-0000-0000-0002-000000000001' where id = test_h.oid(15);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(15)), 'r1 prende l''ordine 15');
select is((select array_agg(d.id order by d.id) from public.my_deliveries() d),
  (select array_agg(x order by x) from unnest(array[test_h.oid(1), test_h.oid(12), test_h.oid(13), test_h.oid(15)]) x),
  'r1 vede: in corso (15), completate (1, 13) e annullata (12) prese da meno di 12 ore');
reset role;
-- FIXTURE: le prese di r1 risalgono a 13 ore fa (completate, annullata e quella in corso)
update public.orders set rider_claimed_at = now() - interval '13 hours'
 where rider_id = '00000000-0000-0000-0001-0000000000a1';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is((select array_agg(d.id) from public.my_deliveries() d), array[test_h.oid(15)], 'dopo 12 ore: r1 vede solo la consegna ancora in corso');
select is((select count(*) from public.orders), 0::bigint, 'dopo 12 ore: nessuna lettura diretta');
reset role;
update public.orders set rider_claimed_at = now() - interval '11 hours 59 minutes' where id = test_h.oid(1); -- FIXTURE: dentro la finestra
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is((select count(*) from public.my_deliveries() d where d.id = test_h.oid(1)), 1::bigint, 'presa 11h59m fa: ancora visibile');
-- ruolo perso: le consegne fuori finestra restano illeggibili; quella in corso resta leggibile
-- (un rider retrocesso a metà consegna deve poterla concludere)
reset role;
update public.profiles set role = 'customer' where id = '00000000-0000-0000-0001-0000000000a1';
update public.orders set rider_claimed_at = now() - interval '13 hours' where id = test_h.oid(1);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is((select array_agg(d.id) from public.my_deliveries() d), array[test_h.oid(15)], 'rider retrocesso: vede solo la consegna in corso');
select lives_ok(format('select public.complete_delivery(%L, ''cash'')', test_h.oid(15)), 'rider retrocesso: può concludere la consegna in corso');
select is((select count(*) from public.my_deliveries()), 0::bigint, 'rider retrocesso, consegna conclusa (presa 13 ore fa): nessuna consegna visibile');
select is((select count(*) from public.orders) + (select count(*) from public.order_items), 0::bigint, 'rider retrocesso: nessuna lettura diretta');
reset role;

-- ===========================================================================
-- Account del rider cancellato: turno chiuso in automatico, consegna rilasciabile dallo staff
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a4';
select lives_ok($$select public.start_shift()$$, 'r4 apre il turno');
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(14)), 'r4 prende l''ordine 14');
reset role;
create temp table r4_shift on commit drop as select test_h.open_shift('00000000-0000-0000-0001-0000000000a4') as id;
delete from auth.users where id = '00000000-0000-0000-0001-0000000000a4';
select is((select coalesce(rider_id::text, 'null') || '|' || (ended_at = now()) from public.rider_shifts where id = (select id from r4_shift)),
  'null|true', 'account cancellato: il turno aperto resta (senza rider) ma viene chiuso adesso');
select is(test_h.rs(14), 'in_consegna|-|-|true|-|-', 'account cancellato: consegna in corso senza rider');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select is((select count(*) from public.orders where id = test_h.oid(14)), 0::bigint,
  'un altro rider non legge la consegna in corso rimasta senza rider');
select is((select count(*) from public.order_items where order_id = test_h.oid(14)), 0::bigint,
  'un altro rider non legge le righe della consegna rimasta senza rider');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.release_delivery(%L)', test_h.oid(14)), 'lo staff rilascia la consegna del rider cancellato');
select is(test_h.st(14), 'pronto', 'consegna di nuovo pronta per un altro rider');
reset role;

select * from finish();
rollback;
