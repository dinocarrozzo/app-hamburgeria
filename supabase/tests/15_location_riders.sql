begin;
create extension if not exists pgtap;
select plan(24);

-- ===========================================================================
-- Elenco dei rider per il pannello (0017): location_riders().
-- Prefissi UUID: 0001 utenti, 0002 sedi.
-- Sede 1 (Lequile): rider a1 "Bruno Bianchi", a2 senza nome; staff e1.
-- Sede 2 (Lecce): rider a3 "Carla Verdi"; staff e2.
-- Altri: cliente c1, admin ad.
-- ===========================================================================
insert into public.locations (id, name, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes) values
  ('00000000-0000-0000-0002-000000000001', 'Lequile', '{}', true, true, 2.00, 30),
  ('00000000-0000-0000-0002-000000000002', 'Lecce',   '{}', true, true, 1.00, 30);

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0001-0000000000c1', 'c1@x.it', '{"full_name":"Mario Rossi"}'),
  ('00000000-0000-0000-0001-0000000000a1', 'r1@x.it', '{"full_name":"Bruno Bianchi"}'),
  ('00000000-0000-0000-0001-0000000000a2', 'r2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a3', 'r3@x.it', '{"full_name":"Carla Verdi"}'),
  ('00000000-0000-0000-0001-0000000000e1', 'e1@x.it', '{"full_name":"Staff Uno"}'),
  ('00000000-0000-0000-0001-0000000000e2', 'e2@x.it', '{"full_name":"Staff Due"}'),
  ('00000000-0000-0000-0001-0000000000ad', 'ad@x.it', '{"full_name":"Admin"}');
update public.profiles set phone = '333 0000000', email = 'privato@x.it';
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000001'
 where id in ('00000000-0000-0000-0001-0000000000a1', '00000000-0000-0000-0001-0000000000a2');
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000002' where id = '00000000-0000-0000-0001-0000000000a3';
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000e1';
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000002' where id = '00000000-0000-0000-0001-0000000000e2';
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0001-0000000000ad';

create schema test_h;
grant usage on schema test_h to authenticated, anon;
-- elenco come testo: "<ultime 2 cifre dell'id>|<nome o ->|<sede 1/2>" in ordine di uscita
create function test_h.lr() returns text language sql as $$
  select coalesce(string_agg(right(r.id::text, 2) || '|' || coalesce(r.full_name, '-') || '|' || right(r.location_id::text, 1), ',' order by r.ord), '')
    from (select l.*, row_number() over () ord from public.location_riders() l) r
$$;
grant execute on all functions in schema test_h to authenticated, anon;

-- ===========================================================================
-- Catalogo e ACL
-- ===========================================================================
select has_function('public', 'location_riders', array[]::text[], 'location_riders() esiste');
select ok((select prosecdef and 'search_path=""' = any(proconfig) and provolatile = 's' from pg_proc where oid = 'public.location_riders()'::regprocedure),
  'location_riders: security definer, stable, search_path vuoto');
select is((select proacl::text from pg_proc where oid = 'public.location_riders()'::regprocedure), '{postgres=X/postgres,authenticated=X/postgres}',
  'location_riders: EXECUTE solo a authenticated (niente PUBLIC/anon/service_role)');
select is(pg_get_function_result('public.location_riders()'::regprocedure),
  'TABLE(id uuid, full_name text, location_id uuid)',
  'location_riders: colonne esatte (niente telefono, email, ruolo)');

-- ===========================================================================
-- Matrice di autorizzazione
-- ===========================================================================
set local role anon;
select throws_ok('select * from public.location_riders()', '42501', 'permission denied for function location_riders', 'anon: negato');

set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok('select * from public.location_riders()', 'P0001', 'not_authenticated', 'senza sessione: not_authenticated');

set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok('select * from public.location_riders()', 'P0001', 'forbidden', 'cliente: forbidden');

set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok('select * from public.location_riders()', 'P0001', 'forbidden', 'rider: forbidden (anche per i colleghi della sua sede)');

set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is(test_h.lr(), 'a1|Bruno Bianchi|1,a2|-|1', 'staff sede 1: solo i rider della sua sede, per nome (senza nome in fondo)');
select is((select count(*)::int from public.location_riders() where location_id <> '00000000-0000-0000-0002-000000000001'), 0, 'staff sede 1: nessun rider di altre sedi');
select is((select count(*)::int from public.location_riders() where id in ('00000000-0000-0000-0001-0000000000e1', '00000000-0000-0000-0001-0000000000c1')), 0, 'staff sede 1: niente staff né clienti');

set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select is(test_h.lr(), 'a3|Carla Verdi|2', 'staff sede 2: solo il rider di Lecce');

set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is(test_h.lr(), 'a1|Bruno Bianchi|1,a3|Carla Verdi|2,a2|-|1', 'admin: tutti i rider di tutte le sedi');
select is((select count(*)::int from public.location_riders() where id = '00000000-0000-0000-0001-0000000000ad'), 0, 'admin: non elenca sé stesso né altri ruoli');

-- ===========================================================================
-- Cambi di ruolo e di sede: l'elenco segue lo stato attuale
-- ===========================================================================
reset role;
update public.profiles set location_id = '00000000-0000-0000-0002-000000000002' where id = '00000000-0000-0000-0001-0000000000a2';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is(test_h.lr(), 'a1|Bruno Bianchi|1', 'rider spostato a Lecce: lo staff di Lequile non lo vede più');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select is(test_h.lr(), 'a3|Carla Verdi|2,a2|-|2', 'rider spostato a Lecce: lo staff di Lecce lo vede');

reset role;
update public.profiles set role = 'customer', location_id = null where id = '00000000-0000-0000-0001-0000000000a1';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is(test_h.lr(), 'a3|Carla Verdi|2,a2|-|2', 'ex rider tornato cliente: non compare più');

reset role;
update public.profiles set role = 'customer', location_id = null where id = '00000000-0000-0000-0001-0000000000e1';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok('select * from public.location_riders()', 'P0001', 'forbidden', 'ex staff tornato cliente: forbidden');

-- ===========================================================================
-- Nessuna fuga: le altre colonne di profiles restano inaccessibili; il risultato non contiene
-- telefono né email nemmeno come testo.
-- ===========================================================================
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select is((select count(*)::int from public.location_riders() r where r::text like '%333%' or r::text like '%@%'), 0, 'staff: nessun telefono né email nel risultato');
select is((select count(*)::int from public.profiles where role = 'rider'), 0, 'staff: la RLS di profiles resta invariata (non legge i rider direttamente)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is((select count(*)::int from public.location_riders() r where r::text like '%333%' or r::text like '%@%'), 0, 'admin: nessun telefono né email nel risultato');

-- service_role non ha EXECUTE (coerente con le altre RPC del pannello)
reset role;
select ok(not has_function_privilege('service_role', 'public.location_riders()', 'execute'), 'service_role: nessun EXECUTE');
select ok(not has_function_privilege('anon', 'public.location_riders()', 'execute'), 'anon: nessun EXECUTE');
select ok(has_function_privilege('authenticated', 'public.location_riders()', 'execute'), 'authenticated: EXECUTE (il controllo del ruolo è nel corpo)');

select * from finish();
rollback;
