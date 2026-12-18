begin;
create extension if not exists pgtap;
create extension if not exists pgrowlocks; -- solo per verificare il blocco della riga del profilo
select plan(219);

-- ===========================================================================
-- Fixture (superutente). Prefissi UUID: 0001 utenti, 0002 sedi, 0003 prodotti,
-- 0004 opzioni, 0005 gruppi, 0006 ingredienti, 0007 categorie, 0009 chiavi.
-- pgTAP gira in UNA transazione: now() è fisso; gli orari sono relativi a now().
-- ===========================================================================
insert into public.locations (id, name, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes) values
  ('00000000-0000-0000-0002-000000000001', 'Lequile',      '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true,  true,  2.00, 30),
  ('00000000-0000-0000-0002-000000000002', 'Sospesa',      '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', false, true,  2.00, 30),
  ('00000000-0000-0000-0002-000000000003', 'Non supportata','{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true,  false, 2.00, 30),
  ('00000000-0000-0000-0002-000000000004', 'Chiusa',       '{}', true, true, 2.00, 30);
insert into public.categories (id, name) values ('00000000-0000-0000-0007-000000000001', 'Panini');
insert into public.products (id, category_id, name, base_price, available) values
  ('00000000-0000-0000-0003-000000000001', '00000000-0000-0000-0007-000000000001', 'Bacon Burger', 8.00, true),
  ('00000000-0000-0000-0003-000000000002', '00000000-0000-0000-0007-000000000001', 'Patatine', 3.00, true),
  ('00000000-0000-0000-0003-000000000003', '00000000-0000-0000-0007-000000000001', 'Menu', 10.00, true),
  ('00000000-0000-0000-0003-000000000004', '00000000-0000-0000-0007-000000000001', 'Esaurito', 5.00, false),
  ('00000000-0000-0000-0003-000000000005', '00000000-0000-0000-0007-000000000001', 'Fuori sede', 5.00, true),
  ('00000000-0000-0000-0003-000000000006', '00000000-0000-0000-0007-000000000001', 'Esaurito in sede', 5.00, true),
  ('00000000-0000-0000-0003-000000000007', '00000000-0000-0000-0007-000000000001', 'Costoso', 999999.99, true);
insert into public.location_products (location_id, product_id, price_override, available) values
  ('00000000-0000-0000-0002-000000000001', '00000000-0000-0000-0003-000000000001', null, true),
  ('00000000-0000-0000-0002-000000000001', '00000000-0000-0000-0003-000000000002', 2.50, true),
  ('00000000-0000-0000-0002-000000000001', '00000000-0000-0000-0003-000000000003', null, true),
  ('00000000-0000-0000-0002-000000000001', '00000000-0000-0000-0003-000000000004', null, true),
  ('00000000-0000-0000-0002-000000000001', '00000000-0000-0000-0003-000000000006', null, false),
  ('00000000-0000-0000-0002-000000000001', '00000000-0000-0000-0003-000000000007', null, true),
  ('00000000-0000-0000-0002-000000000002', '00000000-0000-0000-0003-000000000001', null, true),
  ('00000000-0000-0000-0002-000000000002', '00000000-0000-0000-0003-000000000005', null, true),
  ('00000000-0000-0000-0002-000000000003', '00000000-0000-0000-0003-000000000001', null, true),
  ('00000000-0000-0000-0002-000000000004', '00000000-0000-0000-0003-000000000001', null, true);
insert into public.option_groups (id, product_id, name, min_select, max_select) values
  ('00000000-0000-0000-0005-000000000001', '00000000-0000-0000-0003-000000000001', 'Extra', 0, 2),
  ('00000000-0000-0000-0005-000000000003', '00000000-0000-0000-0003-000000000003', 'Bibita', 1, 1);
insert into public.options (id, group_id, name, extra_price, available) values
  ('00000000-0000-0000-0004-000000000001', '00000000-0000-0000-0005-000000000001', 'bacon', 1.50, true),
  ('00000000-0000-0000-0004-000000000002', '00000000-0000-0000-0005-000000000001', 'uovo', 1.00, true),
  ('00000000-0000-0000-0004-000000000003', '00000000-0000-0000-0005-000000000001', 'cheddar', 0.50, true),
  ('00000000-0000-0000-0004-000000000004', '00000000-0000-0000-0005-000000000003', 'cola', 0.00, true),
  ('00000000-0000-0000-0004-000000000005', '00000000-0000-0000-0005-000000000003', 'aranciata', 0.50, false);
insert into public.product_ingredients (id, product_id, name, removable) values
  ('00000000-0000-0000-0006-000000000001', '00000000-0000-0000-0003-000000000001', 'cipolla', true),
  ('00000000-0000-0000-0006-000000000002', '00000000-0000-0000-0003-000000000001', 'pane', false),
  ('00000000-0000-0000-0006-000000000003', '00000000-0000-0000-0003-000000000003', 'ghiaccio', true);

-- utenti: c1..c4 clienti, e1 staff Lequile, e2 staff Sospesa, ad admin
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0001-0000000000c1', 'c1@x.it', '{"full_name":"C1"}'),
  ('00000000-0000-0000-0001-0000000000c2', 'c2@x.it', '{"full_name":"C2"}'),
  ('00000000-0000-0000-0001-0000000000c3', 'c3@x.it', '{"full_name":"C3"}'),
  ('00000000-0000-0000-0001-0000000000c4', 'c4@x.it', '{"full_name":"C4"}'),
  ('00000000-0000-0000-0001-0000000000e1', 'e1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000e2', 'e2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000ad', 'ad@x.it', '{}');
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000e1';
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000002' where id = '00000000-0000-0000-0001-0000000000e2';
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0001-0000000000ad';

-- ---------------------------------------------------------------------------
-- Helper di test (schema temporaneo della transazione, annullato col rollback)
-- ---------------------------------------------------------------------------
create schema test_h;
grant usage on schema test_h to authenticated, anon;

create function test_h.k(n int) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0009-' || lpad(n::text, 12, '0'))::uuid $$;

create function test_h.line(p uuid, q jsonb default '1', opts uuid[] default '{}', ings uuid[] default '{}') returns jsonb
language sql immutable as $$
  select jsonb_build_object('product_id', p, 'quantity', q, 'option_ids', to_jsonb(opts), 'removed_ingredient_ids', to_jsonb(ings))
$$;

create function test_h.po(
  p_key int, p_items jsonb, p_type text default 'delivery', p_mode text default 'asap',
  p_req timestamptz default null, p_loc uuid default '00000000-0000-0000-0002-000000000001',
  p_phone text default '333 1234567', p_email text default null, p_address text default 'Via Roma 1',
  p_note text default null, p_reward uuid default null) returns uuid
language sql as $$
  select public.place_order(test_h.k(p_key), p_loc, p_type::public.order_type, p_mode::public.time_mode,
    p_req, p_phone, p_email, p_address, p_note, p_items, p_reward)
$$;

-- Esegue sql e restituisce {state,msg,detail,hint} dell'errore (null se non c'è errore).
create function test_h.err(p_sql text) returns jsonb language plpgsql as $$
declare s text; m text; d text; h text;
begin
  execute p_sql;
  return null;
exception when others then
  get stacked diagnostics s = returned_sqlstate, m = message_text, d = pg_exception_detail, h = pg_exception_hint;
  return jsonb_build_object('state', s, 'msg', m, 'detail', nullif(d, ''), 'hint', nullif(h, ''));
end $$;

-- Chiude (da superutente) gli ordini 'nuovo' di un utente, per restare sotto il limite di 3.
create function test_h.close_open(p_user uuid) returns void language sql security definer as
$$ update public.orders set status = 'completato' where status = 'nuovo' and user_id = p_user $$;

create function test_h.rome_day(p_at timestamptz) returns text language sql stable as
$$ select (array['mon','tue','wed','thu','fri','sat','sun'])[extract(isodow from p_at at time zone 'Europe/Rome')::int] $$;

grant execute on all functions in schema test_h to authenticated, anon;

-- ===========================================================================
-- Catalogo
-- ===========================================================================
select has_table('public', t, 'tabella ' || t) from unnest(array['orders','order_items','notifications_outbox']) t;
select is((select count(*) from pg_class where oid in ('public.orders'::regclass, 'public.order_items'::regclass, 'public.notifications_outbox'::regclass) and relrowsecurity),
  3::bigint, 'RLS abilitata su orders, order_items, notifications_outbox');
select is((select prosecdef from pg_proc where oid = 'public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)'::regprocedure),
  true, 'place_order security definer');
select ok((select 'search_path=""' = any(proconfig) from pg_proc where oid = 'public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)'::regprocedure),
  'place_order search_path vuoto');
select ok(not exists (select 1 from pg_proc, aclexplode(proacl) a where pg_proc.oid = 'public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)'::regprocedure
  and a.grantee = 0) and (select proacl is not null from pg_proc where oid = 'public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)'::regprocedure),
  'place_order: nessun EXECUTE a PUBLIC');
select ok(not has_function_privilege('anon', 'public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)', 'execute'), 'anon senza EXECUTE su place_order');
select ok(has_function_privilege('authenticated', 'public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)', 'execute'), 'authenticated con EXECUTE su place_order');
select ok(not has_function_privilege('anon', 'public.opening_hours_contains(jsonb,timestamptz)', 'execute')
      and not has_function_privilege('authenticated', 'public.opening_hours_contains(jsonb,timestamptz)', 'execute')
      and not exists (select 1 from pg_proc, aclexplode(proacl) a where pg_proc.oid = 'public.opening_hours_contains(jsonb,timestamptz)'::regprocedure and a.grantee = 0)
      and (select proacl is not null from pg_proc where oid = 'public.opening_hours_contains(jsonb,timestamptz)'::regprocedure),
  'opening_hours_contains non eseguibile dai client');
select ok(not has_table_privilege('authenticated', 'public.notifications_outbox', 'select,insert,update,delete,truncate,references,trigger')
      and not has_table_privilege('anon', 'public.notifications_outbox', 'select,insert,update,delete,truncate,references,trigger'),
  'notifications_outbox senza privilegi per i client');
select ok(not has_table_privilege('authenticated', 'public.orders', 'insert,update,delete,truncate,references,trigger')
      and not has_table_privilege('authenticated', 'public.order_items', 'insert,update,delete,truncate,references,trigger'),
  'authenticated: solo SELECT su orders e order_items');
select ok(not has_table_privilege('anon', 'public.orders', 'select,insert,update,delete')
      and not has_table_privilege('anon', 'public.order_items', 'select,insert,update,delete'),
  'anon senza privilegi su orders e order_items');
select ok((select prosrc ~* 'from\s+public\.profiles\s.*for\s+update' from pg_proc
  where oid = 'public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)'::regprocedure),
  'place_order contiene il blocco FOR UPDATE della riga del profilo (sorgente)');
select is((select count(*) from pg_policies where schemaname = 'public' and tablename in ('orders','order_items') and cmd <> 'SELECT'), 0::bigint,
  'nessuna policy di scrittura su orders/order_items');
-- notifications_outbox: colonne della coda di invio (decisions §9.1) e indice dei messaggi da inviare (superutente)
select is((select string_agg(column_name || ':' || data_type || ':' || is_nullable || ':' || coalesce(column_default, '-'), ', ' order by column_name)
             from information_schema.columns where table_schema = 'public' and table_name = 'notifications_outbox'
              and column_name in ('app','attempts','last_error','next_attempt_at','locked_until','failed_at')),
  'app:text:NO:''customer''::text, attempts:integer:NO:0, failed_at:timestamp with time zone:YES:-, last_error:text:YES:-, locked_until:timestamp with time zone:YES:-, next_attempt_at:timestamp with time zone:NO:now()',
  'notifications_outbox: colonne app, attempts, last_error, next_attempt_at, locked_until, failed_at con tipi e default');
select throws_ok($$insert into public.notifications_outbox (kind, app) values ('x', 'pos')$$, '23514', null, 'notifications_outbox: app non valida -> 23514');
select throws_ok($$insert into public.notifications_outbox (kind, attempts) values ('x', -1)$$, '23514', null, 'notifications_outbox: attempts negativo -> 23514');
select throws_ok($$insert into public.notifications_outbox (kind, last_error) values ('x', repeat('e', 501))$$, '23514', null, 'notifications_outbox: last_error oltre 500 caratteri -> 23514');
select lives_ok($$insert into public.notifications_outbox (kind, app) select 'x', a from unnest(array['customer','staff','rider']) a$$, 'notifications_outbox: customer, staff, rider accettati');
select is((select count(*) from public.notifications_outbox where kind = 'x' and attempts = 0 and next_attempt_at = now() and last_error is null and locked_until is null and failed_at is null and sent_at is null),
  3::bigint, 'notifications_outbox: una riga nuova è pronta all''invio (attempts 0, next_attempt_at = now(), nessun blocco/errore)');
delete from public.notifications_outbox where kind = 'x';
select ok((select indexdef ~* '\(next_attempt_at.*WHERE \(\(sent_at IS NULL\) AND \(failed_at IS NULL\)\)' from pg_indexes
             where schemaname = 'public' and indexname = 'notifications_outbox_pending_idx'),
  'notifications_outbox: indice parziale sui messaggi da inviare (sent_at e failed_at nulli)');

-- ===========================================================================
-- opening_hours_contains (superutente)
-- ===========================================================================
select is(public.opening_hours_contains('{"mon":[["12:00","15:00"]]}', '2026-10-19 12:00:00+02'), true,  'orari: inizio incluso');
select is(public.opening_hours_contains('{"mon":[["12:00","15:00"]]}', '2026-10-19 11:59:59+02'), false, 'orari: prima dell''inizio');
select is(public.opening_hours_contains('{"mon":[["12:00","15:00"]]}', '2026-10-19 14:59:59+02'), true,  'orari: appena prima della fine');
select is(public.opening_hours_contains('{"mon":[["12:00","15:00"]]}', '2026-10-19 15:00:00+02'), false, 'orari: fine esclusa');
select is(public.opening_hours_contains('{"mon":[["12:00","15:00"],["19:00","23:00"]]}', '2026-10-19 20:00:00+02'), true, 'orari: seconda fascia');
select is(public.opening_hours_contains('{"mon":[["12:00","15:00"]]}', '2026-10-21 12:30:00+02'), false, 'orari: altro giorno della settimana');
select is(public.opening_hours_contains('{"tue":[["19:00","24:00"]]}', '2026-10-20 23:59:59+02'), true, 'orari: fine 24:00');
select is(public.opening_hours_contains('{"tue":[["19:00","24:00"]]}', '2026-10-21 00:00:00+02'), false, 'orari: 24:00 non sconfina nel giorno dopo');
select is(public.opening_hours_contains('{"mon":[["12:00","15:00"]]}', '2026-10-19 10:30:00+00'), true, 'orari: ora di Roma, non UTC (10:30Z = 12:30)');
select is(public.opening_hours_contains('{"mon":[["12:00","15:00"]]}', '2026-10-19 13:30:00+00'), false, 'orari: ora di Roma, non UTC (13:30Z = 15:30)');
select is(public.opening_hours_contains('{"tue":[["19:00","24:00"]]}', '2026-10-20 22:30:00+00'), false, 'orari: giorno di Roma, non UTC (mar 22:30Z = mer 00:30)');
select is(public.opening_hours_contains('{"sun":[["02:00","03:00"]]}', '2026-10-25 00:30:00+00'), true, 'DST: 02:30 CEST di domenica');
select is(public.opening_hours_contains('{"sun":[["02:00","03:00"]]}', '2026-10-25 01:30:00+00'), true, 'DST: 02:30 CET (ora ripetuta)');
select is(public.opening_hours_contains('{"sun":[["02:00","03:00"]]}', '2026-10-25 02:00:00+00'), false, 'DST: 03:00 CET fuori');
select is(public.opening_hours_contains('{"sat":[["00:00","24:00"]]}', '2026-10-25 00:30:00+00'), false, 'DST: domenica non è sabato');
-- ora legale 2026-03-29 (domenica): alle 01:00Z le 02:00 CET diventano 03:00 CEST; l'ora 02:00-03:00 locale non esiste
select is(public.opening_hours_contains('{"sun":[["01:00","02:00"]]}', '2026-03-29 00:30:00+00'), true, 'DST primavera: 00:30Z = 01:30 CET');
select is(public.opening_hours_contains('{"sun":[["01:00","02:00"]]}', '2026-03-29 00:59:59+00'), true, 'DST primavera: 00:59:59Z = 01:59:59 CET, ancora nella fascia 01-02');
select is(public.opening_hours_contains('{"sun":[["02:00","03:00"]]}', '2026-03-29 00:59:59+00'), false, 'DST primavera: 01:59:59 CET non è nella fascia 02-03');
select is(public.opening_hours_contains('{"sun":[["02:00","03:00"]]}', '2026-03-29 01:00:00+00'), false, 'DST primavera: 01:00Z = 03:00 CEST, fuori dalla fascia 02-03');
select is(public.opening_hours_contains('{"sun":[["03:00","04:00"]]}', '2026-03-29 01:30:00+00'), true, 'DST primavera: 01:30Z = 03:30 CEST');
select is(public.opening_hours_contains('{"sun":[["02:00","04:00"]]}', '2026-03-29 01:00:00+00'), true, 'DST primavera: fascia 02-04 aperta alle 03:00 CEST');
select is((select count(*) from generate_series('2026-03-28 22:00:00+00'::timestamptz, '2026-03-29 03:00:00+00'::timestamptz, interval '1 minute') t
  where public.opening_hours_contains('{"sun":[["02:00","03:00"]]}', t)), 0::bigint,
  'DST primavera: una fascia che copre solo l''ora inesistente non è mai aperta');
select is(public.opening_hours_contains('{"sun":[["03:00","04:00"]]}', '2026-03-29 01:59:59+00'), true, 'DST primavera: 01:59:59Z = 03:59:59 CEST');
select is(public.opening_hours_contains('{}', '2026-10-19 12:00:00+02'), false, 'orari vuoti = chiuso');
select is(public.opening_hours_contains('{"mon":[]}', '2026-10-19 12:00:00+02'), false, 'giorno con array vuoto = chiuso');
select is(public.opening_hours_contains(null, '2026-10-19 12:00:00+02'), false, 'orari null = chiuso');

-- ===========================================================================
-- Ordine canonico e prezzi (cliente c1)
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';

select lives_ok($$select test_h.po(1, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001', '1',
  array['00000000-0000-0000-0004-000000000001','00000000-0000-0000-0004-000000000002']::uuid[],
  array['00000000-0000-0000-0006-000000000001']::uuid[])), p_note => 'citofono rotto', p_email => 'mio@x.it')$$,
  'ordine canonico delivery');
