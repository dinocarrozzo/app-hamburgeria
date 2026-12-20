begin;
create extension if not exists pgtap;
select plan(206);

-- ===========================================================================
-- Posizione del rider in tempo reale (0013): rider_locations, push_location, avviso "rider
-- vicino", RLS, cancellazione all'uscita da 'in_consegna', pulizia, cron, realtime.
-- Fixture (superutente). Prefissi UUID: 0001 utenti, 0002 sedi, 0003 prodotti, 0007 categorie,
-- 0009 chiavi di idempotenza (= numero dell'ordine di test).
-- c1 ("Mario Rossi"), c2 clienti; r1, r2 rider di Lequile; r3 rider di Lecce; e1 staff Lequile;
-- e2 staff Lecce; ad admin. now() è fisso nella transazione: il limite dei 3 secondi si prova
-- spostando recorded_at all'indietro come fixture.
-- Destinazione degli ordini con coordinate: (40.3051, 18.1342). 1 grado di latitudine =
-- 6371000 x pi/180 = 111194.93 m, quindi +0.00269 gradi = 299.11 m e +0.0027 gradi = 300.23 m.
-- ===========================================================================
insert into public.locations (id, name, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes) values
  ('00000000-0000-0000-0002-000000000001', 'Lequile', '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true, true, 2.00, 30),
  ('00000000-0000-0000-0002-000000000002', 'Lecce',   '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true, true, 1.00, 30);
insert into public.categories (id, name) values ('00000000-0000-0000-0007-000000000001', 'Contorni');
insert into public.products (id, category_id, name, base_price) values
  ('00000000-0000-0000-0003-000000000001', '00000000-0000-0000-0007-000000000001', 'Patatine', 3.00);
insert into public.location_products (location_id, product_id) values
  ('00000000-0000-0000-0002-000000000001', '00000000-0000-0000-0003-000000000001'),
  ('00000000-0000-0000-0002-000000000002', '00000000-0000-0000-0003-000000000001');

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0001-0000000000c1', 'c1@x.it', '{"full_name":"Mario Rossi"}'),
  ('00000000-0000-0000-0001-0000000000c2', 'c2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a1', 'r1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a2', 'r2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a3', 'r3@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000e1', 'e1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000e2', 'e2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000ad', 'ad@x.it', '{}');
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000001'
 where id in ('00000000-0000-0000-0001-0000000000a1', '00000000-0000-0000-0001-0000000000a2');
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
-- ordine n (consegna) come utente corrente, poi 'pronto' come fixture; coordinate facoltative
create function test_h.ready(p_id uuid) returns uuid language sql security definer as
$$ update public.orders set status = 'pronto', promised_time = now() + interval '30 minutes' where id = p_id returning id $$;
create function test_h.po(n int, p_lat double precision default null, p_lng double precision default null,
  p_loc uuid default '00000000-0000-0000-0002-000000000001') returns uuid
language sql as $$
  select test_h.ready(public.place_order(
    p_idempotency_key => test_h.k(n), p_location_id => p_loc, p_type => 'delivery',
    p_time_mode => 'asap', p_requested_time => null, p_phone => '333 1234567', p_email => null,
    p_address => 'Via Roma 1, Lequile', p_note => 'Suonare due volte',
    p_items => jsonb_build_array(jsonb_build_object('product_id', '00000000-0000-0000-0003-000000000001', 'quantity', 1)),
    p_customer_name => null, p_address_notes => 'Scala B', p_dest_lat => p_lat, p_dest_lng => p_lng))
$$;
create function test_h.oid(n int) returns uuid language sql stable security definer as
$$ select id from public.orders where idempotency_key = test_h.k(n) $$;
create function test_h.st(n int) returns text language sql stable security definer as
$$ select status::text from public.orders where idempotency_key = test_h.k(n) $$;
-- posizione dell'ordine n come 'lat|lng|accuracy|heading|speed|rider(ultime 2 cifre)|secondi fa'
create function test_h.loc(n int) returns text language sql stable security definer as $$
  select l.lat || '|' || l.lng || '|' || coalesce(l.accuracy_m::text, '-') || '|' || coalesce(l.heading::text, '-') || '|'
      || coalesce(l.speed_mps::text, '-') || '|' || right(l.rider_id::text, 2) || '|' || trim_scale(extract(epoch from now() - l.recorded_at))
    from public.rider_locations l where l.order_id = test_h.oid(n)
$$;
create function test_h.nloc() returns bigint language sql stable security definer as $$ select count(*) from public.rider_locations $$;
create function test_h.has_loc(n int) returns boolean language sql stable security definer as
$$ select exists (select 1 from public.rider_locations where order_id = test_h.oid(n)) $$;
-- FIXTURE: l'ultima posizione dell'ordine n risale a p_sec secondi fa
create function test_h.age(n int, p_sec numeric) returns void language sql security definer as
$$ update public.rider_locations set recorded_at = now() - make_interval(secs => p_sec) where order_id = test_h.oid(n) $$;
-- righe rider_near dell'ordine n come 'app:cliente(ultime 2 cifre):payload'
create function test_h.near(n int) returns text[] language sql stable security definer as $$
  select coalesce(array_agg(app || ':' || right(user_id::text, 2) || ':' || payload::text order by created_at), '{}')
    from public.notifications_outbox where kind = 'rider_near' and payload ->> 'order_id' = test_h.oid(n)::text
$$;
create function test_h.n_near() returns bigint language sql stable security definer as
$$ select count(*) from public.notifications_outbox where kind = 'rider_near' $$;
create function test_h.near_at(n int) returns text language sql stable security definer as
$$ select coalesce((near_notified_at = now())::text, 'null') from public.orders where idempotency_key = test_h.k(n) $$;
grant execute on all functions in schema test_h to authenticated, anon;

-- ===========================================================================
-- Catalogo
-- ===========================================================================
select has_table('public', 'rider_locations', 'tabella rider_locations');
select columns_are('public', 'rider_locations',
  array['order_id', 'rider_id', 'lat', 'lng', 'accuracy_m', 'heading', 'speed_mps', 'recorded_at'], 'rider_locations: colonne esatte');
select col_type_is('public', 'rider_locations', c, t, 'rider_locations.' || c || ' è ' || t)
  from (values ('order_id', 'uuid'), ('rider_id', 'uuid'), ('lat', 'double precision'), ('lng', 'double precision'),
               ('accuracy_m', 'real'), ('heading', 'real'), ('speed_mps', 'real'), ('recorded_at', 'timestamp with time zone')) v(c, t);
select col_not_null('public', 'rider_locations', c, 'rider_locations.' || c || ' not null')
  from unnest(array['rider_id', 'lat', 'lng', 'recorded_at']) c;
select col_is_pk('public', 'rider_locations', 'order_id', 'una sola riga per ordine (order_id chiave primaria)');
select fk_ok('public', 'rider_locations', 'order_id', 'public', 'orders', 'id', 'rider_locations.order_id -> orders');
select fk_ok('public', 'rider_locations', 'rider_id', 'auth', 'users', 'id', 'rider_locations.rider_id -> auth.users');
select is((select confdeltype::text from pg_constraint where conrelid = 'public.rider_locations'::regclass and contype = 'f' and conkey = array[
            (select attnum from pg_attribute where attrelid = 'public.rider_locations'::regclass and attname = c)]), 'c', 'rider_locations.' || c || ': on delete cascade')
  from unnest(array['order_id', 'rider_id']) c;
select is((select relrowsecurity from pg_class where oid = 'public.rider_locations'::regclass), true, 'RLS abilitata su rider_locations');
select ok(has_table_privilege('authenticated', 'public.rider_locations', 'select')
      and not has_table_privilege('authenticated', 'public.rider_locations', 'insert,update,delete,truncate,references,trigger'),
  'authenticated: solo SELECT su rider_locations');
select ok(not has_table_privilege('anon', 'public.rider_locations', 'select,insert,update,delete,truncate,references,trigger'), 'anon senza privilegi su rider_locations');
select ok(not has_table_privilege('service_role', 'public.rider_locations', 'select,insert,update,delete,truncate,references,trigger'), 'service_role senza privilegi su rider_locations');
select is((select array_agg(policyname::text || ':' || cmd order by policyname) from pg_policies where schemaname = 'public' and tablename = 'rider_locations'),
  array['rider_locations_select:SELECT'], 'una sola policy, di lettura');

select is((select pg_get_function_identity_arguments('public.push_location(uuid,double precision,double precision,real,real,real)'::regprocedure)),
  'p_order_id uuid, p_lat double precision, p_lng double precision, p_accuracy_m real, p_heading real, p_speed_mps real', 'push_location: firma');
select is((select pronargdefaults::int from pg_proc where oid = 'public.push_location(uuid,double precision,double precision,real,real,real)'::regprocedure), 3,
  'push_location: accuracy, heading e speed con default');
select is((select prorettype::regtype::text from pg_proc where oid = 'public.push_location(uuid,double precision,double precision,real,real,real)'::regprocedure), 'void',
  'push_location restituisce void');
select ok((select prosecdef and 'search_path=""' = any(proconfig) from pg_proc where oid = f::regprocedure), f || ': security definer e search_path vuoto')
  from unnest(array['public.push_location(uuid,double precision,double precision,real,real,real)', 'public.clear_rider_location()',
                    'public.cleanup_rider_locations()', 'public.schedule_rider_location_jobs()', 'public.schedule_rider_location_jobs_cron()']) f;
select ok((select 'search_path=""' = any(proconfig) from pg_proc where oid = f::regprocedure), f || ': search_path vuoto')
  from unnest(array['public.haversine_m(double precision,double precision,double precision,double precision)',
                    'public.add_rider_locations_to_realtime_publication()']) f;
select is((select proacl::text from pg_proc where oid = 'public.push_location(uuid,double precision,double precision,real,real,real)'::regprocedure),
  '{postgres=X/postgres,authenticated=X/postgres}', 'push_location: EXECUTE solo a authenticated');
select is((select proacl::text from pg_proc where oid = f::regprocedure), '{postgres=X/postgres}', f || ': interna, nessun client la esegue')
  from unnest(array['public.haversine_m(double precision,double precision,double precision,double precision)', 'public.clear_rider_location()',
                    'public.cleanup_rider_locations()', 'public.schedule_rider_location_jobs()', 'public.schedule_rider_location_jobs_cron()',
                    'public.add_rider_locations_to_realtime_publication()']) f;
select ok((select prosrc ~* 'from\s+public\.orders\s+o\s+where\s+o\.id\s*=\s*p_order_id\s+for\s+no\s+key\s+update'
             from pg_proc where oid = 'public.push_location(uuid,double precision,double precision,real,real,real)'::regprocedure),
  'push_location: SELECT ... FOR NO KEY UPDATE della riga dell''ordine (sorgente; le corse reali sono in e2e-sql.sh)');
select ok((select prosrc !~* 'for\s+update' from pg_proc where oid = 'public.push_location(uuid,double precision,double precision,real,real,real)'::regprocedure),
  'push_location: nessun FOR UPDATE (non blocca i FOR KEY SHARE delle chiavi esterne)');
select is((select tgenabled::text || ':' || (pg_get_triggerdef(t.oid) ~ 'AFTER UPDATE OF status, rider_id ON public.orders FOR EACH ROW')::text
             from pg_trigger t where tgrelid = 'public.orders'::regclass and tgname = 'orders_clear_rider_location'), 'O:true',
  'trigger orders_clear_rider_location (after update of status, rider_id, per riga) attivo');

-- distanza (haversine, raggio 6371000 m), valori calcolati a mano
select is(round(public.haversine_m(40.3051, 18.1342, 40.3051, 18.1342)::numeric, 3), 0.000, 'haversine: stesso punto = 0 m');
select is(round(public.haversine_m(40.3051, 18.1342, 40.30779, 18.1342)::numeric, 2), 299.11, 'haversine: +0.00269 gradi di latitudine = 299.11 m');
select is(round(public.haversine_m(40.3051, 18.1342, 40.3078, 18.1342)::numeric, 2), 300.23, 'haversine: +0.0027 gradi di latitudine = 300.23 m');
-- 1 grado di longitudine all'equatore = 111194.93 m; antipodi = pi x R = 20015086.80 m
select is(round(public.haversine_m(0, 0, 0, 1)::numeric, 2), 111194.93, 'haversine: 1 grado di longitudine all''equatore');
select is(round(public.haversine_m(0, 0, 0, 180)::numeric, 2), 20015086.80, 'haversine: antipodi (nessun errore di dominio)');
-- antipodi in cui l'arrotondamento porta il termine interno a 1.0000000000000002 (sqrt lo riporta
-- a 1: least(1, …) resta una guardia, non raggiungibile in pratica)
select is(round(public.haversine_m(69.51232454868148, 86.5812282599507, -69.51232454868148, -93.4187717400493)::numeric, 2), 20015086.80,
  'haversine: antipodi con termine interno arrotondato oltre 1: nessun errore');

-- vincoli della tabella (superutente)
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select lives_ok($$select test_h.po(90)$$, 'ordine 90 per le prove dei vincoli');
reset role;
select throws_ok(format('insert into public.rider_locations (order_id, rider_id, lat, lng) values (%L, %L, %s, %s)', test_h.oid(90), '00000000-0000-0000-0001-0000000000a1', v.lat, v.lng),
  '23514', null, 'vincolo: coordinate ' || v.lat || ',' || v.lng || ' respinte')
  from (values ('91', '18'), ('40', '-180.5'), ('''NaN''', '18'), ('40', '''Infinity''')) v(lat, lng);
select throws_ok(format('insert into public.rider_locations (order_id, rider_id, lat, lng, %s) values (%L, %L, 40, 18, %s)', v.c, test_h.oid(90), '00000000-0000-0000-0001-0000000000a1', v.x),
  '23514', null, 'vincolo: ' || v.c || ' = ' || v.x || ' respinto')
  from (values ('accuracy_m', '-1'), ('accuracy_m', '''NaN'''), ('heading', '361'), ('heading', '-0.5'), ('speed_mps', '-1'), ('speed_mps', '101')) v(c, x);
select lives_ok(format('insert into public.rider_locations (order_id, rider_id, lat, lng, accuracy_m, heading, speed_mps) values (%L, %L, -90, 180, 0, 360, 100)',
  test_h.oid(90), '00000000-0000-0000-0001-0000000000a1'), 'vincolo: estremi ammessi (-90, 180, accuratezza 0, direzione 360, velocità 100)');
delete from public.rider_locations;
update public.orders set status = 'completato' where id = test_h.oid(90);

-- ===========================================================================
-- Ordini: 1 (c1, con coordinate), 2 (c2, senza coordinate), 3 (c1, con coordinate), 4 (c2, con
-- coordinate), 5 (c1, Lecce). Turni: r1, r2, r3.
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select lives_ok($$select test_h.po(1, 40.3051, 18.1342), test_h.po(3, 40.3051, 18.1342), test_h.po(5, 40.35, 18.17, '00000000-0000-0000-0002-000000000002')$$,
  'c1: ordini 1, 3 (Lequile, con coordinate) e 5 (Lecce)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select lives_ok($$select test_h.po(2), test_h.po(4, 40.3051, 18.1342)$$, 'c2: ordini 2 (senza coordinate) e 4');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok($$select public.start_shift()$$, 'r1 in turno');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select lives_ok($$select public.start_shift()$$, 'r2 in turno');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a3';
select lives_ok($$select public.start_shift()$$, 'r3 (Lecce) in turno');
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(5)), 'r3 prende l''ordine 5 (Lecce)');

-- ===========================================================================
-- push_location: autorizzazioni e stato
-- ===========================================================================
reset role;
set local role anon;
select throws_ok(format('select public.push_location(%L, 40.3, 18.1)', test_h.oid(1)), '42501', 'permission denied for function push_location', 'anon: push_location negato');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok(format('select public.push_location(%L, 40.3, 18.1)', test_h.oid(1)), 'P0001', 'not_authenticated', 'senza sessione -> not_authenticated');
-- ordine pronto, ancora senza rider: nessuno può inviare posizioni (nessun tracciamento fuori consegna)
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok(format('select public.push_location(%L, 40.3, 18.1)', test_h.oid(1)), 'P0001', 'forbidden', 'r1 su ordine pronto non suo -> forbidden');
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(1)), 'r1 prende l''ordine 1');
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(2)), 'r1 prende l''ordine 2');
select throws_ok($$select public.push_location('00000000-0000-0000-0000-00000000ffff', 40.3, 18.1)$$, 'P0001', 'order_not_found', 'ordine inesistente -> order_not_found');
select throws_ok($$select public.push_location(null, 40.3, 18.1)$$, 'P0001', 'order_not_found', 'ordine null -> order_not_found');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok(format('select public.push_location(%L, 40.3, 18.1)', test_h.oid(1)), 'P0001', 'forbidden', 'il cliente dell''ordine -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok(format('select public.push_location(%L, 40.3, 18.1)', test_h.oid(1)), 'P0001', 'forbidden', 'staff della sede -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok(format('select public.push_location(%L, 40.3, 18.1)', test_h.oid(1)), 'P0001', 'forbidden', 'admin -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select throws_ok(format('select public.push_location(%L, 40.3, 18.1)', test_h.oid(1)), 'P0001', 'forbidden', 'un altro rider in turno -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a3';
select throws_ok(format('select public.push_location(%L, 40.3, 18.1)', test_h.oid(1)), 'P0001', 'forbidden', 'rider di un''altra sede -> forbidden');

-- coordinate non valide: invalid_location (prima di leggere l'ordine, anche se inesistente)
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok(format('select public.push_location(%L, %s, %s, %s, %s, %s)', test_h.oid(1), v.lat, v.lng, v.acc, v.hd, v.sp), 'P0001', 'invalid_location',
  'invalid_location: ' || v.d)
  from (values ('null', '18.1', 'null', 'null', 'null', 'latitudine null'),
               ('40.3', 'null', 'null', 'null', 'null', 'longitudine null'),
               ('90.0001', '18.1', 'null', 'null', 'null', 'latitudine oltre 90'),
               ('-90.0001', '18.1', 'null', 'null', 'null', 'latitudine sotto -90'),
               ('40.3', '180.0001', 'null', 'null', 'null', 'longitudine oltre 180'),
               ('40.3', '-180.0001', 'null', 'null', 'null', 'longitudine sotto -180'),
               ('''NaN''', '18.1', 'null', 'null', 'null', 'latitudine NaN'),
               ('40.3', '''Infinity''', 'null', 'null', 'null', 'longitudine infinita'),
               ('40.3', '18.1', '-1', 'null', 'null', 'accuratezza negativa'),
               ('40.3', '18.1', '''NaN''', 'null', 'null', 'accuratezza NaN'),
               ('40.3', '18.1', '100001', 'null', 'null', 'accuratezza oltre 100 km'),
               ('40.3', '18.1', 'null', '360.5', 'null', 'direzione oltre 360'),
               ('40.3', '18.1', 'null', '-1', 'null', 'direzione negativa'),
               ('40.3', '18.1', 'null', 'null', '-0.1', 'velocità negativa'),
               ('40.3', '18.1', 'null', 'null', '''Infinity''', 'velocità infinita'),
               ('40.3', '18.1', 'null', 'null', '100.5', 'velocità oltre 100 m/s')) v(lat, lng, acc, hd, sp, d);
select throws_ok($$select public.push_location('00000000-0000-0000-0000-00000000ffff', 91, 18)$$, 'P0001', 'invalid_location',
  'coordinate non valide su ordine inesistente -> invalid_location (validazione prima di tutto)');
select is(test_h.nloc(), 0::bigint, 'nessuna posizione salvata dai tentativi respinti');

-- ===========================================================================
-- push_location: salvataggio, limite di frequenza (>= 3 s), una riga per ordine
-- ===========================================================================
select lives_ok(format('select public.push_location(%L, 40.29, 18.13, 12.5, 90, 5.5)', test_h.oid(1)), 'r1: prima posizione dell''ordine 1');
select is(test_h.loc(1), '40.29|18.13|12.5|90|5.5|a1|0', 'posizione salvata con accuratezza, direzione, velocità, rider e ora');
-- con una posizione recente gli altri ricevono comunque forbidden (il controllo senza blocchi
-- del limite di frequenza guarda solo la riga del chiamante)
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select throws_ok(format('select public.push_location(%L, 40.3, 18.1)', test_h.oid(1)), 'P0001', 'forbidden', 'posizione recente: un altro rider -> ancora forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok(format('select public.push_location(%L, 40.3, 18.1)', test_h.oid(1)), 'P0001', 'forbidden', 'posizione recente: il cliente -> ancora forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.push_location(%L, 40.28, 18.12)', test_h.oid(1)), 'seconda posizione subito dopo: nessun errore');
select is(test_h.loc(1), '40.29|18.13|12.5|90|5.5|a1|0', 'seconda posizione dopo 0 s: ignorata');
reset role;
select test_h.age(1, 2.999);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.push_location(%L, 40.28, 18.12)', test_h.oid(1)), 'posizione dopo 2.999 s: nessun errore');
select is(test_h.loc(1), '40.29|18.13|12.5|90|5.5|a1|2.999', 'posizione dopo 2.999 s: ignorata');
reset role;
select test_h.age(1, 3);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.push_location(%L, 40.28, 18.12)', test_h.oid(1)), 'posizione dopo 3 s: accettata');
select is(test_h.loc(1), '40.28|18.12|-|-|-|a1|0', 'posizione dopo 3 s: sostituita (campi facoltativi azzerati)');
select is(test_h.nloc(), 1::bigint, 'una sola riga per ordine');
select lives_ok(format('select public.push_location(%L, -90, 180, 0, 360, 100)', test_h.oid(2)), 'r1: posizione dell''ordine 2 con valori estremi ammessi');
select is(test_h.loc(2), '-90|180|0|360|100|a1|0', 'ordine 2: posizione salvata');
select is(test_h.nloc(), 2::bigint, 'due consegne in corso: due righe');
-- (0,0): valore tipico di un GPS che fallisce, ignorato senza errore (anche dopo 3 s)
reset role;
select test_h.age(1, 3);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.push_location(%L, 0, 0, 5)', test_h.oid(1)), 'posizione (0,0): nessun errore');
select is(test_h.loc(1), '40.28|18.12|-|-|-|a1|3', 'posizione (0,0): ignorata, resta l''ultima buona');
select lives_ok(format('select public.push_location(%L, 0, 18.12)', test_h.oid(1)), 'latitudine 0 con longitudine diversa da 0: accettata');
select is(test_h.loc(1), '0|18.12|-|-|-|a1|0', 'solo la coppia (0,0) è ignorata');

-- ===========================================================================
-- "Il rider è vicino": sotto 300 m, una sola volta, solo con coordinate di destinazione
-- ===========================================================================
select is(test_h.near(1), '{}'::text[], 'a circa 3 km: nessun avviso');
select is(test_h.near_at(1), 'null', 'a circa 3 km: near_notified_at nullo');
reset role;
select test_h.age(1, 3);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.push_location(%L, 40.3078, 18.1342)', test_h.oid(1)), 'posizione a 300.23 m');
select is(test_h.near(1), '{}'::text[], 'a 300.23 m: nessun avviso');
reset role;
select test_h.age(1, 3);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.push_location(%L, 40.30779, 18.1342, 150.5)', test_h.oid(1)), 'posizione a 299.11 m con accuratezza 150.5 m');
select is(test_h.near(1) || test_h.near_at(1), array['null'], 'accuratezza oltre 150 m: nessun avviso (posizione imprecisa)');
select is(test_h.loc(1), '40.30779|18.1342|150.5|-|-|a1|0', 'la posizione imprecisa è comunque salvata');
reset role;
select test_h.age(1, 3);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.push_location(%L, 40.30779, 18.1342, 150)', test_h.oid(1)), 'posizione a 299.11 m con accuratezza 150 m');
select is(test_h.near(1), array['customer:c1:{"order_id": "' || test_h.oid(1) || '"}'],
  'a 299.11 m: un avviso rider_near al cliente (app customer), payload solo {order_id}');
select is(test_h.near_at(1), 'true', 'near_notified_at = adesso');
reset role;
select test_h.age(1, 3);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.push_location(%L, 40.3051, 18.1342)', test_h.oid(1)), 'posizione sulla destinazione (accuratezza assente)');
select is(cardinality(test_h.near(1)), 1, 'ancora un solo avviso (near_notified_at già impostato)');
select is(test_h.loc(1), '40.3051|18.1342|-|-|-|a1|0', 'la posizione è comunque aggiornata');
-- ordine senza coordinate di destinazione: mai un avviso
reset role;
select test_h.age(2, 3);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.push_location(%L, 40.3051, 18.1342)', test_h.oid(2)), 'ordine 2 (senza coordinate): posizione qualsiasi');
select is(test_h.near(2) || test_h.near_at(2), array['null'], 'ordine senza coordinate: nessun avviso, near_notified_at nullo');
select is(test_h.n_near(), 1::bigint, 'in tutto un solo rider_near in coda');
-- posizione ignorata (meno di 3 s) vicino alla destinazione: nessun avviso
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(3)), 'r1 prende l''ordine 3');
select lives_ok(format('select public.push_location(%L, 40.29, 18.13)', test_h.oid(3)), 'ordine 3: posizione lontana');
select lives_ok(format('select public.push_location(%L, 40.3051, 18.1342)', test_h.oid(3)), 'ordine 3: posizione vicina ma dopo 0 s');
select is(test_h.near(3) || test_h.near_at(3), array['null'], 'posizione ignorata dal limite di frequenza: nessun avviso');

-- ===========================================================================
-- RLS: staff della sede, admin, rider assegnato (il cliente dal 0019 solo con my_order_tracking)
-- ===========================================================================
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is((select array_agg(order_id order by order_id) from public.rider_locations),
  (select array_agg(x order by x) from unnest(array[test_h.oid(1), test_h.oid(2), test_h.oid(3)]) x), 'r1 legge le posizioni delle proprie consegne');
select throws_ok(format('insert into public.rider_locations (order_id, rider_id, lat, lng) values (%L, auth.uid(), 40, 18)', test_h.oid(4)),
  '42501', 'permission denied for table rider_locations', 'r1: INSERT diretto negato');
select throws_ok('update public.rider_locations set lat = 41', '42501', 'permission denied for table rider_locations', 'r1: UPDATE diretto negato');
select throws_ok('delete from public.rider_locations', '42501', 'permission denied for table rider_locations', 'r1: DELETE diretto negato');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select is((select count(*) from public.rider_locations), 0::bigint, 'un altro rider non legge posizioni');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
-- Fase 2 (0019, piano D5): il cliente non legge più la tabella (la riga contiene rider_id); la
-- posizione gli arriva solo da my_order_tracking, senza rider_id.
select is((select count(*) from public.rider_locations), 0::bigint, 'c1 non legge rider_locations dalla tabella (nemmeno i propri ordini)');
-- r1 ha tre consegne in corso (1, 2, 3): per I1 di §20 nessun cliente vede la sua posizione
select is((select string_agg(coalesce(t ->> 'reason', '-') || ':' || coalesce(t ->> 'rider', 'null'), ',')
             from (select public.my_order_tracking(x) t from unnest(array[test_h.oid(1), test_h.oid(3)]) x) q),
  'other_delivery_first:null,other_delivery_first:null', 'c1, ordini 1 e 3: r1 ha più consegne in corso -> rider null, reason other_delivery_first');
select throws_ok('update public.rider_locations set lat = 41', '42501', 'permission denied for table rider_locations', 'cliente: UPDATE diretto negato');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select is((select count(*) from public.rider_locations), 0::bigint, 'c2 non legge rider_locations dalla tabella');
select is(coalesce(public.my_order_tracking(test_h.oid(2)) ->> 'reason', '-') || ':' || coalesce(public.my_order_tracking(test_h.oid(2)) ->> 'rider', 'null'),
  'other_delivery_first:null', 'c2, ordine 2: stessa regola (r1 ha altre consegne)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is((select count(*) from public.rider_locations), 3::bigint, 'staff Lequile legge le posizioni della sede');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select is((select count(*) from public.rider_locations), 0::bigint, 'staff Lecce non legge le posizioni di Lequile');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a3';
select lives_ok(format('select public.push_location(%L, 40.35, 18.17)', test_h.oid(5)), 'r3: posizione dell''ordine 5 (Lecce)');
select is((select count(*) from public.rider_locations), 1::bigint, 'r3 legge solo la propria');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select is((select array_agg(order_id) from public.rider_locations), array[test_h.oid(5)], 'staff Lecce legge la posizione della propria sede');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is((select count(*) from public.rider_locations), 4::bigint, 'admin legge tutte le posizioni');
set local request.jwt.claim.sub = '';
select is((select count(*) from public.rider_locations), 0::bigint, 'authenticated senza utente: nessuna posizione');
reset role;
set local role anon;
select throws_ok('select count(*) from public.rider_locations', '42501', 'permission denied for table rider_locations', 'anon: SELECT negata');
reset role;

-- ===========================================================================
-- Turno chiuso, consegna conclusa: niente posizioni
-- ===========================================================================
update public.rider_shifts set ended_at = now() where rider_id = '00000000-0000-0000-0001-0000000000a1' and ended_at is null; -- FIXTURE incoerente
select test_h.age(1, 3);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok(format('select public.push_location(%L, 40.3, 18.1)', test_h.oid(1)), 'P0001', 'not_in_shift', 'turno del rider chiuso -> not_in_shift');
reset role;
update public.rider_shifts set ended_at = null where rider_id = '00000000-0000-0000-0001-0000000000a1' and ended_at = now(); -- FIXTURE: turno riaperto
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is(test_h.loc(1), '40.3051|18.1342|-|-|-|a1|3', 'posizione invariata dal tentativo respinto');

-- complete_delivery cancella la posizione; poi push -> not_in_delivery
select lives_ok(format('select public.complete_delivery(%L, ''cash'')', test_h.oid(1)), 'r1 consegna l''ordine 1');
select is(test_h.has_loc(1), false, 'consegna completata: posizione cancellata');
select throws_ok(format('select public.push_location(%L, 40.3, 18.1)', test_h.oid(1)), 'P0001', 'not_in_delivery', 'ordine completato -> not_in_delivery');
select is(test_h.has_loc(1), false, 'nessuna posizione ricreata dopo il completamento');
-- release_delivery cancella la posizione
select lives_ok(format('select public.release_delivery(%L)', test_h.oid(3)), 'r1 rilascia l''ordine 3');
select is(test_h.has_loc(3), false, 'consegna rilasciata: posizione cancellata');
select throws_ok(format('select public.push_location(%L, 40.3, 18.1)', test_h.oid(3)), 'P0001', 'forbidden', 'ordine rilasciato (non più suo) -> forbidden');
-- annullo dello staff cancella la posizione; il rider resta sull'ordine ma non può più inviare
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.cancel_order(%L)', test_h.oid(2)), 'lo staff annulla l''ordine 2 in consegna');
select is(test_h.has_loc(2), false, 'consegna annullata: posizione cancellata');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok(format('select public.push_location(%L, 40.3, 18.1)', test_h.oid(2)), 'P0001', 'not_in_delivery', 'ordine annullato -> not_in_delivery');
-- completamento dello staff dal pannello cancella la posizione
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(3)), 'r2 prende l''ordine 3 (rilasciato)');
select lives_ok(format('select public.push_location(%L, 40.3051, 18.1342)', test_h.oid(3)), 'r2: posizione sulla destinazione dell''ordine 3');
select is(test_h.near(3), array['customer:c1:{"order_id": "' || test_h.oid(3) || '"}'], 'ordine 3 (mai avvisato prima): un avviso con il nuovo rider');
select is(test_h.loc(3), '40.3051|18.1342|-|-|-|a2|0', 'posizione dell''ordine 3 con rider r2');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is((select count(*) from public.rider_locations where order_id = test_h.oid(3)), 0::bigint,
  'l''ex rider (r1, che l''aveva rilasciata) non legge la posizione del nuovo rider');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is((select count(*) from public.rider_locations where order_id = test_h.oid(3)), 0::bigint, 'il cliente non legge la tabella');
select is((select array_agg(k) from jsonb_object_keys(public.my_order_tracking(test_h.oid(3)) -> 'rider') k), array['recorded_at'],
  'il cliente legge da my_order_tracking solo l''ora dell''ultima posizione del nuovo rider (0026), nessuna coordinata');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.set_order_status(%L, ''completato'')', test_h.oid(3)), 'lo staff completa l''ordine 3 dal pannello');
select is(test_h.has_loc(3), false, 'completato dallo staff: posizione cancellata');
-- rilascio dopo l'avviso: near_notified_at azzerato, il nuovo rider riavvisa (decisione §15 (c))
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(4)), 'r2 prende l''ordine 4');
select lives_ok(format('select public.push_location(%L, 40.3051, 18.1342)', test_h.oid(4)), 'r2 vicino alla destinazione dell''ordine 4');
select lives_ok(format('select public.release_delivery(%L)', test_h.oid(4)), 'r2 rilascia l''ordine 4');
select is(test_h.has_loc(4) || '|' || test_h.near_at(4), 'false|null', 'rilascio: posizione cancellata e near_notified_at azzerato');
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(4)), 'r2 riprende l''ordine 4');
select lives_ok(format('select public.push_location(%L, 40.3051, 18.1342)', test_h.oid(4)), 'r2 di nuovo vicino');
select is(cardinality(test_h.near(4)), 2, 'dopo rilascio e nuova presa: secondo avviso');
-- un aggiornamento dell'ordine che lo lascia in consegna con lo stesso rider non tocca la posizione
reset role;
update public.orders set note = 'nota cambiata', status = 'in_consegna' where id = test_h.oid(4); -- FIXTURE
select is(test_h.has_loc(4), true, 'ordine ancora in consegna con lo stesso rider: posizione conservata');
-- cambio di rider (anche senza cambio di stato) cancella la posizione
update public.orders set rider_id = '00000000-0000-0000-0001-0000000000a1' where id = test_h.oid(4); -- FIXTURE
select is(test_h.has_loc(4), false, 'rider cambiato: posizione cancellata');
update public.orders set rider_id = '00000000-0000-0000-0001-0000000000a2' where id = test_h.oid(4); -- FIXTURE
-- account del rider cancellato: la posizione sparisce con lui
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select lives_ok(format('select public.push_location(%L, 40.3051, 18.1342)', test_h.oid(4)), 'r2: posizione dell''ordine 4');
reset role;
delete from auth.users where id = '00000000-0000-0000-0001-0000000000a2';
select is(test_h.has_loc(4), false, 'account del rider cancellato: posizione cancellata');
select is(test_h.st(4), 'in_consegna', 'l''ordine resta in consegna senza rider (lo rilascia lo staff)');

