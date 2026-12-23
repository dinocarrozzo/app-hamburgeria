begin;
create extension if not exists pgtap;
select plan(134);

-- ===========================================================================
-- Letture per l'app clienti (0019): my_orders, my_order, my_order_tracking, loyalty_program,
-- public_campaigns, public_campaign; policy di rider_locations senza il ramo del cliente.
-- Fixture (superutente). Prefissi UUID: 0001 utenti, 0002 sedi, 0004 ordini, 0005 campagne,
-- 0006 premi, 0007 categorie, 0009 chiavi di idempotenza.
-- c1 ("Mario Rossi") cliente proprietario, c2 altro cliente; e1 staff Lequile; e2 staff Lecce;
-- ad admin; a1, a2 rider di Lequile.
-- Ordini di c1 (creati a mano come fixture, created_at fissati):
--   o1 consegna completata da a1, 3 ore fa, due righe inserite in ordine inverso + premio
--   o2 asporto annullato, 2 ore fa
--   o3, o4 asporto nuovo, stesso created_at (1 ora fa): a parità vince l'id più alto (o4 prima)
--   o5 consegna in_consegna con a1, 10 minuti fa, con coordinate di destinazione
-- Ordine di c2: o6 consegna in_consegna con a2, 5 minuti fa.
-- Ordine atteso per c1: o5, o4, o3, o2, o1.
-- ===========================================================================
insert into public.locations (id, name, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes) values
  ('00000000-0000-0000-0002-000000000001', 'Lequile', '{}', true, true, 2.00, 30),
  ('00000000-0000-0000-0002-000000000002', 'Lecce',   '{}', true, true, 1.00, 30);
insert into public.categories (id, name) values
  ('00000000-0000-0000-0007-000000000001', 'Panini'),
  ('00000000-0000-0000-0007-000000000002', 'Bevande'),
  ('00000000-0000-0000-0007-000000000003', 'Contorni');

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0001-0000000000c1', 'c1@x.it', '{"full_name":"Mario Rossi","phone":"3331112222"}'),
  ('00000000-0000-0000-0001-0000000000c2', 'c2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a1', 'r1@x.it', '{"full_name":"Bruno Rider","phone":"3478889999"}'),
  ('00000000-0000-0000-0001-0000000000a2', 'r2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000e1', 'e1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000e2', 'e2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000ad', 'ad@x.it', '{}');
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000001'
 where id in ('00000000-0000-0000-0001-0000000000a1', '00000000-0000-0000-0001-0000000000a2');
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000e1';
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000002' where id = '00000000-0000-0000-0001-0000000000e2';
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0001-0000000000ad';

create schema test_h;
grant usage on schema test_h to authenticated, anon;
create function test_h.o(n int) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0004-' || lpad(n::text, 12, '0'))::uuid $$;
create function test_h.cmp(n int) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0005-' || lpad(n::text, 12, '0'))::uuid $$;
-- numeri degli ordini restituiti da my_orders, nell'ordine di uscita
create function test_h.nums(p_limit int default 20, p_before timestamptz default null, p_before_id uuid default null) returns text
language sql as $$
  select coalesce(string_agg(right(m.id::text, 1), ',' order by m.ord), '')
    from (select r.id, row_number() over () ord from public.my_orders(p_limit, p_before, p_before_id) r) m
$$;
create function test_h.created(n int) returns timestamptz language sql stable security definer as
$$ select created_at from public.orders where id = test_h.o(n) $$;
grant execute on all functions in schema test_h to authenticated, anon;

-- ordini (fixture)
insert into public.orders (id, idempotency_key, user_id, location_id, type, time_mode, requested_time, promised_time, status,
                           subtotal, delivery_fee, total, phone, email, address, note, created_at, customer_name, address_notes,
                           dest_lat, dest_lng, rider_id, rider_claimed_at, delivered_at, paid_with, last_alert_at, near_notified_at) values
  (test_h.o(1), '00000000-0000-0000-0009-000000000001', '00000000-0000-0000-0001-0000000000c1', '00000000-0000-0000-0002-000000000001',
   'delivery', 'scheduled', now() - interval '150 minutes', now() - interval '140 minutes', 'completato',
   13.50, 2.00, 15.50, '333 1112222', 'c1@x.it', 'Via Roma 1', 'Ben cotto', now() - interval '3 hours', 'Mario Rossi', 'Scala B',
   null, null, '00000000-0000-0000-0001-0000000000a1', now() - interval '160 minutes', now() - interval '140 minutes', 'cash', now(), null),
  (test_h.o(2), '00000000-0000-0000-0009-000000000002', '00000000-0000-0000-0001-0000000000c1', '00000000-0000-0000-0002-000000000002',
   'pickup', 'asap', null, null, 'annullato', 3.00, 0, 3.00, '333 1112222', null, null, null, now() - interval '2 hours', 'Mario Rossi', null,
   null, null, null, null, null, null, null, null),
  (test_h.o(3), '00000000-0000-0000-0009-000000000003', '00000000-0000-0000-0001-0000000000c1', '00000000-0000-0000-0002-000000000001',
   'pickup', 'asap', null, null, 'nuovo', 3.00, 0, 3.00, '333 1112222', null, null, null, now() - interval '1 hour', 'Mario Rossi', null,
   null, null, null, null, null, null, null, null),
  (test_h.o(4), '00000000-0000-0000-0009-000000000004', '00000000-0000-0000-0001-0000000000c1', '00000000-0000-0000-0002-000000000001',
   'pickup', 'asap', null, null, 'nuovo', 3.00, 0, 3.00, '333 1112222', null, null, null, now() - interval '1 hour', 'Mario Rossi', null,
   null, null, null, null, null, null, null, null),
  (test_h.o(5), '00000000-0000-0000-0009-000000000005', '00000000-0000-0000-0001-0000000000c1', '00000000-0000-0000-0002-000000000001',
   'delivery', 'asap', null, now() + interval '20 minutes', 'in_consegna', 3.00, 2.00, 5.00, '333 1112222', null, 'Via Roma 1', null,
   now() - interval '10 minutes', 'Mario Rossi', null, 40.3051, 18.1342, '00000000-0000-0000-0001-0000000000a1', now() - interval '5 minutes',
   null, null, null, null),
  (test_h.o(6), '00000000-0000-0000-0009-000000000006', '00000000-0000-0000-0001-0000000000c2', '00000000-0000-0000-0002-000000000001',
   'delivery', 'asap', null, now() + interval '20 minutes', 'in_consegna', 3.00, 2.00, 5.00, '320 0000000', null, 'Via Lecce 9', null,
   now() - interval '5 minutes', 'Giulia Neri', null, 40.31, 18.13, '00000000-0000-0000-0001-0000000000a2', now() - interval '4 minutes',
   null, null, null, null);
