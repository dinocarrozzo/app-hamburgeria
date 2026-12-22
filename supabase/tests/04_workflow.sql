begin;
create extension if not exists pgtap;
create extension if not exists pgrowlocks; -- solo per verificare il blocco FOR UPDATE della riga dell'ordine
select plan(279);

-- 0029: place_order accoda ora anche 'order_received' (coperto da 25_order_received_push.sql). Questo file
-- verifica i soli flussi del workflow e conta le righe outbox: il trigger di test scarta quelle righe.
create function pg_temp.drop_order_received() returns trigger language plpgsql as $f$ begin return null; end $f$;
create trigger zz_test_drop_order_received before insert on public.notifications_outbox
  for each row when (new.kind = 'order_received') execute function pg_temp.drop_order_received();

-- ===========================================================================
-- Fixture (superutente). Prefissi UUID: 0001 utenti, 0002 sedi, 0003 prodotti,
-- 0007 categorie, 0009 chiavi di idempotenza (= numero dell'ordine di test).
-- Gli ordini nascono solo da place_order (come cliente); now() è fisso nella transazione.
-- ===========================================================================
insert into public.locations (id, name, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes) values
  ('00000000-0000-0000-0002-000000000001', 'Lequile', '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true,  true,  2.00, 30),
  ('00000000-0000-0000-0002-000000000002', 'Lecce',   '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', false, false, 0.00, 30),
  ('00000000-0000-0000-0002-000000000003', 'Terza',   '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true,  true,  1.00, 30);
insert into public.categories (id, name) values ('00000000-0000-0000-0007-000000000001', 'Contorni');
insert into public.products (id, category_id, name, base_price) values
  ('00000000-0000-0000-0003-000000000001', '00000000-0000-0000-0007-000000000001', 'Patatine', 3.00);
insert into public.location_products (location_id, product_id) values
  ('00000000-0000-0000-0002-000000000001', '00000000-0000-0000-0003-000000000001'),
  ('00000000-0000-0000-0002-000000000003', '00000000-0000-0000-0003-000000000001');

-- c1..c5 clienti, e1 staff Lequile, e2 staff Lecce, ad admin
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0001-0000000000c1', 'c1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000c2', 'c2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000c3', 'c3@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000c4', 'c4@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000c5', 'c5@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000c6', 'c6@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000c7', 'c7@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000e1', 'e1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000e2', 'e2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000ad', 'ad@x.it', '{}');
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000e1';
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000002' where id = '00000000-0000-0000-0001-0000000000e2';
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0001-0000000000ad';
-- c4: cliente con location_id "stray" su Lequile (non deve contare come staff)
update public.profiles set location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000c4';

-- ---------------------------------------------------------------------------
-- Helper di test (schema della transazione, annullato col rollback)
-- ---------------------------------------------------------------------------
create schema test_h;
grant usage on schema test_h to authenticated, anon;

create function test_h.k(n int) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0009-' || lpad(n::text, 12, '0'))::uuid $$;

-- crea l'ordine n come utente corrente (role/sub impostati dal chiamante)
create function test_h.po(n int, p_type text default 'pickup', p_mode text default 'asap',
  p_req timestamptz default null, p_loc uuid default '00000000-0000-0000-0002-000000000001') returns uuid
language sql as $$
  select public.place_order(test_h.k(n), p_loc, p_type::public.order_type, p_mode::public.time_mode, p_req,
    '333 1234567', null, 'Via Roma 1', null,
    jsonb_build_array(jsonb_build_object('product_id', '00000000-0000-0000-0003-000000000001', 'quantity', 1)))
$$;

-- letture da superutente (security definer): ignorano RLS e privilegi del ruolo corrente
create function test_h.oid(n int) returns uuid language sql stable security definer as
$$ select id from public.orders where idempotency_key = test_h.k(n) $$;
create function test_h.st(n int) returns text language sql stable security definer as
$$ select status::text from public.orders where idempotency_key = test_h.k(n) $$;
create function test_h.pt(n int) returns timestamptz language sql stable security definer as
$$ select promised_time from public.orders where idempotency_key = test_h.k(n) $$;
-- righe outbox dell'ordine n come 'kind:status' ordinate alfabeticamente
create function test_h.ob(n int) returns text[] language sql stable security definer as $$
  select coalesce(array_agg(kind || ':' || (payload ->> 'status') order by kind || ':' || (payload ->> 'status')), '{}')
    from public.notifications_outbox where payload ->> 'order_id' = test_h.oid(n)::text
$$;
create function test_h.obn(n int) returns bigint language sql stable security definer as
$$ select count(*) from public.notifications_outbox where payload ->> 'order_id' = test_h.oid(n)::text $$;
create function test_h.ob_total() returns bigint language sql stable security definer as
$$ select count(*) from public.notifications_outbox $$;
-- l'unica riga outbox dell'ordine n di tipo p_kind e con quello stato, come {user_id, payload}
create function test_h.ob_row(n int, p_kind text, p_status text) returns jsonb language sql stable security definer as $$
  select jsonb_build_object('user_id', user_id, 'payload', payload)
    from public.notifications_outbox
   where payload ->> 'order_id' = test_h.oid(n)::text and kind = p_kind and payload ->> 'status' = p_status
$$;
create function test_h.expected(n int, p_kind_user uuid, p_status text, p_promised timestamptz, p_mode text) returns jsonb
language sql stable security definer as $$
  select jsonb_build_object('user_id', p_kind_user, 'payload',
    jsonb_build_object('order_id', test_h.oid(n), 'status', p_status, 'promised_time', p_promised, 'time_mode', p_mode))
$$;
create function test_h.enabled(p uuid) returns boolean language sql stable security definer as
$$ select orders_enabled from public.locations where id = p $$;

grant execute on all functions in schema test_h to authenticated, anon;

-- ===========================================================================
-- Catalogo: security definer, search_path vuoto, EXECUTE solo authenticated (interne: nessuno)
-- ===========================================================================
select is((select prosecdef from pg_proc where oid = f::regprocedure), true, f || ' security definer')
  from unnest(array['public.accept_order(uuid,timestamptz)', 'public.set_order_status(uuid,public.order_status)',
    'public.cancel_order(uuid)', 'public.set_promised_time(uuid,timestamptz)', 'public.set_orders_enabled(uuid,boolean)',
    'public.apply_order_cancel(uuid)', 'public.queue_order_notification(uuid,text)']) f;
select ok((select 'search_path=""' = any(proconfig) from pg_proc where oid = f::regprocedure), f || ' search_path vuoto')
  from unnest(array['public.accept_order(uuid,timestamptz)', 'public.set_order_status(uuid,public.order_status)',
    'public.cancel_order(uuid)', 'public.set_promised_time(uuid,timestamptz)', 'public.set_orders_enabled(uuid,boolean)',
    'public.apply_order_cancel(uuid)', 'public.queue_order_notification(uuid,text)', 'public.add_orders_to_realtime_publication()']) f;
select ok((select proacl is not null from pg_proc where oid = f::regprocedure)
      and not exists (select 1 from pg_proc p, aclexplode(p.proacl) a where p.oid = f::regprocedure and a.grantee = 0),
  f || ': nessun EXECUTE a PUBLIC')
  from unnest(array['public.accept_order(uuid,timestamptz)', 'public.set_order_status(uuid,public.order_status)',
    'public.cancel_order(uuid)', 'public.set_promised_time(uuid,timestamptz)', 'public.set_orders_enabled(uuid,boolean)',
    'public.apply_order_cancel(uuid)', 'public.queue_order_notification(uuid,text)', 'public.add_orders_to_realtime_publication()']) f;
select ok(not has_function_privilege('anon', f, 'execute'), 'anon senza EXECUTE su ' || f)
  from unnest(array['public.accept_order(uuid,timestamptz)', 'public.set_order_status(uuid,public.order_status)',
    'public.cancel_order(uuid)', 'public.set_promised_time(uuid,timestamptz)', 'public.set_orders_enabled(uuid,boolean)',
    'public.apply_order_cancel(uuid)', 'public.queue_order_notification(uuid,text)', 'public.add_orders_to_realtime_publication()']) f;
select ok(has_function_privilege('authenticated', f, 'execute'), 'authenticated con EXECUTE su ' || f)
  from unnest(array['public.accept_order(uuid,timestamptz)', 'public.set_order_status(uuid,public.order_status)',
    'public.cancel_order(uuid)', 'public.set_promised_time(uuid,timestamptz)', 'public.set_orders_enabled(uuid,boolean)']) f;
select ok(not has_function_privilege('authenticated', f, 'execute') and not has_function_privilege('service_role', f, 'execute'),
  'authenticated/service_role senza EXECUTE su ' || f)
  from unnest(array['public.apply_order_cancel(uuid)', 'public.queue_order_notification(uuid,text)', 'public.add_orders_to_realtime_publication()']) f;
-- Solo per cancel_order e apply_order_cancel (non verificabili col comportamento: cancel_order
-- chiama apply_order_cancel che riblocca la stessa riga, quindi il modo For Update compare comunque).
-- Commenti (-- e /* */) tolti prima del confronto. Le altre funzioni: test con pgrowlocks più sotto.
select ok((select regexp_replace(regexp_replace(prosrc, '/\*.*?\*/', '', 'g'), '--[^\n]*', '', 'g')
    ~* 'from\s+public\.orders\s+o\s+where\s+o\.id\s*=\s*p_order_id\s+for\s+update\s*;' from pg_proc where oid = f::regprocedure),
  f || ': select ... for update della riga dell''ordine (sorgente senza commenti)')
  from unnest(array['public.cancel_order(uuid)', 'public.apply_order_cancel(uuid)']) f;

-- ===========================================================================
-- Pubblicazione realtime (blocco della migrazione rieseguito)
-- ===========================================================================
select is((select count(*) from pg_publication where pubname = 'supabase_realtime'), 0::bigint,
  'locale: la migrazione non crea la pubblicazione supabase_realtime');
select lives_ok($$select public.add_orders_to_realtime_publication()$$, 'realtime: pubblicazione assente -> nessun errore');
select is((select count(*) from pg_publication where pubname = 'supabase_realtime'), 0::bigint, 'realtime: pubblicazione assente -> nessuna creata');
create publication supabase_realtime;
select lives_ok($$select public.add_orders_to_realtime_publication()$$, 'realtime: pubblicazione vuota -> orders aggiunta');
select is((select array_agg(schemaname || '.' || tablename) from pg_publication_tables where pubname = 'supabase_realtime'),
  array['public.orders'], 'realtime: solo public.orders nella pubblicazione');
select lives_ok($$select public.add_orders_to_realtime_publication()$$, 'realtime: seconda esecuzione idempotente');
select is((select count(*) from pg_publication_tables where pubname = 'supabase_realtime'), 1::bigint, 'realtime: ancora una sola voce');
drop publication supabase_realtime;
create publication supabase_realtime for all tables;
select lives_ok($$select public.add_orders_to_realtime_publication()$$, 'realtime: pubblicazione FOR ALL TABLES -> nessun errore');
select ok(exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'orders'),
  'realtime: FOR ALL TABLES include già orders');
drop publication supabase_realtime;

-- ===========================================================================
-- Ordini di prova (creati come clienti con place_order)
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select lives_ok($$select test_h.po(1, 'delivery')$$, 'ordine 1: c1 delivery asap');
select lives_ok($$select test_h.po(2)$$, 'ordine 2: c1 pickup asap');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select lives_ok($$select test_h.po(3, p_mode => 'scheduled', p_req => now() + interval '2 hours')$$, 'ordine 3: c2 scheduled');
select lives_ok($$select test_h.po(4, p_mode => 'scheduled', p_req => now() + interval '2 hours')$$, 'ordine 4: c2 scheduled');
select lives_ok($$select test_h.po(5, 'delivery', 'scheduled', now() + interval '2 hours')$$, 'ordine 5: c2 delivery scheduled');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c3';
select lives_ok($$select test_h.po(6, p_mode => 'scheduled', p_req => now() + interval '2 hours')$$, 'ordine 6: c3 scheduled');
select lives_ok($$select test_h.po(7)$$, 'ordine 7: c3 pickup asap');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select lives_ok($$select test_h.po(8)$$, 'ordine 8: staff Lecce come cliente a Lequile');
select lives_ok($$select test_h.po(9)$$, 'ordine 9: staff Lecce come cliente a Lequile');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c4';
select lives_ok($$select test_h.po(10, p_loc => '00000000-0000-0000-0002-000000000003')$$, 'ordine 10: c4 alla sede Terza');
select lives_ok($$select test_h.po(11)$$, 'ordine 11: c4 (sede stray Lequile) a Lequile');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c5';
select lives_ok($$select test_h.po(12)$$, 'ordine 12: c5');
select lives_ok($$select test_h.po(13)$$, 'ordine 13: c5');
select lives_ok($$select test_h.po(14)$$, 'ordine 14: c5');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c6';
select lives_ok($$select test_h.po(15, 'delivery')$$, 'ordine 15: c6 delivery asap');
select lives_ok($$select test_h.po(16)$$, 'ordine 16: c6 pickup asap');
select lives_ok($$select test_h.po(17, p_mode => 'scheduled', p_req => now() + interval '2 hours')$$, 'ordine 17: c6 pickup scheduled');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c7';
select lives_ok($$select test_h.po(18, 'delivery', 'scheduled', now() + interval '2 hours')$$, 'ordine 18: c7 delivery scheduled');
select lives_ok($$select test_h.po(19)$$, 'ordine 19: c7 (blocco set_order_status)');
select lives_ok($$select test_h.po(22)$$, 'ordine 22: c7 (blocco set_promised_time)');
select is(test_h.ob_total(), 0::bigint, 'nessuna riga outbox dopo la creazione');

-- ===========================================================================
-- anon: nessuna funzione eseguibile (argomenti costanti: il 42501 viene dalla funzione)
-- ===========================================================================
reset role;
set local role anon;
select throws_ok($$select public.accept_order('00000000-0000-0000-0000-000000000000', now() + interval '1 hour')$$, '42501', null, 'anon: accept_order -> 42501');
select throws_ok($$select public.set_order_status('00000000-0000-0000-0000-000000000000', 'in_preparazione')$$, '42501', null, 'anon: set_order_status -> 42501');
select throws_ok($$select public.cancel_order('00000000-0000-0000-0000-000000000000')$$, '42501', null, 'anon: cancel_order -> 42501');
select throws_ok($$select public.set_promised_time('00000000-0000-0000-0000-000000000000', now() + interval '1 hour')$$, '42501', null, 'anon: set_promised_time -> 42501');
select throws_ok($$select public.set_orders_enabled('00000000-0000-0000-0002-000000000001', false)$$, '42501', null, 'anon: set_orders_enabled -> 42501');
select throws_ok($$select public.apply_order_cancel('00000000-0000-0000-0000-000000000000')$$, '42501', null, 'anon: apply_order_cancel -> 42501');
select throws_ok($$select public.queue_order_notification('00000000-0000-0000-0000-000000000000', 'x')$$, '42501', null, 'anon: queue_order_notification -> 42501');
reset role;

-- ===========================================================================
-- authenticated senza sub; funzioni interne non eseguibili; ordine inesistente
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok(format('select public.accept_order(%L, now() + interval ''1 hour'')', test_h.oid(2)), 'P0001', 'not_authenticated', 'senza sub: accept_order -> not_authenticated');
select throws_ok(format('select public.set_order_status(%L, ''annullato'')', test_h.oid(2)), 'P0001', 'not_authenticated', 'senza sub: set_order_status -> not_authenticated');
select throws_ok(format('select public.cancel_order(%L)', test_h.oid(2)), 'P0001', 'not_authenticated', 'senza sub: cancel_order -> not_authenticated');
select throws_ok(format('select public.set_promised_time(%L, now() + interval ''1 hour'')', test_h.oid(2)), 'P0001', 'not_authenticated', 'senza sub: set_promised_time -> not_authenticated');
select throws_ok($$select public.set_orders_enabled('00000000-0000-0000-0002-000000000001', false)$$, 'P0001', 'not_authenticated', 'senza sub: set_orders_enabled -> not_authenticated');

set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok(format('select public.apply_order_cancel(%L)', test_h.oid(2)), '42501', null, 'staff: apply_order_cancel non eseguibile (42501)');
select throws_ok(format('select public.queue_order_notification(%L, ''order_status'')', test_h.oid(2)), '42501', null, 'staff: queue_order_notification non eseguibile (42501)');
select throws_ok($$select public.accept_order('00000000-0000-0000-0000-000000000000', now() + interval '1 hour')$$, 'P0001', 'order_not_found', 'ordine inesistente: accept_order -> order_not_found');
select throws_ok($$select public.accept_order(null, now() + interval '1 hour')$$, 'P0001', 'order_not_found', 'ordine null: accept_order -> order_not_found');
select throws_ok($$select public.set_order_status('00000000-0000-0000-0000-000000000000', 'in_preparazione')$$, 'P0001', 'order_not_found', 'ordine inesistente: set_order_status -> order_not_found');
select throws_ok($$select public.cancel_order('00000000-0000-0000-0000-000000000000')$$, 'P0001', 'order_not_found', 'ordine inesistente: cancel_order -> order_not_found');
select throws_ok($$select public.set_promised_time('00000000-0000-0000-0000-000000000000', now() + interval '1 hour')$$, 'P0001', 'order_not_found', 'ordine inesistente: set_promised_time -> order_not_found');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c3';
select throws_ok(format('select public.apply_order_cancel(%L)', test_h.oid(7)), '42501', null, 'cliente: apply_order_cancel sul proprio ordine non eseguibile (42501)');
select throws_ok(format('select public.queue_order_notification(%L, ''order_status'')', test_h.oid(7)), '42501', null, 'cliente: queue_order_notification non eseguibile (42501)');

-- ===========================================================================
-- Cliente: solo cancel_order sul proprio ordine 'nuovo'
-- ===========================================================================
select throws_ok(format('select public.accept_order(%L, now() + interval ''20 minutes'')', test_h.oid(7)), 'P0001', 'forbidden', 'cliente: accept_order sul proprio ordine -> forbidden');
select throws_ok(format('select public.set_order_status(%L, ''in_preparazione'')', test_h.oid(7)), 'P0001', 'forbidden', 'cliente: set_order_status -> forbidden');
select throws_ok(format('select public.set_order_status(%L, ''annullato'')', test_h.oid(7)), 'P0001', 'forbidden',
  'cliente: set_order_status(annullato) sul proprio ordine nuovo -> forbidden (guardia prima del ramo annullo)');
select throws_ok(format('select public.set_promised_time(%L, now() + interval ''20 minutes'')', test_h.oid(7)), 'P0001', 'forbidden', 'cliente: set_promised_time -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok(format('select public.cancel_order(%L)', test_h.oid(7)), 'P0001', 'forbidden', 'cliente: cancel_order sull''ordine di un altro -> forbidden');
-- cliente con sede stray (Lequile) su un ordine di Lequile non è staff
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c4';
select throws_ok(format('select public.accept_order(%L, now() + interval ''20 minutes'')', test_h.oid(7)), 'P0001', 'forbidden', 'cliente con sede stray: accept_order -> forbidden');
select throws_ok(format('select public.set_order_status(%L, ''annullato'')', test_h.oid(7)), 'P0001', 'forbidden', 'cliente con sede stray: set_order_status(annullato) -> forbidden');
select throws_ok(format('select public.cancel_order(%L)', test_h.oid(7)), 'P0001', 'forbidden', 'cliente con sede stray: cancel_order altrui -> forbidden');
-- staff di un'altra sede (Review Focus 2)
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select throws_ok(format('select public.accept_order(%L, now() + interval ''20 minutes'')', test_h.oid(7)), 'P0001', 'forbidden', 'staff di Lecce: accept_order su ordine di Lequile -> forbidden');
select is((select count(*) from public.orders where id = test_h.oid(7)), 0::bigint, 'staff di Lecce: l''ordine di Lequile non è visibile (0 righe)');
select throws_ok(format('select public.set_order_status(%L, ''in_preparazione'')', test_h.oid(7)), 'P0001', 'forbidden', 'staff di Lecce: set_order_status -> forbidden');
select throws_ok(format('select public.set_order_status(%L, ''annullato'')', test_h.oid(7)), 'P0001', 'forbidden', 'staff di Lecce: set_order_status(annullato) -> forbidden');
select throws_ok(format('select public.cancel_order(%L)', test_h.oid(7)), 'P0001', 'forbidden', 'staff di Lecce: cancel_order -> forbidden');
select throws_ok(format('select public.set_promised_time(%L, now() + interval ''20 minutes'')', test_h.oid(7)), 'P0001', 'forbidden', 'staff di Lecce: set_promised_time -> forbidden');
select is(test_h.st(7) || '/' || test_h.obn(7), 'nuovo/0', 'ordine 7 invariato e nessuna notifica dopo i tentativi negati');

-- staff che è anche cliente dell'ordine (sede diversa): regole del cliente
select throws_ok(format('select public.accept_order(%L, now() + interval ''20 minutes'')', test_h.oid(8)), 'P0001', 'forbidden', 'staff-cliente: accept_order sul proprio ordine altrove -> forbidden');
select throws_ok(format('select public.set_order_status(%L, ''annullato'')', test_h.oid(8)), 'P0001', 'forbidden', 'staff-cliente: set_order_status(annullato) -> forbidden');
select throws_ok(format('select public.set_promised_time(%L, now() + interval ''20 minutes'')', test_h.oid(8)), 'P0001', 'forbidden', 'staff-cliente: set_promised_time -> forbidden');
select lives_ok(format('select public.cancel_order(%L)', test_h.oid(8)), 'staff-cliente: cancel_order sul proprio ordine nuovo -> ok');
select is(test_h.st(8), 'annullato', 'ordine 8 annullato');
select is(test_h.ob_row(8, 'order_status', 'annullato'),
  test_h.expected(8, '00000000-0000-0000-0001-0000000000e2', 'annullato', null, 'asap'), 'annullo: outbox order_status per il cliente, payload completo');
select is(test_h.obn(8), 1::bigint, 'annullo: una sola riga outbox');

-- ===========================================================================
-- asap: accept_order (ordine 1, delivery) e percorso completo fino a completato
-- ===========================================================================
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok(format('select public.accept_order(%L)', test_h.oid(1)), 'P0001', 'promised_time_required', 'asap senza orario -> promised_time_required');
select throws_ok(format('select public.accept_order(%L, null)', test_h.oid(1)), 'P0001', 'promised_time_required', 'asap con orario NULL -> promised_time_required');
select throws_ok(format('select public.accept_order(%L, now() - interval ''1 minute'')', test_h.oid(1)), 'P0001', 'invalid_time', 'asap con orario passato -> invalid_time');
select throws_ok(format('select public.accept_order(%L, now())', test_h.oid(1)), 'P0001', 'invalid_time', 'asap con orario = adesso -> invalid_time (deve essere futuro)');
select is(test_h.st(1) || '/' || test_h.obn(1), 'nuovo/0', 'accettazioni fallite: stato e outbox invariati');
select lives_ok(format('select public.accept_order(%L, now() + interval ''20 minutes'')', test_h.oid(1)), 'staff della sede: accept_order asap con orario futuro');
select is(test_h.st(1), 'accettato', 'ordine 1 accettato');
select is(test_h.pt(1), now() + interval '20 minutes', 'promised_time salvato');
select is(test_h.ob(1), array['order_accepted:accettato'], 'accettazione asap: una sola riga order_accepted');
select is(test_h.ob_row(1, 'order_accepted', 'accettato'),
  test_h.expected(1, '00000000-0000-0000-0001-0000000000c1', 'accettato', now() + interval '20 minutes', 'asap'),
  'order_accepted: user_id = cliente, payload {order_id, status, promised_time, time_mode}');
select throws_ok(format('select public.accept_order(%L, now() + interval ''30 minutes'')', test_h.oid(1)), 'P0001', 'invalid_transition', 'accettare due volte -> invalid_transition');
select is(test_h.obn(1) || '/' || (test_h.pt(1) = now() + interval '20 minutes'), '1/true', 'seconda accettazione: nessuna notifica, orario invariato');
select throws_ok(format('select public.set_order_status(%L, ''nuovo'')', test_h.oid(1)), 'P0001', 'invalid_transition', 'set_order_status verso nuovo -> invalid_transition');
select throws_ok(format('select public.set_order_status(%L, ''accettato'')', test_h.oid(1)), 'P0001', 'invalid_transition', 'set_order_status verso accettato -> invalid_transition');
select throws_ok(format('select public.set_order_status(%L, ''pronto'')', test_h.oid(1)), 'P0001', 'invalid_transition', 'salto accettato -> pronto -> invalid_transition');
select throws_ok(format('select public.set_order_status(%L, ''in_consegna'')', test_h.oid(1)), 'P0001', 'invalid_transition', 'salto accettato -> in_consegna -> invalid_transition');
select throws_ok(format('select public.set_order_status(%L, ''completato'')', test_h.oid(1)), 'P0001', 'invalid_transition', 'salto accettato -> completato -> invalid_transition');
select throws_ok(format('select public.set_order_status(%L, null)', test_h.oid(1)), 'P0001', 'invalid_transition', 'stato NULL -> invalid_transition');
select is(test_h.obn(1), 1::bigint, 'transizioni invalide: nessuna notifica');
select lives_ok(format('select public.set_order_status(%L, ''in_preparazione'')', test_h.oid(1)), 'accettato -> in_preparazione');
select is(test_h.ob_row(1, 'order_status', 'in_preparazione'),
  test_h.expected(1, '00000000-0000-0000-0001-0000000000c1', 'in_preparazione', now() + interval '20 minutes', 'asap'), 'outbox order_status in_preparazione');
select throws_ok(format('select public.set_order_status(%L, ''in_preparazione'')', test_h.oid(1)), 'P0001', 'invalid_transition', 'stessa transizione ripetuta -> invalid_transition');
select is(test_h.obn(1), 2::bigint, 'transizione ripetuta: nessuna notifica');
select lives_ok(format('select public.set_promised_time(%L, now() + interval ''40 minutes'')', test_h.oid(1)), 'set_promised_time in in_preparazione');
select is(test_h.pt(1), now() + interval '40 minutes', 'nuovo promised_time salvato');
select is(test_h.ob_row(1, 'order_time_changed', 'in_preparazione'),
  test_h.expected(1, '00000000-0000-0000-0001-0000000000c1', 'in_preparazione', now() + interval '40 minutes', 'asap'), 'outbox order_time_changed con il nuovo orario');
select lives_ok(format('select public.set_order_status(%L, ''pronto'')', test_h.oid(1)), 'in_preparazione -> pronto');
select throws_ok(format('select public.set_order_status(%L, ''completato'')', test_h.oid(1)), 'P0001', 'invalid_transition', 'delivery: pronto -> completato -> invalid_transition');
select lives_ok(format('select public.set_order_status(%L, ''in_consegna'')', test_h.oid(1)), 'delivery: pronto -> in_consegna');
select throws_ok(format('select public.set_promised_time(%L, now() + interval ''50 minutes'')', test_h.oid(1)), 'P0001', 'invalid_transition', 'set_promised_time in in_consegna -> invalid_transition');
select lives_ok(format('select public.set_order_status(%L, ''completato'')', test_h.oid(1)), 'delivery: in_consegna -> completato');
select is(test_h.st(1), 'completato', 'ordine 1 completato');
select is(test_h.ob(1), array['order_accepted:accettato', 'order_status:completato', 'order_status:in_consegna',
  'order_status:in_preparazione', 'order_status:pronto', 'order_time_changed:in_preparazione'], 'percorso delivery: esattamente 6 notifiche attese');
select is(test_h.ob_row(1, 'order_status', 'completato'),
  test_h.expected(1, '00000000-0000-0000-0001-0000000000c1', 'completato', now() + interval '40 minutes', 'asap'), 'outbox order_status completato');
select throws_ok(format('select public.cancel_order(%L)', test_h.oid(1)), 'P0001', 'invalid_transition', 'cancel_order su completato -> invalid_transition');
select throws_ok(format('select public.set_order_status(%L, ''annullato'')', test_h.oid(1)), 'P0001', 'invalid_transition', 'set_order_status(annullato) su completato -> invalid_transition');
select throws_ok(format('select public.set_promised_time(%L, now() + interval ''1 hour'')', test_h.oid(1)), 'P0001', 'invalid_transition', 'set_promised_time su completato -> invalid_transition');
select throws_ok(format('select public.set_order_status(%L, ''in_consegna'')', test_h.oid(1)), 'P0001', 'invalid_transition', 'completato -> in_consegna -> invalid_transition');
select is(test_h.st(1) || '/' || test_h.obn(1), 'completato/6', 'completato: stato e notifiche invariati');

-- pickup (ordine 2)
select lives_ok(format('select public.accept_order(%L, now() + interval ''15 minutes'')', test_h.oid(2)), 'pickup: accettato');
select lives_ok(format('select public.set_order_status(%L, ''in_preparazione'')', test_h.oid(2)), 'pickup: in_preparazione');
select lives_ok(format('select public.set_order_status(%L, ''pronto'')', test_h.oid(2)), 'pickup: pronto');
select lives_ok(format('select public.set_promised_time(%L, now() + interval ''25 minutes'')', test_h.oid(2)), 'set_promised_time in pronto');
select throws_ok(format('select public.set_order_status(%L, ''in_consegna'')', test_h.oid(2)), 'P0001', 'invalid_transition', 'pickup: pronto -> in_consegna -> invalid_transition');
select lives_ok(format('select public.set_order_status(%L, ''completato'')', test_h.oid(2)), 'pickup: pronto -> completato');
select is(test_h.ob(2), array['order_accepted:accettato', 'order_status:completato', 'order_status:in_preparazione',
  'order_status:pronto', 'order_time_changed:pronto'], 'percorso pickup: notifiche attese');

-- ===========================================================================
-- scheduled
-- ===========================================================================
select lives_ok(format('select public.accept_order(%L)', test_h.oid(3)), 'scheduled senza orario: ok');
select is(test_h.pt(3), date_trunc('minute', now() + interval '2 hours'), 'scheduled senza orario: promised_time = requested_time');
select is(test_h.ob(3), array['order_accepted:accettato'], 'scheduled invariato: una sola riga order_accepted');
select is(test_h.ob_row(3, 'order_accepted', 'accettato'),
  test_h.expected(3, '00000000-0000-0000-0001-0000000000c2', 'accettato', date_trunc('minute', now() + interval '2 hours'), 'scheduled'), 'scheduled: payload con time_mode scheduled');
select throws_ok(format('select public.set_promised_time(%L, now() - interval ''1 minute'')', test_h.oid(3)), 'P0001', 'invalid_time', 'set_promised_time nel passato -> invalid_time');
select throws_ok(format('select public.set_promised_time(%L, now())', test_h.oid(3)), 'P0001', 'invalid_time', 'set_promised_time = adesso -> invalid_time');
select throws_ok(format('select public.set_promised_time(%L, null)', test_h.oid(3)), 'P0001', 'invalid_time', 'set_promised_time NULL -> invalid_time');
select is(test_h.obn(3) || '/' || (test_h.pt(3) = date_trunc('minute', now() + interval '2 hours')), '1/true', 'orari rifiutati: nessuna notifica, orario invariato');
select lives_ok(format('select public.set_promised_time(%L, now() + interval ''150 minutes'')', test_h.oid(3)), 'set_promised_time in accettato');
select is(test_h.ob(3), array['order_accepted:accettato', 'order_time_changed:accettato'], 'set_promised_time: riga order_time_changed');
select lives_ok(format('select public.set_promised_time(%L, now() + interval ''150 minutes'')', test_h.oid(3)), 'set_promised_time con lo stesso orario: nessun errore');
select is(test_h.obn(3) || '/' || (test_h.pt(3) = now() + interval '150 minutes'), '2/true', 'stesso orario: no-op, nessuna riga outbox');
select lives_ok(format('select public.accept_order(%L, date_trunc(''minute'', now() + interval ''2 hours''))', test_h.oid(4)), 'scheduled con orario esplicito uguale al richiesto');
select is(test_h.ob(4), array['order_accepted:accettato'], 'scheduled con orario uguale: order_accepted');
select lives_ok(format('select public.accept_order(%L, now() + interval ''3 hours'')', test_h.oid(5)), 'scheduled con orario diverso');
select is(test_h.pt(5), now() + interval '3 hours', 'scheduled: orario esplicito salvato');
select is(test_h.ob(5), array['order_time_changed:accettato'], 'scheduled con orario diverso: una sola riga order_time_changed (niente order_accepted)');
select is(test_h.ob_row(5, 'order_time_changed', 'accettato'),
  test_h.expected(5, '00000000-0000-0000-0001-0000000000c2', 'accettato', now() + interval '3 hours', 'scheduled'), 'order_time_changed in accettazione: payload');
select throws_ok(format('select public.accept_order(%L, now() - interval ''1 minute'')', test_h.oid(6)), 'P0001', 'invalid_time', 'scheduled con orario passato -> invalid_time');
select throws_ok(format('select public.accept_order(%L, now())', test_h.oid(6)), 'P0001', 'invalid_time', 'scheduled con orario = adesso -> invalid_time');
select throws_ok(format('select public.set_promised_time(%L, now() + interval ''1 hour'')', test_h.oid(6)), 'P0001', 'invalid_transition', 'set_promised_time su nuovo -> invalid_transition');
select is(test_h.st(6) || '/' || test_h.obn(6), 'nuovo/0', 'ordine 6 ancora nuovo, nessuna notifica');

-- set_order_status da 'nuovo' (salto dell'accettazione): sempre invalid_transition, per
-- asap/scheduled e delivery/pickup, staff della sede e admin
select throws_ok(format('select public.set_order_status(%L, %L)', test_h.oid(n), t), 'P0001', 'invalid_transition',
  format('staff: ordine %s (%s) nuovo -> %s -> invalid_transition', n, d, t))
  from (values (15, 'asap delivery'), (16, 'asap pickup'), (17, 'scheduled pickup'), (18, 'scheduled delivery')) o(n, d)
  cross join unnest(array['in_preparazione', 'pronto', 'in_consegna', 'completato']) t;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok(format('select public.set_order_status(%L, %L)', test_h.oid(n), t), 'P0001', 'invalid_transition',
  format('admin: ordine %s nuovo -> %s -> invalid_transition', n, t))
  from (values (15), (18)) o(n)
  cross join unnest(array['in_preparazione', 'pronto', 'in_consegna', 'completato']) t;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
reset role;
select is((select status::text || '/' || coalesce(promised_time::text, 'null') from public.orders where id = test_h.oid(n))
          || '/' || (select count(*) from public.notifications_outbox where payload ->> 'order_id' = test_h.oid(n)::text),
  'nuovo/null/0', format('ordine %s: ancora nuovo, nessun orario, nessuna notifica (letto da superutente)', n))
  from unnest(array[15, 16, 17, 18]) n;

-- scheduled: requested_time non più futuro -> serve un orario esplicito futuro
update public.orders set requested_time = now() where id = test_h.oid(17);
set local role authenticated;
select throws_ok(format('select public.accept_order(%L)', test_h.oid(17)), 'P0001', 'invalid_time', 'scheduled senza orario con requested_time = adesso -> invalid_time');
reset role;
update public.orders set requested_time = now() - interval '1 minute' where id = test_h.oid(17);
set local role authenticated;
select throws_ok(format('select public.accept_order(%L)', test_h.oid(17)), 'P0001', 'invalid_time', 'scheduled senza orario con requested_time passato -> invalid_time');
select is(test_h.st(17) || '/' || test_h.obn(17), 'nuovo/0', 'ordine 17 non accettato, nessuna notifica');
select lives_ok(format('select public.accept_order(%L, now() + interval ''1 hour'')', test_h.oid(17)), 'scheduled con requested_time passato: orario esplicito futuro -> ok');
select is(test_h.ob(17), array['order_time_changed:accettato'], 'ordine 17: accettato con orario cambiato');

-- cliente annulla il proprio ordine nuovo; poi non più
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c3';
select lives_ok(format('select public.cancel_order(%L)', test_h.oid(6)), 'cliente: cancel_order sul proprio ordine nuovo -> ok');
select is(test_h.ob_row(6, 'order_status', 'annullato'),
  test_h.expected(6, '00000000-0000-0000-0001-0000000000c3', 'annullato', null, 'scheduled'), 'annullo del cliente: outbox con promised_time null');
select throws_ok(format('select public.cancel_order(%L)', test_h.oid(6)), 'P0001', 'forbidden', 'cliente: cancel_order su ordine già annullato -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok(format('select public.cancel_order(%L)', test_h.oid(6)), 'P0001', 'invalid_transition', 'staff: cancel_order su annullato -> invalid_transition');
select throws_ok(format('select public.set_order_status(%L, ''annullato'')', test_h.oid(6)), 'P0001', 'invalid_transition', 'staff: set_order_status(annullato) su annullato -> invalid_transition');
select throws_ok(format('select public.set_order_status(%L, ''in_preparazione'')', test_h.oid(6)), 'P0001', 'invalid_transition', 'annullato -> in_preparazione -> invalid_transition');
select is(test_h.obn(6), 1::bigint, 'annullato: nessuna notifica ulteriore');

-- staff-cliente: proprio ordine accettato non più annullabile da cliente
select lives_ok(format('select public.accept_order(%L, now() + interval ''20 minutes'')', test_h.oid(9)), 'staff della sede accetta l''ordine 9');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select throws_ok(format('select public.cancel_order(%L)', test_h.oid(9)), 'P0001', 'forbidden', 'staff-cliente: cancel_order sul proprio ordine accettato -> forbidden');
select is(test_h.st(9), 'accettato', 'ordine 9 ancora accettato');

-- ===========================================================================
-- Admin ovunque; staff solo la propria sede
-- ===========================================================================
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok(format('select public.accept_order(%L, now() + interval ''20 minutes'')', test_h.oid(7)), 'admin: accept_order a Lequile');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c3';
select throws_ok(format('select public.cancel_order(%L)', test_h.oid(7)), 'P0001', 'forbidden', 'cliente: cancel_order sul proprio ordine accettato -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok(format('select public.set_order_status(%L, ''annullato'')', test_h.oid(7)), 'admin: set_order_status(annullato) da accettato');
select is(test_h.ob(7), array['order_accepted:accettato', 'order_status:annullato'], 'ordine 7: accettato poi annullato');
select throws_ok(format('select public.cancel_order(%L)', test_h.oid(7)), 'P0001', 'invalid_transition', 'admin: cancel_order su annullato -> invalid_transition');

set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok(format('select public.accept_order(%L, now() + interval ''20 minutes'')', test_h.oid(10)), 'P0001', 'forbidden', 'staff Lequile: accept_order alla sede Terza -> forbidden');
select is((select count(*) from public.orders where id = test_h.oid(10)), 0::bigint, 'staff Lequile non vede l''ordine della sede Terza');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok(format('select public.accept_order(%L, now() + interval ''20 minutes'')', test_h.oid(10)), 'admin: accept_order alla sede Terza');
select lives_ok(format('select public.set_order_status(%L, ''in_preparazione'')', test_h.oid(10)), 'admin: in_preparazione alla sede Terza');
select lives_ok(format('select public.cancel_order(%L)', test_h.oid(10)), 'admin: cancel_order da in_preparazione');
select is(test_h.ob(10), array['order_accepted:accettato', 'order_status:annullato', 'order_status:in_preparazione'], 'ordine 10: notifiche attese');
select throws_ok($$select * from public.notifications_outbox$$, '42501', null, 'admin via API: notifications_outbox comunque illeggibile');

-- cliente con sede stray su un ordine della "sua" sede: non è staff
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c4';
select throws_ok(format('select public.accept_order(%L, now() + interval ''20 minutes'')', test_h.oid(11)), 'P0001', 'forbidden', 'cliente con sede stray: accept_order nella sede stray -> forbidden');
select throws_ok(format('select public.set_order_status(%L, ''annullato'')', test_h.oid(11)), 'P0001', 'forbidden', 'cliente con sede stray: set_order_status(annullato) sul proprio ordine -> forbidden');
-- staff della sede: annullo da pronto
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.accept_order(%L, now() + interval ''20 minutes'')', test_h.oid(11)), 'staff: accetta ordine 11');
select lives_ok(format('select public.set_order_status(%L, ''in_preparazione'')', test_h.oid(11)), 'staff: ordine 11 in_preparazione');
select lives_ok(format('select public.set_order_status(%L, ''pronto'')', test_h.oid(11)), 'staff: ordine 11 pronto');
select lives_ok(format('select public.cancel_order(%L)', test_h.oid(11)), 'staff: cancel_order da pronto');
select is(test_h.ob(11), array['order_accepted:accettato', 'order_status:annullato', 'order_status:in_preparazione', 'order_status:pronto'], 'ordine 11: notifiche attese');

-- ===========================================================================
-- Blocco FOR UPDATE della riga dell'ordine (comportamento osservabile con pgrowlocks)
-- ===========================================================================
select lives_ok(format('select public.accept_order(%L, now() + interval ''20 minutes'')', test_h.oid(12)), 'staff: accetta ordine 12');
reset role;
-- Le righe create in questa transazione portano già un blocco FOR KEY SHARE (FK di order_items);
-- un SELECT ... FOR UPDATE seguito da UPDATE lascia anche il modo 'For Update' sulla nuova
-- versione della riga, un UPDATE semplice no (controllo sull'ordine 14).
update public.orders set note = 'controllo' where id = test_h.oid(14);
select is((select 'For Update' = any(r.modes) from pgrowlocks('public.orders') r join public.orders o on o.ctid = r.locked_row where o.id = test_h.oid(14)), false,
  'controllo: un UPDATE semplice non lascia il modo For Update');
select is((select 'For Update' = any(r.modes) from pgrowlocks('public.orders') r join public.orders o on o.ctid = r.locked_row where o.id = test_h.oid(12)), true,
  'accept_order ha bloccato la riga dell''ordine con SELECT ... FOR UPDATE');
-- set_order_status e set_promised_time: ordini portati in accettato con un UPDATE semplice
-- (nessun For Update), poi la funzione sotto test
update public.orders set status = 'accettato', promised_time = now() + interval '20 minutes' where id in (test_h.oid(19), test_h.oid(22));
select is((select count(*) from pgrowlocks('public.orders') r join public.orders o on o.ctid = r.locked_row
  where o.id in (test_h.oid(19), test_h.oid(22)) and 'For Update' = any(r.modes)), 0::bigint, 'ordini 19 e 22: nessun For Update prima delle chiamate');
set local role authenticated;
select lives_ok(format('select public.set_order_status(%L, ''in_preparazione'')', test_h.oid(19)), 'staff: ordine 19 in_preparazione');
select lives_ok(format('select public.set_promised_time(%L, now() + interval ''30 minutes'')', test_h.oid(22)), 'staff: ordine 22 nuovo orario');
reset role;
select is((select 'For Update' = any(r.modes) from pgrowlocks('public.orders') r join public.orders o on o.ctid = r.locked_row where o.id = test_h.oid(19)), true,
  'set_order_status ha bloccato la riga dell''ordine con SELECT ... FOR UPDATE');
select is((select 'For Update' = any(r.modes) from pgrowlocks('public.orders') r join public.orders o on o.ctid = r.locked_row where o.id = test_h.oid(22)), true,
  'set_promised_time ha bloccato la riga dell''ordine con SELECT ... FOR UPDATE');

-- cliente cancellato: user_id null -> nessuna riga outbox (nessun destinatario)
delete from auth.users where id = '00000000-0000-0000-0001-0000000000c5';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.accept_order(%L, now() + interval ''20 minutes'')', test_h.oid(13)), 'accetta ordine di un utente cancellato');
select is(test_h.st(13) || '/' || test_h.obn(13), 'accettato/0', 'utente cancellato: stato cambiato, nessuna riga outbox');

-- ===========================================================================
-- set_orders_enabled
-- ===========================================================================
select lives_ok($$select public.set_orders_enabled('00000000-0000-0000-0002-000000000001', false)$$, 'staff della sede sospende gli ordini');
select is(test_h.enabled('00000000-0000-0000-0002-000000000001'), false, 'Lequile: orders_enabled = false');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select throws_ok($$select test_h.po(20)$$, 'P0001', 'orders_disabled', 'sede sospesa: place_order -> orders_disabled');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok($$select public.set_orders_enabled('00000000-0000-0000-0002-000000000001', true)$$, 'staff della sede riapre gli ordini');
select is(test_h.enabled('00000000-0000-0000-0002-000000000001'), true, 'Lequile: orders_enabled = true');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select lives_ok($$select test_h.po(21)$$, 'sede riaperta: place_order di nuovo accettato');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok($$select public.set_orders_enabled('00000000-0000-0000-0002-000000000003', false)$$, 'P0001', 'forbidden', 'staff Lequile sulla sede Terza -> forbidden');
select throws_ok($$select public.set_orders_enabled('00000000-0000-0000-0002-000000000002', true)$$, 'P0001', 'forbidden',
  'staff Lequile su Lecce (non supportata) -> forbidden (autorizzazione prima di orders_not_supported)');
select throws_ok($$select public.set_orders_enabled('00000000-0000-0000-0002-0000000000ff', true)$$, 'P0001', 'location_not_found', 'sede inesistente -> location_not_found');
select throws_ok($$select public.set_orders_enabled(null, true)$$, 'P0001', 'location_not_found', 'sede null -> location_not_found');
select throws_ok($$select public.set_orders_enabled('00000000-0000-0000-0002-000000000001', null)$$, 'P0001', 'invalid_request', 'p_enabled null -> invalid_request');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select throws_ok($$select public.set_orders_enabled('00000000-0000-0000-0002-000000000001', false)$$, 'P0001', 'forbidden', 'staff di Lecce su Lequile -> forbidden');
select throws_ok($$select public.set_orders_enabled('00000000-0000-0000-0002-000000000002', true)$$, 'P0001', 'orders_not_supported', 'staff di Lecce sulla propria sede non supportata -> orders_not_supported');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok($$select public.set_orders_enabled('00000000-0000-0000-0002-000000000001', false)$$, 'P0001', 'forbidden', 'cliente -> forbidden');
select throws_ok($$select public.set_orders_enabled('00000000-0000-0000-0002-000000000002', true)$$, 'P0001', 'forbidden', 'cliente su sede non supportata -> forbidden');
select throws_ok($$select public.set_orders_enabled('00000000-0000-0000-0002-0000000000ff', true)$$, 'P0001', 'location_not_found', 'cliente su sede inesistente -> location_not_found');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c4';
select throws_ok($$select public.set_orders_enabled('00000000-0000-0000-0002-000000000001', false)$$, 'P0001', 'forbidden', 'cliente con sede stray sulla sede stray -> forbidden');
select is(test_h.enabled('00000000-0000-0000-0002-000000000001'), true, 'Lequile invariata dopo i tentativi negati');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok($$select public.set_orders_enabled('00000000-0000-0000-0002-000000000003', false)$$, 'admin sospende la sede Terza');
select is(test_h.enabled('00000000-0000-0000-0002-000000000003'), false, 'Terza: orders_enabled = false');
select lives_ok($$select public.set_orders_enabled('00000000-0000-0000-0002-000000000003', true)$$, 'admin riapre la sede Terza');
select is(test_h.enabled('00000000-0000-0000-0002-000000000003'), true, 'Terza: orders_enabled = true');
select throws_ok($$select public.set_orders_enabled('00000000-0000-0000-0002-000000000002', true)$$, 'P0001', 'orders_not_supported', 'admin su sede non supportata -> orders_not_supported');
select is(test_h.enabled('00000000-0000-0000-0002-000000000002'), false, 'Lecce resta sospesa');
reset role;
-- blocco della sede: FOR NO KEY UPDATE, mai FOR UPDATE (la riga di Terza porta anche il
-- FOR KEY SHARE delle FK degli ordini creati in questa transazione)
select is((select ('For No Key Update' = any(r.modes))::text || '/' || ('For Update' = any(r.modes))::text
  from pgrowlocks('public.locations') r join public.locations l on l.ctid = r.locked_row where l.id = '00000000-0000-0000-0002-000000000003'),
  'true/false', 'set_orders_enabled blocca la sede con FOR NO KEY UPDATE, non FOR UPDATE');

select * from finish();
rollback;
