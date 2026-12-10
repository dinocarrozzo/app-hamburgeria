begin;
create extension if not exists pgtap;
create extension if not exists pgrowlocks; -- solo per verificare i blocchi di riga (FOR UPDATE)
select plan(113);

-- ===========================================================================
-- Fixture (superutente). Prefissi UUID: 0001 utenti, 0002 sedi.
-- r1, r2 rider di Lequile; r3 rider di Lecce; e1 staff Lequile; e2 staff Lecce; ad admin;
-- c1 cliente. now() è fisso nella transazione.
-- ===========================================================================
insert into public.locations (id, name, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes) values
  ('00000000-0000-0000-0002-000000000001', 'Lequile', '{}', true, true, 2.00, 30),
  ('00000000-0000-0000-0002-000000000002', 'Lecce',   '{}', true, true, 1.00, 30);

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0001-0000000000c1', 'c1@x.it', '{}'),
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

create schema test_h;
grant usage on schema test_h to authenticated, anon;
-- letture da superutente (ignorano RLS)
create function test_h.open_shift(p_rider uuid) returns uuid language sql stable security definer as
$$ select id from public.rider_shifts where rider_id = p_rider and ended_at is null $$;
create function test_h.n_shifts(p_rider uuid) returns bigint language sql stable security definer as
$$ select count(*) from public.rider_shifts where rider_id = p_rider $$;
create function test_h.n_open() returns bigint language sql stable security definer as
$$ select count(*) from public.rider_shifts where ended_at is null $$;
create function test_h.shift_row(p_id uuid) returns text language sql stable security definer as
$$ select rider_id::text || '|' || location_id::text || '|' || (started_at = now())::text || '|' || coalesce((ended_at = now())::text, 'null')
     from public.rider_shifts where id = p_id $$;
grant execute on all functions in schema test_h to authenticated, anon;

-- ===========================================================================
-- Catalogo
-- ===========================================================================
select ok('rider' = any(enum_range(null::public.user_role)::text[]), 'user_role contiene rider');
select is(enum_range(null::public.user_role)::text, '{customer,staff,admin,rider}', 'user_role: valori nell''ordine atteso');
select has_table('public', 'rider_shifts', 'tabella rider_shifts');
select is((select relrowsecurity from pg_class where oid = 'public.rider_shifts'::regclass), true, 'RLS abilitata su rider_shifts');
select columns_are('public', 'rider_shifts', array['id', 'rider_id', 'location_id', 'started_at', 'ended_at'], 'rider_shifts: colonne esatte');
select col_not_null('public', 'rider_shifts', 'location_id', 'rider_shifts.location_id not null');
select col_not_null('public', 'rider_shifts', 'started_at', 'rider_shifts.started_at not null');
select col_default_is('public', 'rider_shifts', 'started_at', 'now()', 'rider_shifts.started_at default now()');
select fk_ok('public', 'rider_shifts', 'rider_id', 'auth', 'users', 'id', 'rider_shifts.rider_id -> auth.users');
select fk_ok('public', 'rider_shifts', 'location_id', 'public', 'locations', 'id', 'rider_shifts.location_id -> locations');
select ok(exists (select 1 from pg_indexes where schemaname = 'public' and tablename = 'rider_shifts'
                   and indexdef ~ '^CREATE UNIQUE INDEX .* \(rider_id\) WHERE \(ended_at IS NULL\)$'),
  'indice univoco parziale: un solo turno aperto per rider');

select ok((select prosecdef and 'search_path=""' = any(proconfig) from pg_proc where oid = f::regprocedure), f || ': security definer e search_path vuoto')
  from unnest(array['public.start_shift()', 'public.end_shift()', 'public.close_shift(uuid)', 'public.can_register_push_app(text)']) f;
select is((select proacl::text from pg_proc where oid = f::regprocedure), '{postgres=X/postgres,authenticated=X/postgres}',
  f || ': EXECUTE solo a authenticated (niente PUBLIC/anon/service_role)')
  from unnest(array['public.start_shift()', 'public.end_shift()', 'public.close_shift(uuid)', 'public.can_register_push_app(text)']) f;