insert into public.order_items (order_id, product_id, product_name, quantity, unit_price, addons, removed_ingredients, is_reward, position) values
  (test_h.o(1), null, 'Bibita in omaggio', 1, 0, '[]', '[]', true, 3),
  (test_h.o(1), null, 'Patatine', 1, 3.00, '[]', '[]', false, 2),
  (test_h.o(1), null, 'Classic Burger', 1, 8.00, '[{"option_id":"00000000-0000-0000-0008-000000000001","name":"Bacon","price":1.50},{"option_id":"00000000-0000-0000-0008-000000000002","name":"Uovo","price":1.00}]', '["cipolla"]', false, 1),
  (test_h.o(2), null, 'Patatine', 1, 3.00, '[]', '[]', false, 1),
  (test_h.o(3), null, 'Patatine', 1, 3.00, '[]', '[]', false, 1),
  (test_h.o(4), null, 'Patatine', 1, 3.00, '[]', '[]', false, 1),
  (test_h.o(5), null, 'Patatine', 1, 3.00, '[]', '[]', false, 1),
  (test_h.o(6), null, 'Patatine', 1, 3.00, '[]', '[]', false, 1);

-- posizioni (fixture): o5 con a1 (il suo rider), o6 con a2
insert into public.rider_locations (order_id, rider_id, lat, lng, accuracy_m, heading, speed_mps, recorded_at) values
  (test_h.o(5), '00000000-0000-0000-0001-0000000000a1', 40.29, 18.13, 8, 45, 6.5, now() - interval '20 seconds'),
  (test_h.o(6), '00000000-0000-0000-0001-0000000000a2', 40.30, 18.12, null, null, null, now());

-- ===========================================================================
-- Catalogo e ACL
-- ===========================================================================
select ok((select prosecdef and 'search_path=""' = any(proconfig) and provolatile = 's' from pg_proc where oid = f::regprocedure),
          f || ': security definer, stable, search_path vuoto')
  from unnest(array['public.my_orders(integer, timestamptz, uuid)', 'public.my_order(uuid)', 'public.my_order_tracking(uuid)',
                    'public.loyalty_program()', 'public.public_campaigns(integer)', 'public.public_campaign(uuid)']) f;
select is((select proacl::text from pg_proc where oid = f::regprocedure), '{postgres=X/postgres,authenticated=X/postgres}',
          f || ': EXECUTE solo a authenticated')
  from unnest(array['public.my_orders(integer, timestamptz, uuid)', 'public.my_order(uuid)', 'public.my_order_tracking(uuid)']) f;
select is((select proacl::text from pg_proc where oid = f::regprocedure), '{postgres=X/postgres,anon=X/postgres,authenticated=X/postgres}',
          f || ': EXECUTE ad anon e authenticated (niente PUBLIC, service_role)')
  from unnest(array['public.loyalty_program()', 'public.public_campaigns(integer)', 'public.public_campaign(uuid)']) f;
select is((select proacl::text from pg_proc where oid = 'public.customer_orders(uuid, uuid, integer, timestamptz, uuid)'::regprocedure),
  '{postgres=X/postgres}', 'customer_orders (interna): nessun EXECUTE ai client né a service_role');
select is(pg_get_function_result('public.my_orders(integer, timestamptz, uuid)'::regprocedure),
  'TABLE(id uuid, location_id uuid, location_name text, type order_type, status order_status, time_mode time_mode, requested_time timestamp with time zone, promised_time timestamp with time zone, subtotal numeric, delivery_fee numeric, total numeric, customer_name text, phone text, email text, address text, address_notes text, note text, created_at timestamp with time zone, delivered_at timestamp with time zone, rider_assigned boolean, items jsonb, opens_at timestamp with time zone)',
  'my_orders: colonne esatte (nessun rider_id, nessuna colonna interna)');