select is((select total from public.orders where idempotency_key = test_h.k(1)), 12.50::numeric, 'totale canonico 8,00+1,50+1,00+2,00 = 12,50');
select is((select subtotal || '/' || delivery_fee from public.orders where idempotency_key = test_h.k(1)), '10.50/2.00', 'subtotale 10,50 e consegna 2,00');
select is((select status::text from public.orders where idempotency_key = test_h.k(1)), 'nuovo', 'stato iniziale nuovo');
select is((select user_id from public.orders where idempotency_key = test_h.k(1)), '00000000-0000-0000-0001-0000000000c1'::uuid, 'user_id = chiamante');
select is((select phone || '|' || email || '|' || address || '|' || note from public.orders where idempotency_key = test_h.k(1)),
  '333 1234567|mio@x.it|Via Roma 1|citofono rotto', 'telefono, email, indirizzo e nota copiati');
select is((select type::text || '/' || time_mode::text from public.orders where idempotency_key = test_h.k(1)), 'delivery/asap', 'tipo e modalità salvati');
select is((select requested_time from public.orders where idempotency_key = test_h.k(1)), null, 'asap: requested_time null');
select is((select addons from public.order_items i join public.orders o on o.id = i.order_id where o.idempotency_key = test_h.k(1)),
  '[{"option_id":"00000000-0000-0000-0004-000000000001","name":"bacon","price":1.50},{"option_id":"00000000-0000-0000-0004-000000000002","name":"uovo","price":1.00}]'::jsonb,
  'forma addons [{option_id,name,price}]');