-- ===========================================================================
-- Pulizia (> 6 ore) e righe orfane
-- ===========================================================================
select is(test_h.loc(5), '40.35|18.17|-|-|-|a3|0', 'ordine 5 (Lecce): posizione recente');
insert into public.rider_locations (order_id, rider_id, lat, lng, recorded_at) values
  (test_h.oid(1), '00000000-0000-0000-0001-0000000000a1', 40, 18, now()); -- FIXTURE: riga orfana (ordine completato)
-- FIXTURE: ordine 90 di nuovo in consegna con r3, posizione di 6 ore esatte
update public.orders set status = 'in_consegna', rider_id = '00000000-0000-0000-0001-0000000000a3' where id = test_h.oid(90);
insert into public.rider_locations (order_id, rider_id, lat, lng, recorded_at) values
  (test_h.oid(90), '00000000-0000-0000-0001-0000000000a3', 40, 18, now() - interval '6 hours');
select is(public.cleanup_rider_locations(), 1, 'pulizia: cancella solo la riga orfana');
select is(test_h.has_loc(5) || '|' || test_h.has_loc(90) || '|' || test_h.has_loc(1), 'true|true|false', 'restano la recente e quella di 6 ore esatte');
select test_h.age(90, 21600.001);
select is(public.cleanup_rider_locations(), 1, 'pulizia: cancella la posizione più vecchia di 6 ore');
select is(test_h.has_loc(90) || '|' || test_h.has_loc(5), 'false|true', 'resta solo la posizione recente');