select is(pg_get_function_result('public.my_order(uuid)'::regprocedure), pg_get_function_result('public.my_orders(integer, timestamptz, uuid)'::regprocedure),
  'my_order: stesse colonne di my_orders');
select is(pg_get_function_result('public.public_campaigns(integer)'::regprocedure),
  'TABLE(id uuid, kind text, title text, body text, image_url text, deep_link text, sent_at timestamp with time zone)',
  'public_campaigns: colonne esatte (niente segmento, conteggi, autore, stato)');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('my_orders', 'my_order', 'my_order_tracking', 'customer_orders')
              and (pg_get_function_result(p.oid) like '%rider_id%' or p.prosrc ~ '''rider_id''')), 0,
  'nessuna funzione per il cliente restituisce rider_id');

-- ===========================================================================
-- my_orders: matrice di autorizzazione
-- ===========================================================================
set local role anon;
select throws_ok('select * from public.my_orders()', '42501', 'permission denied for function my_orders', 'anon: my_orders negato');
select throws_ok(format('select * from public.my_order(%L)', test_h.o(1)), '42501', 'permission denied for function my_order', 'anon: my_order negato');
select throws_ok(format('select public.my_order_tracking(%L)', test_h.o(5)), '42501', 'permission denied for function my_order_tracking', 'anon: my_order_tracking negato');
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok('select * from public.my_orders()', 'P0001', 'not_authenticated', 'senza sessione: my_orders -> not_authenticated');
select throws_ok('select * from public.my_orders(0)', 'P0001', 'not_authenticated', 'senza sessione: not_authenticated prima di invalid_request');
select throws_ok(format('select * from public.my_order(%L)', test_h.o(1)), 'P0001', 'not_authenticated', 'senza sessione: my_order -> not_authenticated');
select throws_ok(format('select public.my_order_tracking(%L)', test_h.o(5)), 'P0001', 'not_authenticated', 'senza sessione: my_order_tracking -> not_authenticated');

set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is(test_h.nums(), '5,4,3,2,1', 'c1: tutti i suoi ordini, dal più recente; a parità di created_at l''id più alto prima');
select is(test_h.nums(2), '5,4', 'c1: limite 2');
select is(test_h.nums(20, test_h.created(5), test_h.o(5)), '4,3,2,1', 'c1: il cursore esclude l''ordine indicato e i successivi');
select is(test_h.nums(20, test_h.created(2), test_h.o(2)), '1', 'c1: pagina successiva');
select is(test_h.nums(1, test_h.created(4), test_h.o(4)), '3', 'c1: p_before + p_before_id: a parità di created_at prosegue con l''id minore (nessuna riga persa)');
select is(test_h.nums(20, test_h.created(3), test_h.o(3)), '2,1', 'c1: cursore sull''ultimo dei pari: restano i più vecchi');
select is(test_h.nums(20, now() - interval '4 hours', test_h.o(1)), '', 'c1: prima di tutti: elenco vuoto');
select throws_ok(format('select * from public.my_orders(20, %L)', test_h.created(5)), 'P0001', 'invalid_request', 'p_before senza p_before_id -> invalid_request');
select ok(exists (select 1 from pg_indexes where schemaname = 'public' and tablename = 'orders'
                   and indexdef like '%(user_id, created_at DESC, id DESC)%'), 'orders: indice (user_id, created_at desc, id desc)');
select throws_ok('select * from public.my_orders(0)', 'P0001', 'invalid_request', 'limite 0 -> invalid_request');
select throws_ok('select * from public.my_orders(51)', 'P0001', 'invalid_request', 'limite 51 -> invalid_request');
select throws_ok('select * from public.my_orders(null)', 'P0001', 'invalid_request', 'limite null -> invalid_request');
select is(test_h.nums(50), '5,4,3,2,1', 'limite 50 ammesso');
select is(test_h.nums(1), '5', 'limite 1 ammesso');
select throws_ok(format('select * from public.my_orders(20, null, %L)', test_h.o(4)), 'P0001', 'invalid_request', 'p_before_id senza p_before -> invalid_request');

select is((select row(location_name, type, status, time_mode, requested_time = now() - interval '150 minutes', promised_time = now() - interval '140 minutes',
                      subtotal, delivery_fee, total, customer_name, phone, email, address, address_notes, note,
                      created_at = now() - interval '3 hours', delivered_at = now() - interval '140 minutes', rider_assigned)::text
             from public.my_orders() where id = test_h.o(1)),
  '(Lequile,delivery,completato,scheduled,t,t,13.50,2.00,15.50,"Mario Rossi","333 1112222",c1@x.it,"Via Roma 1","Scala B","Ben cotto",t,t,t)',
  'o1: campi del cliente, importi, orari e rider_assigned = vero');