select is((select removed_ingredients from public.order_items i join public.orders o on o.id = i.order_id where o.idempotency_key = test_h.k(1)),
  '["cipolla"]'::jsonb, 'forma removed_ingredients = nomi');
select is((select product_id::text || '|' || product_name || '|' || quantity || '|' || unit_price || '|' || is_reward
  from public.order_items i join public.orders o on o.id = i.order_id where o.idempotency_key = test_h.k(1)),
  '00000000-0000-0000-0003-000000000001|Bacon Burger|1|8.00|false', 'riga: prodotto, nome, quantità, prezzo unitario, non premio');

-- pickup: niente consegna, niente indirizzo; email dal profilo
select lives_ok($$select test_h.po(2, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001', '3',
  array['00000000-0000-0000-0004-000000000001']::uuid[]), test_h.line('00000000-0000-0000-0003-000000000002', '2')),
  p_type => 'pickup', p_address => null)$$, 'pickup senza indirizzo');
select is((select total || '/' || subtotal || '/' || delivery_fee from public.orders where idempotency_key = test_h.k(2)),
  '33.50/33.50/0.00', 'pickup: (8+1,50)x3 + 2,50x2 = 33,50, consegna 0');
select is((select email from public.orders where idempotency_key = test_h.k(2)), 'c1@x.it', 'email vuota -> email del profilo');
select is((select address from public.orders where idempotency_key = test_h.k(2)), null, 'pickup: indirizzo non salvato');
select is((select unit_price from public.order_items i join public.orders o on o.id = i.order_id
  where o.idempotency_key = test_h.k(2) and i.product_id = '00000000-0000-0000-0003-000000000002'), 2.50::numeric, 'price_override usato come prezzo unitario');