-- ===========================================================================
-- Cron (finto schema cron, come in 07_push) e realtime
-- ===========================================================================
select is(public.schedule_rider_location_jobs(), 'pg_cron non disponibile: nessun job', 'schedule_rider_location_jobs senza pg_cron: nessun job, nessun errore');
create schema cron;
create table cron.job (jobid bigserial primary key, jobname text unique, schedule text, command text);
create function cron.schedule(job_name text, schedule text, command text) returns bigint language sql as
$$ insert into cron.job (jobname, schedule, command) values (job_name, schedule, command) returning jobid $$;
create function cron.unschedule(job_id bigint) returns boolean language sql as
$$ delete from cron.job where jobid = job_id returning true $$;
insert into cron.job (jobname, schedule, command) values ('rider-locations-cleanup', '0 0 * * *', 'vecchio'), ('altro-job', '* * * * *', 'select 1');
select is(public.schedule_rider_location_jobs_cron(), 1, 'schedule_rider_location_jobs_cron: 1 job');
select is(public.schedule_rider_location_jobs_cron(), 1, 'rieseguita: idempotente');
select is((select string_agg(jobname || '|' || schedule || '|' || command, E'\n' order by jobname) from cron.job),
  'altro-job|* * * * *|select 1' || E'\n' || 'rider-locations-cleanup|*/15 * * * *|select public.cleanup_rider_locations()',
  'job di pulizia ogni 15 minuti; il vecchio omonimo sostituito, gli altri non toccati');