select is((select items from public.my_orders() where id = test_h.o(1)),
  '[{"product_name":"Classic Burger","quantity":1,"unit_price":8.00,"addons":[{"option_id":"00000000-0000-0000-0008-000000000001","name":"Bacon","price":1.50},{"option_id":"00000000-0000-0000-0008-000000000002","name":"Uovo","price":1.00}],"removed_ingredients":["cipolla"],"is_reward":false},
    {"product_name":"Patatine","quantity":1,"unit_price":3.00,"addons":[],"removed_ingredients":[],"is_reward":false},
    {"product_name":"Bibita in omaggio","quantity":1,"unit_price":0,"addons":[],"removed_ingredients":[],"is_reward":true}]'::jsonb,
  'o1: righe nell''ordine di position (inserite al contrario), aggiunte, ingredienti tolti, premio; prodotto cancellato non è un errore');
select is((select string_agg(right(id::text, 1) || ':' || rider_assigned, ',' order by created_at desc, id desc) from public.my_orders()),
  '5:true,4:false,3:false,2:false,1:true', 'rider_assigned vero solo dove c''è un rider');
select is((select location_name from public.my_orders() where id = test_h.o(2)), 'Lecce', 'o2: nome della sede giusta');
select is((select count(*)::int from public.my_orders() m where to_jsonb(m)::text ~ '(a1|a2|Bruno|3478889999|last_alert|idempotency|near_notified|rider_shift)'), 0,
  'nessun identificativo o dato del rider né colonne interne nelle righe');