select is((select prorettype::regtype::text from pg_proc where oid = f::regprocedure), r, f || ' restituisce ' || r)
  from (values ('public.start_shift()', 'uuid'), ('public.end_shift()', 'void'), ('public.close_shift(uuid)', 'void')) v(f, r);
select is((select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname = f), 1::bigint, f || ': una sola funzione (nessun overload)')
  from unnest(array['start_shift', 'end_shift', 'close_shift', 'can_register_push_app']) f;

select ok(has_table_privilege('authenticated', 'public.rider_shifts', 'select')
      and not has_table_privilege('authenticated', 'public.rider_shifts', 'insert,update,delete,truncate,references,trigger'),
  'authenticated: solo SELECT su rider_shifts');
select ok(not has_table_privilege('anon', 'public.rider_shifts', 'select,insert,update,delete,truncate,references,trigger'), 'anon senza privilegi su rider_shifts');
select is((select count(*) from pg_policies where schemaname = 'public' and tablename = 'rider_shifts' and cmd <> 'SELECT'), 0::bigint,
  'nessuna policy di scrittura su rider_shifts');

-- ===========================================================================
-- Vincolo sede per staff e rider (superutente)
-- ===========================================================================
select throws_ok($$update public.profiles set location_id = null where id = '00000000-0000-0000-0001-0000000000a1'$$, '23514', null,
  'rider senza sede respinto (CHECK)');
select throws_ok($$update public.profiles set role = 'rider' where id = '00000000-0000-0000-0001-0000000000c1'$$, '23514', null,
  'cliente promosso rider senza sede respinto (CHECK)');
select throws_ok($$update public.profiles set location_id = null where id = '00000000-0000-0000-0001-0000000000e1'$$, '23514', null,
  'staff senza sede ancora respinto (CHECK)');
select lives_ok($$update public.profiles set location_id = null where id = '00000000-0000-0000-0001-0000000000ad'$$, 'admin senza sede ammesso');
select is((select count(*) from pg_constraint where conrelid = 'public.profiles'::regclass and contype = 'c'), 1::bigint,
  'profiles: un solo CHECK (quello vecchio sostituito, non affiancato)');

-- ===========================================================================
-- Helper di ruolo: il rider non è staff né admin
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is(public.staff_location(), null::uuid, 'rider: staff_location() è NULL');
select is(public.is_admin(), false, 'rider: is_admin() è falso');

-- can_register_push_app: rider -> solo ruolo rider
select is(public.can_register_push_app(a), e, 'rider: can_register_push_app(' || a || ') = ' || e)
  from (values ('customer', true), ('staff', false), ('rider', true)) v(a, e);