select lives_ok((select command from cron.job where jobname = 'rider-locations-cleanup'), 'il comando del job si esegue');
drop schema cron cascade;

select lives_ok($$select public.add_rider_locations_to_realtime_publication()$$, 'realtime: pubblicazione assente -> nessun errore');
select is((select count(*) from pg_publication where pubname = 'supabase_realtime'), 0::bigint, 'realtime: nessuna pubblicazione creata');
create publication supabase_realtime;
select lives_ok($$select public.add_rider_locations_to_realtime_publication()$$, 'realtime: pubblicazione vuota -> rider_locations aggiunta');
select lives_ok($$select public.add_rider_locations_to_realtime_publication()$$, 'realtime: seconda esecuzione idempotente');
select is((select array_agg(schemaname || '.' || tablename) from pg_publication_tables where pubname = 'supabase_realtime'),
  array['public.rider_locations'], 'realtime: rider_locations nella pubblicazione, una volta');
drop publication supabase_realtime;
create publication supabase_realtime for all tables;
select lives_ok($$select public.add_rider_locations_to_realtime_publication()$$, 'realtime: FOR ALL TABLES -> nessun errore');
drop publication supabase_realtime;

-- ordine senza cliente (account cancellato: user_id null): near_notified_at sì, nessuna riga in coda
update public.orders set user_id = null, dest_lat = 40.3051, dest_lng = 18.1342,
       rider_shift_id = (select id from public.rider_shifts where rider_id = '00000000-0000-0000-0001-0000000000a3' and ended_at is null)
 where id = test_h.oid(90); -- FIXTURE
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a3';
select lives_ok(format('select public.push_location(%L, 40.3051, 18.1342)', test_h.oid(90)), 'r3 vicino alla destinazione di un ordine senza cliente');
select is(test_h.near_at(90) || '|' || cardinality(test_h.near(90)), 'true|0', 'ordine senza cliente: avviso segnato, nessuna riga in coda');
reset role;

-- nessun dato personale nelle notifiche rider_near
select is((select count(*) from public.notifications_outbox where kind = 'rider_near' and (payload - 'order_id') <> '{}'::jsonb), 0::bigint,
  'rider_near: payload con il solo order_id');

select * from finish();
rollback;