set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select is(test_h.nums(), '6', 'c2: solo il proprio ordine');
select is((select count(*)::int from public.my_orders() where id = test_h.o(1)), 0, 'c2: nessun ordine di c1');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is(test_h.nums(), '', 'staff della sede: my_orders vuoto (nessun ordine proprio)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is(test_h.nums(), '', 'admin: my_orders vuoto (nessun ordine proprio)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is(test_h.nums(), '', 'rider: my_orders vuoto (nemmeno le consegne assegnate)');

-- ===========================================================================
-- my_order
-- ===========================================================================
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is((select string_agg(id::text || '|' || total || '|' || jsonb_array_length(items), ',') from public.my_order(test_h.o(1))),
  test_h.o(1)::text || '|15.50|3', 'c1: my_order del proprio ordine (una riga, righe incluse)');
select is((select to_jsonb(m) from public.my_order(test_h.o(5)) m), (select to_jsonb(m) from public.my_orders() m where id = test_h.o(5)),
  'my_order restituisce esattamente la riga di my_orders');
select throws_ok(format('select * from public.my_order(%L)', test_h.o(6)), 'P0001', 'order_not_found', 'c1: ordine di c2 -> order_not_found');
select throws_ok('select * from public.my_order(''00000000-0000-0000-0004-000000000099'')', 'P0001', 'order_not_found', 'c1: ordine inesistente -> order_not_found (identico)');
select throws_ok('select * from public.my_order(null)', 'P0001', 'order_not_found', 'c1: id null -> order_not_found');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok(format('select * from public.my_order(%L)', test_h.o(5)), 'P0001', 'order_not_found', 'staff della sede: order_not_found (usa il pannello)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok(format('select * from public.my_order(%L)', test_h.o(5)), 'P0001', 'order_not_found', 'admin: order_not_found');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok(format('select * from public.my_order(%L)', test_h.o(5)), 'P0001', 'order_not_found', 'rider assegnato: order_not_found');

-- ===========================================================================
-- my_order_tracking
-- ===========================================================================
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is(public.my_order_tracking(test_h.o(5)),
  jsonb_build_object('order_id', test_h.o(5), 'status', 'in_consegna', 'type', 'delivery', 'promised_time', now() + interval '20 minutes',
                     'dest', jsonb_build_object('lat', 40.3051, 'lng', 18.1342),
                     'rider', jsonb_build_object('recorded_at', now() - interval '20 seconds'),
                     'reason', null),
  'c1, o5 in consegna: destinazione e SOLO l''ora dell''ultima posizione del rider (0026), senza coordinate né rider_id');
select is((select array_agg(k order by k) from jsonb_object_keys(public.my_order_tracking(test_h.o(5)) -> 'rider') k),
  array['recorded_at'], 'rider: solo l''ora (0026: niente lat, lng, accuratezza, direzione)');
-- le coordinate del rider (fixture 40.29 / 18.13, accuratezza 8, direzione 45) non compaiono in nessun punto del JSON
select ok(public.my_order_tracking(test_h.o(5))::text !~ '40\.29([^0-9]|$)|18\.13([^0-9]|$)|accuracy|heading|speed|rider_id',
  'c1, o5: nel JSON del tracciamento non c''è nessuna coordinata del rider (0026)');
select is((select count(*)::int from jsonb_path_query(public.my_order_tracking(test_h.o(5)), '$.**.lat')), 1,
  'c1, o5: l''unico «lat» del JSON è quello della destinazione del cliente');
select is(public.my_order_tracking(test_h.o(1)),
  jsonb_build_object('order_id', test_h.o(1), 'status', 'completato', 'type', 'delivery', 'promised_time', now() - interval '140 minutes',
                     'dest', null, 'rider', null, 'reason', 'none'),
  'o1 completato senza coordinate: dest e rider null, reason none');
select is(public.my_order_tracking(test_h.o(3)) - 'promised_time',
  jsonb_build_object('order_id', test_h.o(3), 'status', 'nuovo', 'type', 'pickup', 'dest', null, 'rider', null, 'reason', 'none'), 'o3 nuovo: nessuna posizione, reason none');
select throws_ok(format('select public.my_order_tracking(%L)', test_h.o(6)), 'P0001', 'order_not_found', 'c1: tracciamento dell''ordine di c2 -> order_not_found');
select throws_ok('select public.my_order_tracking(''00000000-0000-0000-0004-000000000099'')', 'P0001', 'order_not_found', 'c1: ordine inesistente -> order_not_found');
select throws_ok('select public.my_order_tracking(null)', 'P0001', 'order_not_found', 'c1: id null -> order_not_found');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select is((public.my_order_tracking(test_h.o(6)) -> 'rider' ->> 'recorded_at') is not null, true, 'c2: posizione del proprio ordine (o6)');
select throws_ok(format('select public.my_order_tracking(%L)', test_h.o(5)), 'P0001', 'order_not_found', 'c2: tracciamento di o5 -> order_not_found');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok(format('select public.my_order_tracking(%L)', test_h.o(5)), 'P0001', 'order_not_found', 'staff: order_not_found');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok(format('select public.my_order_tracking(%L)', test_h.o(5)), 'P0001', 'order_not_found', 'admin: order_not_found');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok(format('select public.my_order_tracking(%L)', test_h.o(5)), 'P0001', 'order_not_found', 'rider: order_not_found');

-- riga orfana: la posizione di o5 risulta di un altro rider -> non si mostra
reset role;
update public.rider_locations set rider_id = '00000000-0000-0000-0001-0000000000a2' where order_id = test_h.o(5); -- FIXTURE incoerente
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is(public.my_order_tracking(test_h.o(5)) -> 'rider', 'null'::jsonb, 'riga con un rider diverso da quello dell''ordine: posizione nascosta');
select is(public.my_order_tracking(test_h.o(5)) ->> 'reason', 'none', 'riga orfana: reason none');
select is(public.my_order_tracking(test_h.o(5)) -> 'dest', jsonb_build_object('lat', 40.3051, 'lng', 18.1342), 'riga orfana: la destinazione resta');
-- ordine in consegna senza rider (account del rider cancellato) con una riga: nascosta
reset role;
update public.rider_locations set rider_id = '00000000-0000-0000-0001-0000000000a1' where order_id = test_h.o(5);
update public.orders set rider_id = null where id = test_h.o(5); -- il trigger cancella la posizione
insert into public.rider_locations (order_id, rider_id, lat, lng) values (test_h.o(5), '00000000-0000-0000-0001-0000000000a1', 40.29, 18.13); -- FIXTURE
set local role authenticated;
select is(public.my_order_tracking(test_h.o(5)) -> 'rider', 'null'::jsonb, 'ordine in consegna senza rider: nessuna posizione');
select is(public.my_order_tracking(test_h.o(5)) ->> 'reason', 'none', 'ordine in consegna senza rider: reason none');
-- prima della consegna: ordine pronto con rider e una riga (stato non raggiungibile): nascosta
reset role;
update public.orders set rider_id = '00000000-0000-0000-0001-0000000000a1', status = 'pronto' where id = test_h.o(5);
insert into public.rider_locations (order_id, rider_id, lat, lng) values (test_h.o(5), '00000000-0000-0000-0001-0000000000a1', 40.29, 18.13); -- FIXTURE
set local role authenticated;
select is(public.my_order_tracking(test_h.o(5)) ->> 'status' || '|' || (public.my_order_tracking(test_h.o(5)) -> 'rider'), 'pronto|null',
  'ordine pronto (non ancora in consegna) con una riga: nessuna posizione');
select is(public.my_order_tracking(test_h.o(5)) ->> 'reason', 'none', 'ordine pronto: reason none');
-- dopo il completamento: anche con una riga rimasta (fixture) nessuna posizione
reset role;
update public.orders set status = 'completato' where id = test_h.o(5);
insert into public.rider_locations (order_id, rider_id, lat, lng) values (test_h.o(5), '00000000-0000-0000-0001-0000000000a1', 40.29, 18.13)
  on conflict (order_id) do nothing; -- FIXTURE
set local role authenticated;
select is(public.my_order_tracking(test_h.o(5)) ->> 'status' || '|' || (public.my_order_tracking(test_h.o(5)) -> 'rider'), 'completato|null',
  'ordine completato: nessuna posizione');
reset role;
update public.orders set status = 'in_consegna' where id = test_h.o(5);
insert into public.rider_locations (order_id, rider_id, lat, lng, recorded_at) values (test_h.o(5), '00000000-0000-0000-0001-0000000000a1', 40.29, 18.13, now())
  on conflict (order_id) do nothing; -- FIXTURE: di nuovo in consegna

-- un rider, una consegna, posizione recente o vecchia (soglia 5 minuti)
update public.rider_locations set recorded_at = now() - interval '4 minutes 59 seconds' where order_id = test_h.o(5);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is(public.my_order_tracking(test_h.o(5)) ->> 'reason' || '|' || (public.my_order_tracking(test_h.o(5)) -> 'rider' ->> 'recorded_at'), null,
  'posizione di 4:59 fa: ancora mostrata (reason null)');
select is((public.my_order_tracking(test_h.o(5)) -> 'rider' ->> 'recorded_at') is not null, true, 'posizione di 4:59 fa: lat');
reset role;
update public.rider_locations set recorded_at = now() - interval '5 minutes 1 second' where order_id = test_h.o(5);
set local role authenticated;
select is(public.my_order_tracking(test_h.o(5)) - 'promised_time' - 'dest' - 'order_id',
  jsonb_build_object('status', 'in_consegna', 'type', 'delivery', 'rider', null, 'reason', 'stale'),
  'posizione di oltre 5 minuti fa: rider null, reason stale');
-- nessuna posizione ancora inviata
reset role;
delete from public.rider_locations where order_id = test_h.o(5);
set local role authenticated;
select is(public.my_order_tracking(test_h.o(5)) - 'promised_time' - 'dest' - 'order_id',
  jsonb_build_object('status', 'in_consegna', 'type', 'delivery', 'rider', null, 'reason', 'none'),
  'in consegna senza posizione: rider null, reason none');
-- due consegne in corso per lo stesso rider: nessuno dei due clienti vede la posizione
reset role;
insert into public.rider_locations (order_id, rider_id, lat, lng, recorded_at) values (test_h.o(5), '00000000-0000-0000-0001-0000000000a1', 40.29, 18.13, now()); -- FIXTURE
update public.orders set rider_id = '00000000-0000-0000-0001-0000000000a1' where id = test_h.o(6);
insert into public.rider_locations (order_id, rider_id, lat, lng, recorded_at) values (test_h.o(6), '00000000-0000-0000-0001-0000000000a1', 40.29, 18.13, now())
  on conflict (order_id) do update set rider_id = excluded.rider_id; -- FIXTURE
set local role authenticated;
select is(public.my_order_tracking(test_h.o(5)) - 'promised_time' - 'dest' - 'order_id',
  jsonb_build_object('status', 'in_consegna', 'type', 'delivery', 'rider', null, 'reason', 'other_delivery_first'),
  'c1: il rider ha un''altra consegna in corso: rider null, reason other_delivery_first');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select is(public.my_order_tracking(test_h.o(6)) ->> 'reason' || '|' || coalesce(public.my_order_tracking(test_h.o(6)) ->> 'rider', 'null'),
  'other_delivery_first|null', 'c2: stessa regola per l''altro cliente');
-- l'altra consegna si chiude: la posizione torna visibile
reset role;
update public.orders set status = 'completato', delivered_at = now() where id = test_h.o(6);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is(public.my_order_tracking(test_h.o(5)) ->> 'reason' || '|' || (public.my_order_tracking(test_h.o(5)) -> 'rider' ->> 'recorded_at'), null,
  'consegna precedente chiusa: posizione di nuovo visibile');
select is((public.my_order_tracking(test_h.o(5)) -> 'rider' ->> 'recorded_at') is not null, true, 'consegna precedente chiusa: lat');
-- un ordine del rider in altro stato (pronto) non conta come consegna in corso
reset role;
update public.orders set status = 'pronto', delivered_at = null where id = test_h.o(6);
set local role authenticated;
select is((public.my_order_tracking(test_h.o(5)) -> 'rider' ->> 'recorded_at') is not null, true, 'altro ordine del rider solo pronto: posizione visibile');
-- un altro ordine in consegna dello STESSO cliente con lo stesso rider non conta (B5)
reset role;
update public.orders set type = 'delivery', status = 'in_consegna', rider_id = '00000000-0000-0000-0001-0000000000a1' where id = test_h.o(3); -- FIXTURE
set local role authenticated;
select is((public.my_order_tracking(test_h.o(5)) -> 'rider' ->> 'recorded_at') is not null, true, 'due consegne dello stesso cliente con lo stesso rider: posizione visibile');
select is(coalesce(public.my_order_tracking(test_h.o(5)) ->> 'reason', 'null'), 'null', 'due consegne dello stesso cliente: reason null');
-- con in più l'ordine di un altro cliente (o6) torna other_delivery_first
reset role;
update public.orders set status = 'in_consegna' where id = test_h.o(6);
set local role authenticated;
select is(public.my_order_tracking(test_h.o(5)) ->> 'reason', 'other_delivery_first', 'più l''ordine di un altro cliente: other_delivery_first');
reset role;
update public.orders set type = 'pickup', status = 'nuovo', rider_id = null where id = test_h.o(3);
update public.orders set status = 'pronto' where id = test_h.o(6);
set local role authenticated;
-- ripristino: o6 di nuovo in consegna con a2
reset role;
update public.orders set status = 'in_consegna', rider_id = '00000000-0000-0000-0001-0000000000a2' where id = test_h.o(6);
insert into public.rider_locations (order_id, rider_id, lat, lng, recorded_at) values (test_h.o(6), '00000000-0000-0000-0001-0000000000a2', 40.30, 18.12, now())
  on conflict (order_id) do update set rider_id = excluded.rider_id, lat = excluded.lat, lng = excluded.lng; -- FIXTURE

-- ===========================================================================
-- rider_locations: il cliente non legge più la tabella; rider, staff della sede, admin sì
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is((select count(*)::int from public.rider_locations), 0, 'c1: nessuna lettura diretta di rider_locations (nemmeno del proprio ordine)');
select is((public.my_order_tracking(test_h.o(5)) -> 'rider' ->> 'recorded_at') is not null, true, 'c1: la stessa posizione arriva da my_order_tracking');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select is((select count(*)::int from public.rider_locations), 0, 'c2: nessuna lettura diretta');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is((select array_agg(order_id) from public.rider_locations), array[test_h.o(5)], 'a1: legge la riga della propria consegna');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select is((select array_agg(order_id) from public.rider_locations), array[test_h.o(6)], 'a2: legge solo la propria');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is((select count(*)::int from public.rider_locations), 2, 'staff di Lequile: legge le posizioni della sede');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select is((select count(*)::int from public.rider_locations), 0, 'staff di Lecce: nessuna');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is((select count(*)::int from public.rider_locations), 2, 'admin: tutte');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'rider_locations'), 1, 'rider_locations: una sola policy');
select ok((select qual !~ 'user_id' from pg_policies where schemaname = 'public' and tablename = 'rider_locations' and policyname = 'rider_locations_select'),
  'rider_locations_select: nessun ramo sul cliente dell''ordine');