select lives_ok($$select public.register_push_token('tok-r1-rider', 'android', 'rider')$$, 'rider: register_push_token app=rider');
select throws_ok($$select public.register_push_token('tok-r1-staff', 'android', 'staff')$$, 'P0001', 'forbidden', 'rider: register_push_token app=staff -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is(public.can_register_push_app('rider'), false, 'cliente: can_register_push_app(rider) = false');
select throws_ok($$select public.register_push_token('tok-c1-rider', 'android', 'rider')$$, 'P0001', 'forbidden', 'cliente: token rider -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is(public.can_register_push_app('rider'), false, 'staff: can_register_push_app(rider) = false');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is(public.can_register_push_app('rider'), false, 'admin: can_register_push_app(rider) = false');
set local request.jwt.claim.sub = '';
select is(public.can_register_push_app('rider'), false, 'senza sessione: can_register_push_app(rider) = false');
reset role;
select is((select count(*) from public.push_tokens where token = 'tok-r1-rider' and app = 'rider'
            and user_id = '00000000-0000-0000-0001-0000000000a1'), 1::bigint, 'token rider del rider salvato');

-- ===========================================================================
-- start_shift / end_shift / close_shift: anon e senza sessione
-- ===========================================================================
set local role anon;
select throws_ok($$select public.start_shift()$$, '42501', 'permission denied for function start_shift', 'anon: start_shift negato');
select throws_ok($$select public.end_shift()$$, '42501', 'permission denied for function end_shift', 'anon: end_shift negato');
select throws_ok($$select public.close_shift('00000000-0000-0000-0001-0000000000a1')$$, '42501', 'permission denied for function close_shift', 'anon: close_shift negato');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok($$select public.start_shift()$$, 'P0001', 'not_authenticated', 'senza sessione: start_shift -> not_authenticated');
select throws_ok($$select public.end_shift()$$, 'P0001', 'not_authenticated', 'senza sessione: end_shift -> not_authenticated');
select throws_ok($$select public.close_shift('00000000-0000-0000-0001-0000000000a1')$$, 'P0001', 'not_authenticated', 'senza sessione: close_shift -> not_authenticated');

-- start_shift: solo il ruolo rider
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok($$select public.start_shift()$$, 'P0001', 'forbidden', 'cliente: start_shift -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok($$select public.start_shift()$$, 'P0001', 'forbidden', 'staff: start_shift -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok($$select public.start_shift()$$, 'P0001', 'forbidden', 'admin: start_shift -> forbidden');
select is(test_h.n_open(), 0::bigint, 'nessun turno creato dai tentativi negati');

-- rider r1 apre il turno
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
create temp table r1_first on commit drop as select public.start_shift() as id;
select is((select id from r1_first), test_h.open_shift('00000000-0000-0000-0001-0000000000a1'), 'rider r1: start_shift restituisce l''id del turno aperto');
select is(test_h.shift_row(test_h.open_shift('00000000-0000-0000-0001-0000000000a1')),
  '00000000-0000-0000-0001-0000000000a1|00000000-0000-0000-0002-000000000001|true|null', 'turno r1: rider, sede del profilo, iniziato ora, aperto');
reset role;
select is((select 'For Update' = any(r.modes) from pgrowlocks('public.profiles') r join public.profiles p on p.ctid = r.locked_row
            where p.id = '00000000-0000-0000-0001-0000000000a1'), true, 'start_shift blocca la riga del profilo (FOR UPDATE: serializza due avvii)');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok($$select public.start_shift()$$, 'P0001', 'shift_already_open', 'rider r1: secondo start_shift -> shift_already_open');
select is(test_h.n_shifts('00000000-0000-0000-0001-0000000000a1'), 1::bigint, 'r1: sempre un solo turno');

-- r2 e r3 aprono il loro turno
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select lives_ok($$select public.start_shift()$$, 'rider r2: start_shift');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a3';
select lives_ok($$select public.start_shift()$$, 'rider r3 (Lecce): start_shift');
select is(test_h.shift_row(test_h.open_shift('00000000-0000-0000-0001-0000000000a3')),
  '00000000-0000-0000-0001-0000000000a3|00000000-0000-0000-0002-000000000002|true|null', 'turno r3 sulla sede Lecce');

-- ===========================================================================
-- RLS di lettura e nessuna scrittura diretta
-- ===========================================================================
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is((select array_agg(rider_id) from public.rider_shifts), array['00000000-0000-0000-0001-0000000000a1'::uuid], 'rider r1 vede solo il proprio turno');
select throws_ok($$insert into public.rider_shifts (rider_id, location_id) values ('00000000-0000-0000-0001-0000000000a1', '00000000-0000-0000-0002-000000000001')$$,
  '42501', 'permission denied for table rider_shifts', 'rider: INSERT diretto negato');
select throws_ok($$update public.rider_shifts set ended_at = now()$$, '42501', 'permission denied for table rider_shifts', 'rider: UPDATE diretto negato');
select throws_ok($$delete from public.rider_shifts$$, '42501', 'permission denied for table rider_shifts', 'rider: DELETE diretto negato');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is((select array_agg(rider_id order by rider_id) from public.rider_shifts),
  array['00000000-0000-0000-0001-0000000000a1', '00000000-0000-0000-0001-0000000000a2']::uuid[], 'staff Lequile vede i turni della sua sede');
select throws_ok($$update public.rider_shifts set ended_at = now()$$, '42501', 'permission denied for table rider_shifts', 'staff: UPDATE diretto negato');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select is((select array_agg(rider_id) from public.rider_shifts), array['00000000-0000-0000-0001-0000000000a3'::uuid], 'staff Lecce vede solo i turni di Lecce');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is((select count(*) from public.rider_shifts), 3::bigint, 'admin vede tutti i turni');
select throws_ok($$delete from public.rider_shifts$$, '42501', 'permission denied for table rider_shifts', 'admin: DELETE diretto negato');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is((select count(*) from public.rider_shifts), 0::bigint, 'cliente non vede turni');
reset role;
set local role anon;
select throws_ok($$select count(*) from public.rider_shifts$$, '42501', 'permission denied for table rider_shifts', 'anon: SELECT negata');
reset role;
select is(test_h.n_open(), 3::bigint, 'i tentativi di scrittura diretta non hanno cambiato nulla');

-- ===========================================================================
-- end_shift
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok($$select public.end_shift()$$, 'P0001', 'no_open_shift', 'cliente: end_shift -> no_open_shift');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok($$select public.end_shift()$$, 'P0001', 'no_open_shift', 'staff: end_shift -> no_open_shift (non chiude turni altrui)');
select is(test_h.n_open(), 3::bigint, 'end_shift di chi non ha turni non chiude nulla');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
create temp table r1_shift on commit drop as select test_h.open_shift('00000000-0000-0000-0001-0000000000a1') as id;
select lives_ok($$select public.end_shift()$$, 'rider r1: end_shift');
select is(test_h.shift_row((select id from r1_shift)),
  '00000000-0000-0000-0001-0000000000a1|00000000-0000-0000-0002-000000000001|true|true', 'turno r1 chiuso adesso');
reset role;
-- Il FOR UPDATE del turno non è osservabile con pgrowlocks dopo l'UPDATE di una riga inserita nella
-- stessa transazione (resta solo "For Key Share"): si verifica il sorgente; il comportamento fra due
-- sessioni (claim_delivery in attesa di end_shift) è provato in scripts/e2e-sql.sh.
select ok((select prosrc ~* 'from\s+public\.rider_shifts\s[^;]*ended_at\s+is\s+null\s+for\s+update' from pg_proc where oid = f::regprocedure),
  f || ': SELECT ... FOR UPDATE del turno aperto (sorgente)')
  from unnest(array['public.end_shift()', 'public.close_shift(uuid)']) f;
select ok((select regexp_instr(prosrc, 'staff_location\(\)\s*=\s*v_location') between 1 and regexp_instr(prosrc, 'for\s+update') from pg_proc
            where oid = 'public.close_shift(uuid)'::regprocedure),
  'close_shift: controlla la sede del turno prima di bloccarlo');
select ok((select prosrc ~* 'from\s+public\.rider_shifts\s+s\s+where\s+s\.id\s*=\s*v_shift_id\s+and\s+s\.ended_at\s+is\s+null\s+for\s+update' from pg_proc
            where oid = 'public.close_shift(uuid)'::regprocedure),
  'close_shift: blocca proprio il turno letto e autorizzato (per id), non un turno aperto nel frattempo (M7)');
select is(test_h.open_shift('00000000-0000-0000-0001-0000000000a2') is not null, true, 'end_shift di r1 non tocca il turno di r2');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok($$select public.end_shift()$$, 'P0001', 'no_open_shift', 'rider r1: secondo end_shift -> no_open_shift');
select isnt(public.start_shift(), (select id from r1_shift), 'rider r1: nuovo turno dopo la chiusura (id diverso)');
select is(test_h.n_shifts('00000000-0000-0000-0001-0000000000a1'), 2::bigint, 'r1: due turni, uno chiuso e uno aperto');

-- ===========================================================================
-- close_shift (staff della sede del rider o admin)
-- ===========================================================================
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok($$select public.close_shift('00000000-0000-0000-0001-0000000000a1')$$, 'P0001', 'forbidden', 'cliente: close_shift -> forbidden');
select throws_ok($$select public.close_shift('00000000-0000-0000-0001-0000000000ff')$$, 'P0001', 'forbidden', 'cliente: close_shift di un utente inesistente -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select throws_ok($$select public.close_shift('00000000-0000-0000-0001-0000000000a1')$$, 'P0001', 'forbidden', 'rider r2: close_shift del collega -> forbidden');
select throws_ok($$select public.close_shift('00000000-0000-0000-0001-0000000000a2')$$, 'P0001', 'forbidden', 'rider r2: close_shift di se stesso -> forbidden (usa end_shift)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select throws_ok($$select public.close_shift('00000000-0000-0000-0001-0000000000a1')$$, 'P0001', 'forbidden', 'staff Lecce: close_shift di un rider di Lequile -> forbidden');
select throws_ok($$select public.close_shift('00000000-0000-0000-0001-0000000000a2')$$, 'P0001', 'forbidden', 'staff Lecce: close_shift di r2 (Lequile) -> forbidden');
select is(test_h.n_open(), 3::bigint, 'i tentativi negati non chiudono turni');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok($$select public.close_shift('00000000-0000-0000-0001-0000000000a2')$$, 'staff Lequile chiude il turno di r2');
select is(test_h.open_shift('00000000-0000-0000-0001-0000000000a2'), null::uuid, 'r2 non ha più turni aperti');
select is((select count(*) from public.rider_shifts where rider_id = '00000000-0000-0000-0001-0000000000a2' and ended_at = now()), 1::bigint,
  'turno di r2 chiuso adesso (visibile allo staff)');
select throws_ok($$select public.close_shift('00000000-0000-0000-0001-0000000000a2')$$, 'P0001', 'no_open_shift', 'staff Lequile: r2 senza turno -> no_open_shift');
select throws_ok($$select public.close_shift('00000000-0000-0000-0001-0000000000a3')$$, 'P0001', 'forbidden', 'staff Lequile: rider di Lecce -> forbidden');
select throws_ok($$select public.close_shift(null)$$, 'P0001', 'forbidden', 'staff: close_shift(null) -> forbidden');
select throws_ok($$select public.close_shift('00000000-0000-0000-0001-0000000000c1')$$, 'P0001', 'forbidden',
  'staff Lequile: un cliente (non rider della sede) -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select throws_ok($$select public.close_shift('00000000-0000-0000-0001-0000000000a2')$$, 'P0001', 'forbidden',
  'staff Lecce: rider di Lequile senza turno -> forbidden (non rivela se il turno esiste)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok($$select public.close_shift('00000000-0000-0000-0001-0000000000a3')$$, 'admin chiude il turno di r3 (Lecce)');
select is(test_h.open_shift('00000000-0000-0000-0001-0000000000a3'), null::uuid, 'r3 non ha più turni aperti');
select throws_ok($$select public.close_shift('00000000-0000-0000-0001-0000000000a3')$$, 'P0001', 'no_open_shift', 'admin: r3 senza turno -> no_open_shift');
select throws_ok($$select public.close_shift(null)$$, 'P0001', 'no_open_shift', 'admin: close_shift(null) -> no_open_shift');
select is(test_h.open_shift('00000000-0000-0000-0001-0000000000a1') is not null, true, 'il turno di r1 resta aperto');

-- ===========================================================================
-- cambio di ruolo: chi non è più rider perde i token rider (trigger di 0006)
-- ===========================================================================
reset role;
update public.profiles set role = 'customer' where id = '00000000-0000-0000-0001-0000000000a1';
select is((select count(*) from public.push_tokens where token = 'tok-r1-rider'), 0::bigint, 'rider retrocesso a cliente: token rider cancellati');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok($$select public.start_shift()$$, 'P0001', 'forbidden', 'ex rider: start_shift -> forbidden');
select lives_ok($$select public.end_shift()$$, 'ex rider: può ancora chiudere il proprio turno rimasto aperto');
reset role;

select * from finish();
rollback;