select is((select quantity from public.order_items i join public.orders o on o.id = i.order_id
  where o.idempotency_key = test_h.k(2) and i.product_id = '00000000-0000-0000-0003-000000000001'), 3, 'quantità salvata');
select is((select addons::text || '|' || removed_ingredients::text from public.order_items i join public.orders o on o.id = i.order_id
  where o.idempotency_key = test_h.k(2) and i.product_id = '00000000-0000-0000-0003-000000000002'), '[]|[]', 'senza scelte: addons e removed_ingredients = []');

-- ingrediente rimuovibile: prezzo invariato
select lives_ok($$select test_h.po(3, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001', '1', '{}',
  array['00000000-0000-0000-0006-000000000001']::uuid[])), p_type => 'pickup', p_email => '   ')$$, 'cipolla tolta: ok');
select is((select total from public.orders where idempotency_key = test_h.k(3)), 8.00::numeric, 'togliere un ingrediente non cambia il prezzo');
select is((select email from public.orders where idempotency_key = test_h.k(3)), 'c1@x.it', 'email solo spazi -> email del profilo');

select test_h.close_open('00000000-0000-0000-0001-0000000000c1');

-- gruppo obbligatorio soddisfatto
select lives_ok($$select test_h.po(4, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000003', '1',
  array['00000000-0000-0000-0004-000000000004']::uuid[])), p_type => 'pickup')$$, 'gruppo obbligatorio con una scelta: ok');

-- position: righe numerate 1..n nell'ordine della richiesta (non alfabetico, non per id)
select lives_ok($$select test_h.po(5, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002'),
  test_h.line('00000000-0000-0000-0003-000000000001'),
  test_h.line('00000000-0000-0000-0003-000000000003', '1', array['00000000-0000-0000-0004-000000000004']::uuid[])), p_type => 'pickup')$$,
  'ordine con tre righe');
select is((select array_agg(i.product_name order by i.position) from public.order_items i join public.orders o on o.id = i.order_id
  where o.idempotency_key = test_h.k(5)), array['Patatine','Bacon Burger','Menu'], 'righe ordinate per position = ordine della richiesta');
select is((select array_agg(i.position order by i.position) from public.order_items i join public.orders o on o.id = i.order_id
  where o.idempotency_key = test_h.k(5)), array[1,2,3]::smallint[], 'position = 1..n');
select col_type_is('public', 'order_items', 'position', 'smallint', 'order_items.position smallint');
select col_not_null('public', 'order_items', 'position', 'order_items.position not null');

-- ===========================================================================
-- Idempotenza
-- ===========================================================================
select is(test_h.po(1, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002'))),
  (select id from public.orders where idempotency_key = test_h.k(1)), 'stessa chiave -> stesso id');
select is((select total || '|' || subtotal || '|' || type || '|' || i.product_name from public.orders o join public.order_items i on i.order_id = o.id
  where o.idempotency_key = test_h.k(1)), '12.50|10.50|delivery|Bacon Burger', 'retry con payload diverso: ordine originale invariato (totali e riga)');
select is((select count(*) from public.order_items i join public.orders o on o.id = i.order_id where o.idempotency_key = test_h.k(1)), 1::bigint,
  'retry: righe non duplicate');
select is(test_h.po(1, '"payload rotto"'), (select id from public.orders where idempotency_key = test_h.k(1)),
  'retry con payload diverso/non valido restituisce l''ordine esistente');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select throws_ok($$select test_h.po(1, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')))$$,
  'P0001', 'idempotency_conflict', 'chiave di un altro utente -> idempotency_conflict');

-- Corsa simulata: un altro utente inserisce la stessa chiave DOPO i controlli di idempotenza e
-- PRIMA dell'insert di place_order (trigger BEFORE INSERT di test che inserisce la riga "concorrente").
-- Senza "on conflict do nothing" + controllo, il chiamante riceverebbe un 23505 grezzo.
reset role;
create function test_h.race_insert() returns trigger language plpgsql as $$
begin
  if pg_trigger_depth() = 1 and new.idempotency_key = test_h.k(130) then
    insert into public.orders (idempotency_key, user_id, location_id, type, time_mode, subtotal, delivery_fee, total, phone)
    values (new.idempotency_key, '00000000-0000-0000-0001-0000000000c2', new.location_id, 'pickup', 'asap', 0, 0, 0, '1');
  end if;
  return new;
end $$;
create trigger test_race before insert on public.orders for each row execute function test_h.race_insert();
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok($$select test_h.po(130, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup')$$,
  'P0001', 'idempotency_conflict', 'stessa chiave inserita da un altro utente in concorrenza -> idempotency_conflict (non 23505)');
reset role;
select is((select count(*) from public.orders where idempotency_key = test_h.k(130)), 0::bigint, 'corsa simulata: nessuna riga rimasta');
drop trigger test_race on public.orders;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';

-- ===========================================================================
-- Sede
-- ===========================================================================
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select test_h.close_open('00000000-0000-0000-0001-0000000000c1');
select throws_ok($$select test_h.po(10, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001')), p_loc => '00000000-0000-0000-0002-000000000002')$$,
  'P0001', 'orders_disabled', 'sede con orders_enabled=false -> orders_disabled');
select throws_ok($$select test_h.po(11, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001')), p_loc => '00000000-0000-0000-0002-000000000003')$$,
  'P0001', 'orders_disabled', 'sede con orders_supported=false -> orders_disabled');
select throws_ok($$select test_h.po(12, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001')), p_loc => '00000000-0000-0000-0002-0000000000ff')$$,
  'P0001', 'location_not_found', 'sede inesistente -> location_not_found');
select throws_ok($$select test_h.po(13, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001')), p_loc => null)$$,
  'P0001', 'location_not_found', 'sede null -> location_not_found');

-- ===========================================================================
-- Prodotti, opzioni, ingredienti (con DETAIL e HINT)
-- ===========================================================================
select is(test_h.err($$select test_h.po(20, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000005')))$$) - 'hint',
  '{"state":"P0001","msg":"product_unavailable","detail":"00000000-0000-0000-0003-000000000005"}'::jsonb, 'prodotto non nella sede -> product_unavailable + DETAIL');
select is(test_h.err($$select test_h.po(21, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000004')))$$) - 'hint',
  '{"state":"P0001","msg":"product_unavailable","detail":"00000000-0000-0000-0003-000000000004"}'::jsonb, 'prodotto non disponibile -> product_unavailable + DETAIL');
select is(test_h.err($$select test_h.po(22, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000006')))$$) - 'hint',
  '{"state":"P0001","msg":"product_unavailable","detail":"00000000-0000-0000-0003-000000000006"}'::jsonb, 'prodotto non disponibile nella sede -> product_unavailable + DETAIL');
select ok(test_h.err($$select test_h.po(22, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000006')))$$) ->> 'hint' <> '', 'product_unavailable ha un HINT');
select is(test_h.err($$select test_h.po(23, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001', '1', '{}',
  array['00000000-0000-0000-0006-000000000002']::uuid[])))$$) - 'hint',
  '{"state":"P0001","msg":"ingredient_not_removable","detail":"00000000-0000-0000-0006-000000000002"}'::jsonb, 'pane tolto -> ingredient_not_removable + DETAIL');
select ok(test_h.err($$select test_h.po(23, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001', '1', '{}',
  array['00000000-0000-0000-0006-000000000002']::uuid[])))$$) ->> 'hint' <> '', 'ingredient_not_removable ha un HINT');
select is(test_h.err($$select test_h.po(24, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001', '1', '{}',
  array['00000000-0000-0000-0006-000000000001','00000000-0000-0000-0006-000000000001']::uuid[])))$$) - 'hint',
  '{"state":"P0001","msg":"invalid_ingredient","detail":"00000000-0000-0000-0006-000000000001"}'::jsonb, 'ingrediente ripetuto -> invalid_ingredient + DETAIL');
select is(test_h.err($$select test_h.po(25, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001', '1', '{}',
  array['00000000-0000-0000-0006-000000000003']::uuid[])))$$) - 'hint',
  '{"state":"P0001","msg":"invalid_ingredient","detail":"00000000-0000-0000-0006-000000000003"}'::jsonb, 'ingrediente di un altro prodotto -> invalid_ingredient + DETAIL');
select ok(test_h.err($$select test_h.po(25, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001', '1', '{}',
  array['00000000-0000-0000-0006-000000000003']::uuid[])))$$) ->> 'hint' <> '', 'invalid_ingredient ha un HINT');
select is(test_h.err($$select test_h.po(26, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001', '1',
  array['00000000-0000-0000-0004-000000000001','00000000-0000-0000-0004-000000000002','00000000-0000-0000-0004-000000000003']::uuid[])))$$) - 'hint',
  '{"state":"P0001","msg":"option_limit","detail":"00000000-0000-0000-0005-000000000001"}'::jsonb, '3 extra su max 2 -> option_limit + DETAIL gruppo');
select ok(test_h.err($$select test_h.po(26, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001', '1',
  array['00000000-0000-0000-0004-000000000001','00000000-0000-0000-0004-000000000002','00000000-0000-0000-0004-000000000003']::uuid[])))$$) ->> 'hint' <> '', 'option_limit ha un HINT');
select is(test_h.err($$select test_h.po(27, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000003')), p_type => 'pickup')$$) - 'hint',
  '{"state":"P0001","msg":"option_limit","detail":"00000000-0000-0000-0005-000000000003"}'::jsonb, 'gruppo obbligatorio non scelto -> option_limit + DETAIL');
select is(test_h.err($$select test_h.po(28, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001', '1',
  array['00000000-0000-0000-0004-000000000004']::uuid[])))$$) - 'hint',
  '{"state":"P0001","msg":"invalid_option","detail":"00000000-0000-0000-0004-000000000004"}'::jsonb, 'opzione di un altro prodotto -> invalid_option + DETAIL');
select ok(test_h.err($$select test_h.po(28, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001', '1',
  array['00000000-0000-0000-0004-000000000004']::uuid[])))$$) ->> 'hint' <> '', 'invalid_option ha un HINT');