-- ===========================================================================
-- loyalty_program
-- ===========================================================================
reset role;
insert into public.loyalty_rules (id, mode, points_per_unit, category_ids, active) values
  ('00000000-0000-0000-000a-000000000001', 'per_item', 5, array['00000000-0000-0000-0007-000000000003']::uuid[], false);
insert into public.rewards (id, name, points_cost, active) values
  ('00000000-0000-0000-0006-000000000001', 'Bibita in omaggio', 100, true),
  ('00000000-0000-0000-0006-000000000002', 'Patatine gratis', 50, true),
  ('00000000-0000-0000-0006-000000000003', 'Vecchio premio', 10, false),
  ('00000000-0000-0000-0006-000000000004', 'Amaro', 100, true);
set local role anon;
select is(public.loyalty_program(), jsonb_build_object('rule', null, 'rewards', jsonb_build_array(
    jsonb_build_object('id', '00000000-0000-0000-0006-000000000002', 'name', 'Patatine gratis', 'points_cost', 50),
    jsonb_build_object('id', '00000000-0000-0000-0006-000000000004', 'name', 'Amaro', 'points_cost', 100),
    jsonb_build_object('id', '00000000-0000-0000-0006-000000000001', 'name', 'Bibita in omaggio', 'points_cost', 100))),
  'anon, nessuna regola attiva: rule null (la regola inattiva non compare); premi attivi per punti e nome, inattivi esclusi');
reset role;
insert into public.loyalty_rules (id, mode, points_per_unit, category_ids, active) values
  ('00000000-0000-0000-000a-000000000002', 'per_euro', 1.5,
   array['00000000-0000-0000-0007-000000000001', '00000000-0000-0000-0007-000000000002']::uuid[], true);
set local role anon;
select is(public.loyalty_program() -> 'rule', '{"mode":"per_euro","points_per_unit":1.5,"categories":["Bevande","Panini"]}'::jsonb,
  'anon: regola attiva con modalità, valore e nomi delle categorie (per nome), senza id');
select ok(public.loyalty_program()::text !~ '000a-', 'nessun id di regola nel risultato');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is(public.loyalty_program() -> 'rule' ->> 'mode', 'per_euro', 'cliente: stessa regola');
set local request.jwt.claim.sub = '';
select is(public.loyalty_program() -> 'rule' ->> 'mode', 'per_euro', 'authenticated senza utente: stessa regola (dato pubblico)');
reset role;
update public.loyalty_rules set category_ids = null where id = '00000000-0000-0000-000a-000000000002';
set local role anon;
select is(public.loyalty_program() -> 'rule', '{"mode":"per_euro","points_per_unit":1.5,"categories":null}'::jsonb, 'tutte le categorie: categories null');
reset role;
update public.loyalty_rules set active = false;
update public.rewards set active = false;
set local role anon;
select is(public.loyalty_program(), '{"rule":null,"rewards":[]}'::jsonb, 'nessuna regola e nessun premio attivo: rule null, rewards []');
reset role;