select is(test_h.err($$select test_h.po(29, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001', '1',
  array['00000000-0000-0000-0004-000000000001','00000000-0000-0000-0004-000000000001']::uuid[])))$$) - 'hint',
  '{"state":"P0001","msg":"invalid_option","detail":"00000000-0000-0000-0004-000000000001"}'::jsonb, 'opzione ripetuta -> invalid_option + DETAIL');
select is(test_h.err($$select test_h.po(30, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000003', '1',
  array['00000000-0000-0000-0004-000000000005']::uuid[])), p_type => 'pickup')$$) - 'hint',
  '{"state":"P0001","msg":"invalid_option","detail":"00000000-0000-0000-0004-000000000005"}'::jsonb, 'opzione non disponibile -> invalid_option + DETAIL');

-- ===========================================================================
-- Telefono, indirizzo, righe, quantità, limiti di testo
-- ===========================================================================
select throws_ok($$select test_h.po(40, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001')), p_address => null)$$,
  'P0001', 'address_required', 'delivery senza indirizzo -> address_required');
select throws_ok($$select test_h.po(41, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001')), p_address => '   ')$$,
  'P0001', 'address_required', 'delivery con indirizzo vuoto -> address_required');
select throws_ok($$select test_h.po(42, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001')), p_phone => '')$$,
  'P0001', 'phone_required', 'telefono vuoto -> phone_required');
select throws_ok($$select test_h.po(43, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001')), p_type => 'pickup', p_phone => null)$$,
  'P0001', 'phone_required', 'telefono null (anche pickup) -> phone_required');
select throws_ok($$select test_h.po(44, '[]')$$, 'P0001', 'empty_order', 'nessuna riga -> empty_order');
select throws_ok($$select test_h.po(45, (select jsonb_agg(test_h.line('00000000-0000-0000-0003-000000000002')) from generate_series(1, 51)), p_type => 'pickup')$$,
  'P0001', 'too_many_items', '51 righe -> too_many_items');
select lives_ok($$select test_h.po(46, (select jsonb_agg(test_h.line('00000000-0000-0000-0003-000000000002')) from generate_series(1, 50)), p_type => 'pickup')$$,
  '50 righe: ok');
select is((select count(*) from public.order_items i join public.orders o on o.id = i.order_id where o.idempotency_key = test_h.k(46)), 50::bigint, '50 righe salvate');
select test_h.close_open('00000000-0000-0000-0001-0000000000c1');

select throws_ok($$select test_h.po(47, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002', '0')))$$, 'P0001', 'invalid_quantity', 'quantità 0 -> invalid_quantity');
select throws_ok($$select test_h.po(48, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002', '21')))$$, 'P0001', 'invalid_quantity', 'quantità 21 -> invalid_quantity');
select throws_ok($$select test_h.po(49, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002', 'null')))$$, 'P0001', 'invalid_quantity', 'quantità null -> invalid_quantity');
select throws_ok($$select test_h.po(50, '[{"product_id":"00000000-0000-0000-0003-000000000002"}]')$$, 'P0001', 'invalid_quantity', 'quantità assente -> invalid_quantity');
select throws_ok($$select test_h.po(51, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002', '1.5')))$$, 'P0001', 'invalid_quantity', 'quantità 1.5 -> invalid_quantity');
select throws_ok($$select test_h.po(52, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002', '"x"')))$$, 'P0001', 'invalid_quantity', 'quantità "x" -> invalid_quantity');
select throws_ok($$select test_h.po(53, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002', '"2"')))$$, 'P0001', 'invalid_quantity', 'quantità stringa "2" -> invalid_quantity');
select throws_ok($$select test_h.po(54, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002', '1e30')))$$, 'P0001', 'invalid_quantity', 'quantità enorme -> invalid_quantity (niente 22003)');
select throws_ok($$select test_h.po(55, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002', '-1')))$$, 'P0001', 'invalid_quantity', 'quantità negativa -> invalid_quantity');
select lives_ok($$select test_h.po(56, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002', '20')), p_type => 'pickup')$$, 'quantità 20: ok');
select is((select total from public.orders where idempotency_key = test_h.k(56)), 50.00::numeric, 'quantità 20 x 2,50 = 50,00');

select lives_ok($$select test_h.po(57, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_note => repeat('n', 500))$$, 'nota di 500 caratteri: ok');
select throws_ok($$select test_h.po(58, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_note => repeat('n', 501))$$,
  'P0001', 'invalid_request', 'nota di 501 caratteri -> invalid_request');
select test_h.close_open('00000000-0000-0000-0001-0000000000c1');
select lives_ok($$select test_h.po(59, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_address => repeat('a', 300))$$, 'indirizzo di 300 caratteri: ok');
select throws_ok($$select test_h.po(60, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_address => repeat('a', 301))$$,
  'P0001', 'invalid_request', 'indirizzo di 301 caratteri -> invalid_request');
select throws_ok($$select public.place_order(null, '00000000-0000-0000-0002-000000000001', 'pickup', 'asap', null, '333', null, null, null,
  jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')))$$, 'P0001', 'invalid_request', 'chiave di idempotenza null -> invalid_request');
select throws_ok($$select public.place_order(test_h.k(62), '00000000-0000-0000-0002-000000000001', null, 'asap', null, '333', null, null, null,
  jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')))$$, 'P0001', 'invalid_request', 'tipo null -> invalid_request');
select lives_ok($$select test_h.po(63, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_phone => repeat('3', 30))$$, 'telefono di 30 caratteri: ok');
select throws_ok($$select test_h.po(64, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_phone => repeat('3', 31))$$,
  'P0001', 'invalid_request', 'telefono di 31 caratteri -> invalid_request');
select lives_ok($$select test_h.po(65, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_email => repeat('e', 254))$$, 'email di 254 caratteri: ok');
select is((select char_length(email) from public.orders where idempotency_key = test_h.k(65)), 254, 'email di 254 caratteri salvata intera');
select throws_ok($$select test_h.po(66, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_email => repeat('e', 255))$$,
  'P0001', 'invalid_request', 'email di 255 caratteri -> invalid_request');
select test_h.close_open('00000000-0000-0000-0001-0000000000c1');

-- ===========================================================================
-- Payload malformati: sempre codici di dominio, mai errori di cast
-- ===========================================================================
select throws_ok($$select test_h.po(70, '{"product_id":"x"}')$$, 'P0001', 'invalid_request', 'p_items oggetto -> invalid_request');
select throws_ok($$select test_h.po(71, '"x"')$$, 'P0001', 'invalid_request', 'p_items stringa -> invalid_request');
select throws_ok($$select test_h.po(72, null)$$, 'P0001', 'invalid_request', 'p_items null -> invalid_request');
select throws_ok($$select test_h.po(73, '[1, 2]')$$, 'P0001', 'invalid_request', 'righe non oggetto -> invalid_request');
select throws_ok($$select test_h.po(74, '[{"quantity":1}]')$$, 'P0001', 'invalid_request', 'product_id assente -> invalid_request');
select throws_ok($$select test_h.po(75, '[{"product_id":"00000000-0000-0000-0003-000000000001","quantity":1,"option_ids":"x"}]')$$,
  'P0001', 'invalid_request', 'option_ids non array -> invalid_request');
select throws_ok($$select test_h.po(76, '[{"product_id":"00000000-0000-0000-0003-000000000001","quantity":1,"removed_ingredient_ids":{"a":1}}]')$$,
  'P0001', 'invalid_request', 'removed_ingredient_ids non array -> invalid_request');
select is(test_h.err($$select test_h.po(77, '[{"product_id":"non-un-uuid","quantity":1}]')$$) - 'hint',
  '{"state":"P0001","msg":"product_unavailable","detail":"non-un-uuid"}'::jsonb, 'product_id non uuid -> product_unavailable, DETAIL = valore');
select is(test_h.err(format($$select test_h.po(78, '[{"product_id":"%s","quantity":1}]')$$, repeat('z', 200))) ->> 'detail',
  repeat('z', 100), 'DETAIL del valore malformato troncato a 100 caratteri');
select is(test_h.err($$select test_h.po(79, '[{"product_id":42,"quantity":1}]')$$) - 'hint',
  '{"state":"P0001","msg":"product_unavailable","detail":"42"}'::jsonb, 'product_id numerico -> product_unavailable');
select is(test_h.err($$select test_h.po(80, '[{"product_id":"00000000-0000-0000-0003-000000000001","quantity":1,"option_ids":["boh"]}]')$$) - 'hint',
  '{"state":"P0001","msg":"invalid_option","detail":"boh"}'::jsonb, 'option_id non uuid -> invalid_option, DETAIL = valore');
select is(test_h.err($$select test_h.po(81, '[{"product_id":"00000000-0000-0000-0003-000000000001","quantity":1,"option_ids":[5]}]')$$) - 'hint',
  '{"state":"P0001","msg":"invalid_option","detail":"5"}'::jsonb, 'option_id numerico -> invalid_option');
select is(test_h.err($$select test_h.po(82, '[{"product_id":"00000000-0000-0000-0003-000000000001","quantity":1,"removed_ingredient_ids":["boh"]}]')$$) - 'hint',
  '{"state":"P0001","msg":"invalid_ingredient","detail":"boh"}'::jsonb, 'ingrediente non uuid -> invalid_ingredient, DETAIL = valore');
select lives_ok($$select test_h.po(83, '[{"product_id":"00000000-0000-0000-0003-000000000002","quantity":1,"option_ids":null,"removed_ingredient_ids":null}]', p_type => 'pickup')$$,
  'option_ids/removed_ingredient_ids null o assenti = nessuna scelta');

-- totale oltre numeric(8,2): codice pulito
select test_h.close_open('00000000-0000-0000-0001-0000000000c1');
select lives_ok($$select test_h.po(84, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000007')), p_type => 'pickup')$$, 'totale 999999,99: ok (limite)');
select throws_ok($$select test_h.po(85, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000007')))$$,
  'P0001', 'invalid_request', 'totale oltre 999999,99 (consegna) -> invalid_request, non 22003');
select throws_ok($$select test_h.po(86, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000007', '20')), p_type => 'pickup')$$,
  'P0001', 'invalid_request', 'subtotale enorme -> invalid_request, non 22003');
select test_h.close_open('00000000-0000-0000-0001-0000000000c1');

-- ===========================================================================
-- Orari
-- ===========================================================================
select lives_ok($$select test_h.po(90, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_mode => 'scheduled',
  p_req => now() + interval '2 hours')$$, 'scheduled tra 2 ore: ok');
select is((select requested_time from public.orders where idempotency_key = test_h.k(90)), date_trunc('minute', now() + interval '2 hours'),
  'scheduled: requested_time salvato troncato al minuto');
-- troncamento al minuto (decisions §11): i secondi non arrivano mai nel database
select lives_ok($$select test_h.po(89, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_mode => 'scheduled',
  p_req => date_trunc('minute', now() + interval '2 hours') + interval '42.5 seconds')$$, 'scheduled con secondi: ok');
select is((select requested_time from public.orders where idempotency_key = test_h.k(89)), date_trunc('minute', now() + interval '2 hours'),
  'scheduled con 42,5 secondi: salvato troncato al minuto');
select test_h.close_open('00000000-0000-0000-0001-0000000000c1');
-- min_lead sul valore troncato: il primo minuto intero dopo now()+min_lead è ok
select lives_ok($$select test_h.po(91, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_mode => 'scheduled',
  p_req => date_trunc('minute', now() + interval '30 minutes') + interval '1 minute')$$, 'scheduled al primo minuto intero dopo now()+min_lead: ok');
-- now()+min_lead con i secondi: troncato cade prima di now()+min_lead -> invalid_time
-- (se now() fosse esattamente al minuto il troncamento non cambierebbe nulla: atteso ok)
select is(test_h.err($$select test_h.po(86001, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_mode => 'scheduled',
  p_req => now() + interval '30 minutes')$$) ->> 'msg',
  case when now() = date_trunc('minute', now()) then null else 'invalid_time' end,
  'scheduled a now()+min_lead con secondi: il controllo usa il valore troncato -> invalid_time');
select test_h.close_open('00000000-0000-0000-0001-0000000000c1');
select lives_ok($$select test_h.po(87, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_mode => 'scheduled',
  p_req => now() + interval '7 days')$$, 'scheduled esattamente a now()+7 giorni: ok');
-- limite dei 7 giorni sul valore troncato: +59,999 s oltre il minuto di now()+7 giorni resta ok
select lives_ok($$select test_h.po(86002, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_mode => 'scheduled',
  p_req => date_trunc('minute', now() + interval '7 days') + interval '59.999 seconds')$$,
  'scheduled a 7 giorni + secondi entro lo stesso minuto: il controllo usa il valore troncato -> ok');
select is((select requested_time from public.orders where idempotency_key = test_h.k(86002)), date_trunc('minute', now() + interval '7 days'),
  'scheduled a 7 giorni + secondi: salvato troncato');
select test_h.close_open('00000000-0000-0000-0001-0000000000c1');
select throws_ok($$select test_h.po(88, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_mode => 'scheduled',
  p_req => date_trunc('minute', now() + interval '7 days') + interval '1 minute')$$, 'P0001', 'invalid_time', 'scheduled al minuto dopo now()+7 giorni -> invalid_time');
select throws_ok($$select test_h.po(92, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_mode => 'scheduled',
  p_req => now() - interval '1 hour')$$, 'P0001', 'invalid_time', 'scheduled nel passato -> invalid_time');
select throws_ok($$select test_h.po(93, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_mode => 'scheduled',
  p_req => now() + interval '29 minutes')$$, 'P0001', 'invalid_time', 'scheduled prima di min_lead -> invalid_time');
select throws_ok($$select test_h.po(94, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_mode => 'scheduled',
  p_req => null)$$, 'P0001', 'invalid_time', 'scheduled senza orario -> invalid_time');
select throws_ok($$select test_h.po(95, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001')), p_mode => 'scheduled',
  p_req => now() + interval '2 hours', p_loc => '00000000-0000-0000-0002-000000000004')$$, 'P0001', 'invalid_time', 'scheduled su sede chiusa -> invalid_time');
select throws_ok($$select test_h.po(96, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001')),
  p_loc => '00000000-0000-0000-0002-000000000004')$$, 'P0001', 'location_closed', 'asap su sede chiusa -> location_closed');
select test_h.close_open('00000000-0000-0000-0001-0000000000c1');
select lives_ok($$select test_h.po(97, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_mode => 'asap',
  p_req => now() + interval '2 hours')$$, 'asap con requested_time valorizzato: ok');
select is((select requested_time from public.orders where idempotency_key = test_h.k(97)), null, 'asap: requested_time ignorato (null)');
reset role;
-- sede aperta solo il giorno di now()+3 giorni (ora di Roma)
update public.locations set opening_hours = jsonb_build_object(test_h.rome_day(now() + interval '3 days'), '[["00:00","24:00"]]'::jsonb)
  where id = '00000000-0000-0000-0002-000000000001';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok($$select test_h.po(98, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_mode => 'scheduled',
  p_req => now() + interval '2 hours')$$, 'P0001', 'invalid_time', 'scheduled fuori orario -> invalid_time');
select lives_ok($$select test_h.po(99, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup', p_mode => 'scheduled',
  p_req => now() + interval '3 days')$$, 'scheduled dentro gli orari ristretti: ok');
select throws_ok($$select test_h.po(100, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup')$$,
  'P0001', 'location_closed', 'asap quando la sede è chiusa adesso -> location_closed');
reset role;
update public.locations set opening_hours = (select opening_hours from public.locations where id = '00000000-0000-0000-0002-000000000002')
  where id = '00000000-0000-0000-0002-000000000001';

-- ===========================================================================
-- Non autenticato, limite ordini aperti, blocco del profilo
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok($$select test_h.po(110, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup')$$,
  'P0001', 'not_authenticated', 'senza sub -> not_authenticated');

set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c3';
select lives_ok($$select test_h.po(111, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup')$$, 'c3: 1° ordine aperto');
select lives_ok($$select test_h.po(112, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup')$$, 'c3: 2° ordine aperto');
select lives_ok($$select test_h.po(113, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup')$$, 'c3: 3° ordine aperto ok');
select throws_ok($$select test_h.po(114, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup')$$,
  'P0001', 'too_many_open_orders', 'c3: 4° ordine aperto -> too_many_open_orders');
select is(test_h.po(112, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup'),
  (select id from public.orders where idempotency_key = test_h.k(112)), 'retry idempotente funziona anche al limite');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select lives_ok($$select test_h.po(115, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup')$$,
  'il limite è per utente (c2 ordina mentre c3 è al limite)');
reset role;
update public.orders set status = 'accettato' where idempotency_key = test_h.k(111);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c3';
select lives_ok($$select test_h.po(116, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup')$$,
  'contano solo gli ordini nuovo (uno accettato libera un posto)');
reset role;

-- blocco FOR UPDATE della riga del profilo (anche per ordini senza premio)
select is((select count(*) from pgrowlocks('public.profiles') r join public.profiles p on p.ctid = r.locked_row
  where p.id = '00000000-0000-0000-0001-0000000000c4'), 0::bigint, 'c4: profilo non bloccato prima dell''ordine');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c4';
select lives_ok($$select test_h.po(120, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_type => 'pickup')$$, 'c4: ordine normale');
reset role;
select is((select r.modes from pgrowlocks('public.profiles') r join public.profiles p on p.ctid = r.locked_row
  where p.id = '00000000-0000-0000-0001-0000000000c4'), array['For Update']::text[], 'place_order blocca FOR UPDATE la riga del profilo del chiamante');

-- ===========================================================================
-- RLS: visibilità e divieti di scrittura (Review Focus 1)
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is((select count(*) from public.orders), (select count(*) from public.orders where user_id = '00000000-0000-0000-0001-0000000000c1'),
  'c1 vede solo ordini propri');
select ok((select count(*) from public.orders) > 0, 'c1 vede i propri ordini');
select is((select count(*) from public.orders where idempotency_key = test_h.k(115)), 0::bigint, 'c1 non vede l''ordine di c2');
select is((select count(*) from public.order_items i join public.orders o on o.id = i.order_id where o.idempotency_key = test_h.k(1)), 1::bigint,
  'c1 vede le righe del proprio ordine');
select is((select count(*) from public.order_items where order_id = (select id from public.orders where idempotency_key = test_h.k(1))), 1::bigint,
  'c1 vede le righe del proprio ordine (diretto)');
select is((select count(*) from public.order_items),
  (select count(*) from public.order_items i join public.orders o on o.id = i.order_id where o.user_id = '00000000-0000-0000-0001-0000000000c1'),
  'c1 vede solo righe dei propri ordini (non quelle di c2)');
select throws_ok($$update public.orders set total = 0 where idempotency_key = '00000000-0000-0000-0009-000000000001'$$, '42501', null, 'cliente: UPDATE total negato');
select throws_ok($$update public.orders set status = 'completato' where idempotency_key = '00000000-0000-0000-0009-000000000001'$$, '42501', null, 'cliente: UPDATE status negato');
select throws_ok($$update public.orders set promised_time = now() where idempotency_key = '00000000-0000-0000-0009-000000000001'$$, '42501', null, 'cliente: UPDATE promised_time negato');
select throws_ok($$insert into public.orders (idempotency_key, user_id, location_id, type, time_mode, subtotal, delivery_fee, total, phone)
  values (gen_random_uuid(), '00000000-0000-0000-0001-0000000000c1', '00000000-0000-0000-0002-000000000001', 'pickup', 'asap', 0, 0, 0, '1')$$,
  '42501', null, 'cliente: INSERT in orders negato');
select throws_ok($$delete from public.orders where idempotency_key = '00000000-0000-0000-0009-000000000001'$$, '42501', null, 'cliente: DELETE orders negato');
select throws_ok($$update public.order_items set unit_price = 0$$, '42501', null, 'cliente: UPDATE order_items negato');
select throws_ok($$insert into public.order_items (order_id, product_name, quantity, unit_price)
  values ((select id from public.orders where idempotency_key = '00000000-0000-0000-0009-000000000001'), 'x', 1, 0)$$, '42501', null, 'cliente: INSERT order_items negato');
select throws_ok($$select * from public.notifications_outbox$$, '42501', null, 'cliente: notifications_outbox illeggibile');
select throws_ok($$insert into public.notifications_outbox (user_id, kind, payload) values ('00000000-0000-0000-0001-0000000000c1', 'x', '{}')$$,
  '42501', null, 'cliente: INSERT notifications_outbox negato');
select throws_ok($$select public.opening_hours_contains('{}', now())$$, '42501', null, 'cliente: opening_hours_contains non eseguibile');
reset role;
select is((select total || '/' || status from public.orders where idempotency_key = test_h.k(1)), '12.50/completato', 'ordine invariato dopo i tentativi del cliente');
select is((select promised_time from public.orders where idempotency_key = test_h.k(1)), null, 'promised_time invariato');
select is((select unit_price from public.order_items i join public.orders o on o.id = i.order_id where o.idempotency_key = test_h.k(1)), 8.00::numeric, 'riga invariata');

-- cliente con location_id "stray" (non staff): vede solo i propri ordini, non quelli della sede
update public.profiles set location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000c2';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select is((select count(*) from public.orders), (select count(*) from public.orders where user_id = '00000000-0000-0000-0001-0000000000c2'),
  'cliente con sede stray vede solo i propri ordini');
select is((select count(*) from public.orders where idempotency_key = test_h.k(1)), 0::bigint, 'cliente con sede stray non vede gli ordini della sede');
select is((select count(*) from public.order_items i join public.orders o on o.id = i.order_id where o.idempotency_key = test_h.k(115)), 1::bigint,
  'cliente con sede stray vede le righe dei propri ordini');
select is((select count(*) from public.order_items), 1::bigint, 'cliente con sede stray: solo le righe del proprio ordine');
reset role;

-- staff della sede dell'ordine
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is((select count(*) from public.orders where idempotency_key = test_h.k(115)), 1::bigint, 'staff Lequile vede l''ordine di Lequile');
select is((select count(*) from public.orders), (select count(*) from public.orders where location_id = '00000000-0000-0000-0002-000000000001'),
  'staff Lequile vede solo ordini di Lequile');
select ok((select count(*) from public.order_items) > 0, 'staff Lequile vede le righe');
select throws_ok($$update public.orders set status = 'accettato'$$, '42501', null, 'staff: UPDATE diretto negato (solo RPC)');
-- staff di un'altra sede
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select is((select count(*) from public.orders), 0::bigint, 'staff di un''altra sede: 0 ordini');
select is((select count(*) from public.order_items), 0::bigint, 'staff di un''altra sede: 0 righe');
-- admin
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
reset role;
create temp table ref_counts as select (select count(*) from public.orders) as o, (select count(*) from public.order_items) as i;
grant select on ref_counts to authenticated;
set local role authenticated;
select is((select count(*) from public.orders), (select o from ref_counts), 'admin vede tutti gli ordini');
select is((select count(*) from public.order_items), (select i from ref_counts), 'admin vede tutte le righe');
reset role;

-- anon
set local role anon;
select throws_ok($$select public.place_order(gen_random_uuid(), '00000000-0000-0000-0002-000000000001', 'pickup', 'asap', null, '333', null, null, null, '[]')$$,
  '42501', null, 'anon non esegue place_order');
select throws_ok($$select * from public.orders$$, '42501', null, 'anon non legge orders');
select throws_ok($$select * from public.order_items$$, '42501', null, 'anon non legge order_items');
reset role;

-- ===========================================================================
-- Vincoli e FK
-- ===========================================================================
select throws_ok($$insert into public.orders (idempotency_key, location_id, type, time_mode, subtotal, delivery_fee, total, phone)
  values (gen_random_uuid(), '00000000-0000-0000-0002-000000000001', 'pickup', 'asap', 10, 2, 11, '1')$$, '23514', null, 'CHECK total = subtotal + delivery_fee');
select throws_ok($$insert into public.orders (idempotency_key, location_id, type, time_mode, subtotal, delivery_fee, total, phone)
  values (test_h.k(1), '00000000-0000-0000-0002-000000000001', 'pickup', 'asap', 0, 0, 0, '1')$$, '23505', null, 'idempotency_key univoca');
delete from public.products where id = '00000000-0000-0000-0003-000000000002';
select is((select product_id::text || '|' || product_name from public.order_items i join public.orders o on o.id = i.order_id where o.idempotency_key = test_h.k(56)),
  null, 'prodotto cancellato: product_id null nella riga (concatenazione null)');
select is((select product_name from public.order_items i join public.orders o on o.id = i.order_id where o.idempotency_key = test_h.k(56)),
  'Patatine', 'prodotto cancellato: storico conservato (nome)');
delete from auth.users where id = '00000000-0000-0000-0001-0000000000c4';
select is((select user_id from public.orders where idempotency_key = test_h.k(120)), null, 'utente cancellato: ordine conservato con user_id null');

select * from finish();
rollback;