-- ===========================================================================
-- public_campaigns / public_campaign
-- ===========================================================================
set local app.settings.promo_images_base_url = 'https://img.example/promo/';
insert into public.campaigns (id, kind, title, body, image_url, deep_link, segment, status, send_started_at, sent_at, recipients_count, created_by) values
  (test_h.cmp(1), 'promotion', 'Bozza', 'b', null, null, '{"type":"all"}', 'draft', null, null, 0, '00000000-0000-0000-0001-0000000000ad'),
  (test_h.cmp(2), 'promotion', 'Programmata', 'b', null, null, '{"type":"all"}', 'scheduled', null, null, 0, '00000000-0000-0000-0001-0000000000ad'),
  (test_h.cmp(3), 'promotion', 'Annullata', 'b', null, null, '{"type":"all"}', 'cancelled', now() - interval '1 hour', null, 3, '00000000-0000-0000-0001-0000000000ad'),
  (test_h.cmp(4), 'info', 'Vecchia', 'b', null, null, '{"type":"all"}', 'sent', now() - interval '31 days', now() - interval '31 days', 9, '00000000-0000-0000-0001-0000000000ad'),
  (test_h.cmp(5), 'promotion', 'Inviata', 'Due panini al prezzo di uno', 'https://img.example/promo/a.png',
   'hamburgeria://menu?location=00000000-0000-0000-0002-000000000001', '{"type":"consented","location_id":"00000000-0000-0000-0002-000000000001"}',
   'sent', now() - interval '1 day', now() - interval '1 day' + interval '2 minutes', 42, '00000000-0000-0000-0001-0000000000ad'),
  (test_h.cmp(6), 'info', 'In invio', 'Lunedì chiusi', null, null, '{"type":"all"}', 'sending', now() - interval '1 hour', null, 500, '00000000-0000-0000-0001-0000000000ad'),
  (test_h.cmp(7), 'info', 'Quasi vecchia', 'q', null, null, '{"type":"all"}', 'sent', now() - interval '29 days', now() - interval '29 days', 1, null);

set local role anon;
select is((select string_agg(title, ',' order by ord) from (select title, row_number() over () ord from public.public_campaigns()) x),
  'In invio,Inviata,Quasi vecchia', 'anon: solo inviate o in invio degli ultimi 30 giorni, dalla più recente');
select is((select string_agg(title, ',') from public.public_campaigns(1)), 'In invio', 'limite 1');
select is((select row(id, kind, title, body, image_url, deep_link, sent_at = now() - interval '1 day')::text from public.public_campaigns() where title = 'Inviata'),
  row(test_h.cmp(5), 'promotion', 'Inviata', 'Due panini al prezzo di uno', 'https://img.example/promo/a.png',
      'hamburgeria://menu?location=00000000-0000-0000-0002-000000000001', true)::text,
  'campi pubblici; sent_at = inizio dell''invio');
select is((select sent_at = now() - interval '1 hour' from public.public_campaigns() where title = 'In invio'), true, 'in invio: sent_at = inizio dell''invio');
select throws_ok('select * from public.public_campaigns(0)', 'P0001', 'invalid_request', 'limite 0 -> invalid_request');
select throws_ok('select * from public.public_campaigns(21)', 'P0001', 'invalid_request', 'limite 21 -> invalid_request');
select throws_ok('select * from public.public_campaigns(null)', 'P0001', 'invalid_request', 'limite null -> invalid_request');
select is((select count(*)::int from public.public_campaigns(20)), 3, 'limite 20 ammesso');
select is(public.public_campaign(test_h.cmp(5)),
  jsonb_build_object('id', test_h.cmp(5), 'kind', 'promotion', 'title', 'Inviata', 'body', 'Due panini al prezzo di uno',
                     'image_url', 'https://img.example/promo/a.png', 'deep_link', 'hamburgeria://menu?location=00000000-0000-0000-0002-000000000001',
                     'sent_at', now() - interval '1 day'),
  'public_campaign: solo i campi pubblici (niente segmento, conteggi, autore, stato)');
select is(public.public_campaign(test_h.cmp(6)) ->> 'title', 'In invio', 'public_campaign: campagna in invio');
select throws_ok(format('select public.public_campaign(%L)', test_h.cmp(n)), 'P0001', 'campaign_not_found', 'public_campaign: ' || t || ' -> campaign_not_found')
  from (values (1, 'bozza'), (2, 'programmata'), (3, 'annullata'), (4, 'più vecchia di 30 giorni'), (99, 'inesistente')) v(n, t);
select throws_ok('select public.public_campaign(null)', 'P0001', 'campaign_not_found', 'public_campaign: id null -> campaign_not_found');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is((select count(*)::int from public.public_campaigns()), 3, 'cliente: stesse campagne');
select is((select count(*)::int from public.public_campaigns() c
             where (select array_agg(k order by k) from jsonb_object_keys(to_jsonb(c)) k) <> array['body', 'deep_link', 'id', 'image_url', 'kind', 'sent_at', 'title']
                or (to_jsonb(c) - 'id' - 'sent_at')::text ~ '(consented|location_id|"42"|"500")'), 0,
  'nessun segmento, conteggio, autore o stato nell''elenco (id e date esclusi dal controllo: contengono cifre casuali)');
select is(public.public_campaign(test_h.cmp(5)) ?| array['segment', 'recipients_count', 'created_by', 'status', 'skipped_recent'], false,
  'public_campaign: nessuna chiave interna');
set local request.jwt.claim.sub = '';
select is((select count(*)::int from public.public_campaigns()), 3, 'authenticated senza utente: stesse campagne');
reset role;
select ok(not has_function_privilege('service_role', f, 'execute'), f || ': service_role senza EXECUTE')
  from unnest(array['public.my_orders(integer, timestamptz, uuid)', 'public.my_order(uuid)', 'public.my_order_tracking(uuid)',
                    'public.loyalty_program()', 'public.public_campaigns(integer)', 'public.public_campaign(uuid)']) f;

select * from finish();
rollback;
