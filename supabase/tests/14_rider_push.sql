begin;
create extension if not exists pgtap;
select plan(148);

-- ===========================================================================
-- Notifiche ai rider e ritocchi della coda (0016): delivery_available quando una consegna diventa
-- 'pronto' (rider in turno nella sede, con token app 'rider', una sola volta per rider e ordine),
-- delivery_cancelled al rider quando lo staff annulla la consegna che sta portando, fail_outbox
-- (errore definitivo per send-push), job cron campaign-batches, privilegi ridotti di service_role.
-- Fixture (superutente). Prefissi UUID: 0001 utenti, 0002 sedi, 0003 prodotti, 0007 categorie,
-- 0009 chiavi di idempotenza (= numero dell'ordine di test).
-- c1 ("Mario Rossi") cliente; r1, r2, r4, r5 rider di Lequile (r4 senza token, r5 inizialmente
-- fuori turno); r3 rider di Lecce; e1 staff Lequile; ad admin.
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
  ('00000000-0000-0000-0001-0000000000a1', 'r1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a2', 'r2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a3', 'r3@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a4', 'r4@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a5', 'r5@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000e1', 'e1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000ad', 'ad@x.it', '{}');
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000001'
 where id in ('00000000-0000-0000-0001-0000000000a1', '00000000-0000-0000-0001-0000000000a2',
              '00000000-0000-0000-0001-0000000000a4', '00000000-0000-0000-0001-0000000000a5');
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000002' where id = '00000000-0000-0000-0001-0000000000a3';
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000e1';
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0001-0000000000ad';
insert into public.push_tokens (user_id, token, platform, app) values
  ('00000000-0000-0000-0001-0000000000a1', 'tok-r1', 'android', 'rider'),
  ('00000000-0000-0000-0001-0000000000a2', 'tok-r2', 'android', 'rider'),
  ('00000000-0000-0000-0001-0000000000a2', 'tok-r2b', 'android', 'rider'),
  ('00000000-0000-0000-0001-0000000000a3', 'tok-r3', 'android', 'rider'),
  ('00000000-0000-0000-0001-0000000000a5', 'tok-r5', 'android', 'rider'),
  ('00000000-0000-0000-0001-0000000000a4', 'tok-r4-cliente', 'android', 'customer'),
  ('00000000-0000-0000-0001-0000000000e1', 'tok-e1', 'android', 'staff');

-- ---------------------------------------------------------------------------
-- Helper di test
-- ---------------------------------------------------------------------------
create schema test_h;
grant usage on schema test_h to authenticated, anon, service_role;
-- FIXTURE: ordine accettato subito (il cliente non può avere più di 3 ordini 'nuovo')
create function test_h.acc(p_id uuid) returns uuid language sql security definer as
$$ update public.orders set status = 'accettato', promised_time = now() + interval '30 minutes' where id = p_id returning id $$;
create function test_h.k(n int) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0009-' || lpad(n::text, 12, '0'))::uuid $$;
create function test_h.po(n int, p_type text default 'delivery', p_loc uuid default '00000000-0000-0000-0002-000000000001') returns uuid
language sql as $$
  select test_h.acc(public.place_order(
    p_idempotency_key => test_h.k(n), p_location_id => p_loc, p_type => p_type::public.order_type,
    p_time_mode => 'asap', p_requested_time => null, p_phone => '333 1234567', p_email => null,
    p_address => case when p_type = 'delivery' then 'Via Roma 1, Lequile' end, p_note => 'Suonare due volte',
    p_items => jsonb_build_array(jsonb_build_object('product_id', '00000000-0000-0000-0003-000000000001', 'quantity', 1)),
    p_customer_name => null, p_address_notes => case when p_type = 'delivery' then 'Scala B' end))
$$;
create function test_h.oid(n int) returns uuid language sql stable security definer as
$$ select id from public.orders where idempotency_key = test_h.k(n) $$;
-- percorso dello staff fino a 'pronto' (come l'utente corrente)
create function test_h.ready(n int) returns void language plpgsql as $$
begin
  perform public.set_order_status(test_h.oid(n), 'in_preparazione');
  perform public.set_order_status(test_h.oid(n), 'pronto');
end $$;
-- righe di un tipo per l'ordine n come 'app:utente(ultime 2 cifre)', ordinate per utente
create function test_h.rcp(n int, p_kind text) returns text language sql stable security definer as $$
  select coalesce(string_agg(app || ':' || right(user_id::text, 2), ',' order by user_id), '')
    from public.notifications_outbox where kind = p_kind and payload ->> 'order_id' = test_h.oid(n)::text
$$;
create function test_h.pl(n int, p_kind text) returns jsonb language sql stable security definer as $$
  select payload from public.notifications_outbox where kind = p_kind and payload ->> 'order_id' = test_h.oid(n)::text limit 1
$$;
create function test_h.nk(p_kind text) returns bigint language sql stable security definer as
$$ select count(*) from public.notifications_outbox where kind = p_kind $$;
create function test_h.st(n int) returns text language sql stable security definer as
$$ select status::text from public.orders where idempotency_key = test_h.k(n) $$;
grant execute on all functions in schema test_h to authenticated, anon, service_role;

-- ===========================================================================
-- Catalogo
-- ===========================================================================
select ok((select prosecdef and 'search_path=""' = any(proconfig) from pg_proc where oid = f::regprocedure), f || ': security definer e search_path vuoto')
  from unnest(array['public.enqueue_delivery_available_push()', 'public.enqueue_delivery_cancelled_push()', 'public.enqueue_delivery_released_push()',
                    'public.fail_outbox(uuid,integer,text)', 'public.schedule_campaign_jobs()', 'public.schedule_campaign_jobs_cron()']) f;
select is((select proacl::text from pg_proc where oid = f::regprocedure), '{postgres=X/postgres}', f || ': interna, nessun client la esegue')
  from unnest(array['public.enqueue_delivery_available_push()', 'public.enqueue_delivery_cancelled_push()', 'public.enqueue_delivery_released_push()',
                    'public.schedule_campaign_jobs()', 'public.schedule_campaign_jobs_cron()']) f;
select is((select proacl::text from pg_proc where oid = 'public.fail_outbox(uuid,integer,text)'::regprocedure), '{postgres=X/postgres,service_role=X/postgres}',
  'fail_outbox: EXECUTE solo a service_role');
select is((select prorettype::regtype::text from pg_proc where oid = 'public.fail_outbox(uuid,integer,text)'::regprocedure), 'boolean', 'fail_outbox restituisce boolean');
select is((select string_agg(tgname || ':' || (pg_get_triggerdef(t.oid) ~ v.e and t.tgfoid = v.f::regprocedure and t.tgenabled = 'O')::text, ',' order by tgname) from pg_trigger t
            join (values ('orders_delivery_available_push', 'AFTER UPDATE OF status ON public.orders FOR EACH ROW WHEN \(\(\(new.status = ''pronto''::order_status\) AND \(old.status <> ''pronto''::order_status\) AND \(new.type = ''delivery''::order_type\)\)\) EXECUTE', 'public.enqueue_delivery_available_push()'),
                         ('orders_delivery_cancelled_push', 'AFTER UPDATE OF status ON public.orders FOR EACH ROW WHEN \(\(\(new.status = ''annullato''::order_status\) AND \(old.status = ''in_consegna''::order_status\)\)\) EXECUTE', 'public.enqueue_delivery_cancelled_push()'),
                         ('orders_delivery_released_push', 'AFTER UPDATE OF rider_id ON public.orders FOR EACH ROW WHEN \(\(\(old.rider_id IS NOT NULL\) AND \(new.rider_id IS NULL\) AND \(old.status = ''in_consegna''::order_status\) AND \(new.status = ''pronto''::order_status\)\)\) EXECUTE', 'public.enqueue_delivery_released_push()')) v(n, e, f)
              on v.n = t.tgname where tgrelid = 'public.orders'::regclass and t.tgname like 'orders_delivery_%'),
  'orders_delivery_available_push:true,orders_delivery_cancelled_push:true,orders_delivery_released_push:true',
  'trigger delivery_available (pronto, consegna), delivery_cancelled (in_consegna -> annullato), delivery_released (rilascio), per riga');
select has_index('public', 'notifications_outbox', i, 'indice ' || i)
  from unnest(array['notifications_outbox_campaign_promo_idx', 'notifications_outbox_delivery_available_idx']) i;
select is((select pg_get_indexdef(i::regclass) ~ e from (values
    ('public.notifications_outbox_campaign_promo_idx', 'ON public.notifications_outbox USING btree \(user_id, created_at\) WHERE \(kind = ''campaign_promotion''::text\)'),
    ('public.notifications_outbox_delivery_available_idx', 'ON public.notifications_outbox USING btree \(\(\(payload ->> ''order_id''::text\)\), user_id\) WHERE \(kind = ''delivery_available''::text\)')) v(i, e)
    where v.i = x), true, x || ': definizione parziale attesa')
  from unnest(array['public.notifications_outbox_campaign_promo_idx', 'public.notifications_outbox_delivery_available_idx']) x;

-- service_role: solo ciò che serve a send-push (M10)
-- su ogni tabella dello schema public: solo push_tokens (select, delete) e la coda (select); sulle
-- colonne solo lo stato della coda (update) e id/stato degli ordini (select)
select is((select coalesce(array_agg(distinct p.privilege_type::text order by p.privilege_type::text), '{}')
             from pg_class c, aclexplode(c.relacl) p where c.oid = ('public.' || quote_ident(t.tablename))::regclass and p.grantee = 'service_role'::regrole),
          case t.tablename when 'push_tokens' then '{DELETE,SELECT}'::text[] when 'notifications_outbox' then '{SELECT}' else '{}' end,
          'service_role su ' || t.tablename || ': solo i privilegi di send-push')
  from pg_tables t where t.schemaname = 'public';
select is((select count(*) from pg_tables where schemaname = 'public'), 22::bigint, 'tabelle di public controllate: 22 (delivery_zones dal 0021)');
select is((select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace, aclexplode(coalesce(c.relacl, acldefault('s', c.relowner))) p
            where n.nspname = 'public' and c.relkind = 'S' and p.grantee = 'service_role'::regrole), 0::bigint,
  'sequenze esistenti di public: nessun privilegio a service_role');
-- M12: privilegi di default dello schema public (ruolo delle migrazioni) senza service_role
select is((select count(*) from pg_default_acl d join pg_namespace n on n.oid = d.defaclnamespace, aclexplode(d.defaclacl) p
            where n.nspname = 'public' and d.defaclrole = current_user::regrole and d.defaclobjtype = o and p.grantee = 'service_role'::regrole), 0::bigint,
  'privilegi di default (' || o::text || '): nessuno a service_role')
  from unnest(array['r', 'S', 'f']::"char"[]) o;
create table public.test_m12 (id int);
create sequence public.test_m12_seq;
create function public.test_m12_fn() returns int language sql as 'select 1';
revoke all on function public.test_m12_fn() from public;
select is(has_table_privilege('service_role', 'public.test_m12', 'select') or has_table_privilege('service_role', 'public.test_m12', 'insert')
          or has_sequence_privilege('service_role', 'public.test_m12_seq', 'usage') or has_function_privilege('service_role', 'public.test_m12_fn()', 'execute'),
  false, 'oggetti nuovi di public: service_role non eredita privilegi');
select is(has_table_privilege('authenticated', 'public.test_m12', 'select'), true, 'gli altri privilegi di default restano (authenticated)');
drop table public.test_m12; drop sequence public.test_m12_seq; drop function public.test_m12_fn();
select is((select string_agg(c.relname || '.' || a.attname || ':' || p.privilege_type, ',' order by c.relname, a.attname, p.privilege_type)
             from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace, aclexplode(a.attacl) p
            where n.nspname = 'public' and p.grantee = 'service_role'::regrole),
  'notifications_outbox.attempts:UPDATE,notifications_outbox.failed_at:UPDATE,notifications_outbox.last_error:UPDATE,notifications_outbox.locked_until:UPDATE,notifications_outbox.next_attempt_at:UPDATE,notifications_outbox.sent_at:UPDATE,orders.id:SELECT,orders.status:SELECT',
  'service_role: privilegi di colonna solo sullo stato della coda e su id/stato degli ordini');
select is(has_column_privilege('service_role', 'public.orders', c, 'select'), c in ('id', 'status'), 'service_role SELECT di orders.' || c || ': ' || (c in ('id', 'status'))::text)
  from unnest(array['id', 'status', 'user_id', 'phone', 'email', 'address', 'address_notes', 'customer_name', 'note', 'total', 'location_id', 'rider_id']) c;
select is(has_table_privilege('service_role', 'public.push_tokens', p), p in ('select', 'delete'), 'service_role ' || p || ' su push_tokens: ' || (p in ('select', 'delete'))::text)
  from unnest(array['select', 'insert', 'update', 'delete', 'truncate', 'references', 'trigger']) p;
set local role service_role;
select is((select count(*) from public.orders where status = 'nuovo'), 0::bigint, 'service_role legge id e stato degli ordini (send-push: controllo degli avvisi obsoleti)');
select throws_ok($$select phone from public.orders$$, '42501', 'permission denied for table orders', 'service_role non legge il telefono');
select throws_ok($$select * from public.orders$$, '42501', 'permission denied for table orders', 'service_role non legge tutte le colonne');
select throws_ok($$select full_name from public.profiles$$, '42501', 'permission denied for table profiles', 'service_role non legge i profili');
reset role;

-- ===========================================================================
-- Turni: r1, r2, r4 (Lequile, r4 senza token rider), r3 (Lecce) in turno; r5 fuori turno
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok($$select public.start_shift()$$, 'r1 apre il turno');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select lives_ok($$select public.start_shift()$$, 'r2 apre il turno');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a3';
select lives_ok($$select public.start_shift()$$, 'r3 apre il turno');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a4';
select lives_ok($$select public.start_shift()$$, 'r4 apre il turno');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select lives_ok($$select test_h.po(1), test_h.po(2, 'pickup'), test_h.po(3, 'delivery', '00000000-0000-0000-0002-000000000002'),
  test_h.po(4), test_h.po(5), test_h.po(6), test_h.po(7), test_h.po(8, 'delivery', '00000000-0000-0000-0002-000000000002'), test_h.po(9), test_h.po(10), test_h.po(11)$$,
  'c1 crea gli ordini 1..11');
select is(test_h.nk('delivery_available'), 0::bigint, 'ordini nuovi: nessun avviso ai rider');

-- ===========================================================================
-- delivery_available
-- ===========================================================================
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok($$select test_h.ready(1)$$, 'staff porta l''ordine 1 (consegna, Lequile) a pronto');
select is(test_h.rcp(1, 'delivery_available'), 'rider:a1,rider:a2', 'ordine 1: avviso a r1 e r2 (in turno a Lequile, con token); non a r3 (Lecce), r4 (senza token rider), r5 (fuori turno)');
select is(test_h.pl(1, 'delivery_available'), jsonb_build_object('order_id', test_h.oid(1), 'location_id', '00000000-0000-0000-0002-000000000001'),
  'payload esatto {order_id, location_id}: nessun dato personale');
select lives_ok($$select test_h.ready(2)$$, 'staff porta l''ordine 2 (asporto) a pronto');
select is(test_h.rcp(2, 'delivery_available'), '', 'asporto pronto: nessun avviso ai rider');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok($$select test_h.ready(3)$$, 'admin porta l''ordine 3 (consegna, Lecce) a pronto');
select is(test_h.rcp(3, 'delivery_available'), 'rider:a3', 'ordine 3: solo r3 (Lecce)');

-- rilascio: torna pronto; nessun doppione per chi l'ha già ricevuto, il nuovo rider in turno sì
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(1)), 'r1 prende l''ordine 1');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a5';
select lives_ok($$select public.start_shift()$$, 'r5 apre il turno');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.release_delivery(%L)', test_h.oid(1)), 'r1 rilascia l''ordine 1 (torna pronto)');
select is(test_h.rcp(1, 'delivery_released'), '', 'rilascio volontario del rider: nessun delivery_released');
select is(test_h.rcp(1, 'delivery_available'), 'rider:a1,rider:a2,rider:a5', 'dopo il rilascio: solo r5 riceve l''avviso (r1 e r2 lo hanno già avuto)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(1)), 'r2 prende l''ordine 1');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.release_delivery(%L)', test_h.oid(1)), 'lo staff rilascia l''ordine 1');
select is(test_h.rcp(1, 'delivery_available'), 'rider:a1,rider:a2,rider:a5', 'secondo rilascio: nessun doppione');
select is(test_h.rcp(1, 'delivery_released'), 'rider:a2', 'rilascio forzato dallo staff: delivery_released a r2 (il rider che l''aveva)');
select is(test_h.pl(1, 'delivery_released'), jsonb_build_object('order_id', test_h.oid(1)), 'payload delivery_released esatto {order_id}');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a5';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(1)), 'r5 prende l''ordine 1');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok(format('select public.release_delivery(%L)', test_h.oid(1)), 'l''admin rilascia l''ordine 1');
select is(test_h.rcp(1, 'delivery_released'), 'rider:a2,rider:a5', 'rilascio forzato dall''admin: delivery_released a r5');
reset role;
update public.orders set status = 'in_consegna', rider_id = '00000000-0000-0000-0001-0000000000a1' where id = test_h.oid(1);
update public.orders set status = 'pronto', rider_id = null where id = test_h.oid(1);
select is(test_h.rcp(1, 'delivery_released'), 'rider:a1,rider:a2,rider:a5', 'correzione da SQL (nessun utente): il rider viene avvisato');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a4';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(1)), 'r4 (senza token rider) prende l''ordine 1');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.release_delivery(%L)', test_h.oid(1)), 'lo staff rilascia l''ordine 1 di r4');
select is(test_h.rcp(1, 'delivery_released'), 'rider:a1,rider:a2,rider:a5', 'r4 senza token rider: nessun delivery_released');

-- turno chiuso: nessun avviso
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a3';
select lives_ok($$select public.end_shift()$$, 'r3 chiude il turno');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok($$select test_h.ready(8)$$, 'admin porta l''ordine 8 (Lecce) a pronto');
select is(test_h.rcp(8, 'delivery_available'), '', 'nessun rider in turno a Lecce: nessun avviso');

-- un errore nel trigger non blocca lo staff (WARNING, nessuna riga)
reset role;
alter table public.notifications_outbox add constraint test_reject_delivery check (kind not in ('delivery_available', 'delivery_cancelled', 'delivery_released')) not valid;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok($$select test_h.ready(9)$$, 'la coda rifiuta delivery_available: l''ordine 9 diventa comunque pronto');
select is(test_h.st(9) || '|' || test_h.rcp(9, 'delivery_available'), 'pronto|', 'trigger in errore: ordine pronto, nessuna riga');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(9)), 'r1 prende l''ordine 9');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.release_delivery(%L)', test_h.oid(9)), 'la coda rifiuta delivery_released: il rilascio dello staff riesce comunque');
select is(test_h.st(9) || '|' || test_h.rcp(9, 'delivery_released'), 'pronto|', 'trigger in errore: ordine pronto, nessuna riga');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(9)), 'r1 riprende l''ordine 9');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.set_order_status(%L, ''annullato'')', test_h.oid(9)), 'la coda rifiuta delivery_cancelled: l''annullo riesce comunque');
select is(test_h.st(9) || '|' || test_h.rcp(9, 'delivery_cancelled'), 'annullato|', 'trigger in errore: ordine annullato, nessuna riga');
reset role;
alter table public.notifications_outbox drop constraint test_reject_delivery;

-- ===========================================================================
-- delivery_cancelled (M4): lo staff annulla la consegna che il rider sta portando
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok($$select test_h.ready(4), test_h.ready(5), test_h.ready(6), test_h.ready(7), test_h.ready(10), test_h.ready(11)$$, 'ordini 4, 5, 6, 7, 10, 11 pronti');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(4)), 'r2 prende l''ordine 4');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a4';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(5)), 'r4 (senza token rider) prende l''ordine 5');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(6)), 'r1 prende l''ordine 6');
select lives_ok(format('select public.complete_delivery(%L, ''cash'')', test_h.oid(6)), 'r1 consegna l''ordine 6');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.set_order_status(%L, ''annullato'')', test_h.oid(4)), 'lo staff annulla l''ordine 4 (in consegna con r2)');
select is(test_h.rcp(4, 'delivery_cancelled'), 'rider:a2', 'ordine 4: delivery_cancelled solo a r2');
select is(test_h.pl(4, 'delivery_cancelled'), jsonb_build_object('order_id', test_h.oid(4)), 'payload esatto {order_id}');
select lives_ok(format('select public.set_order_status(%L, ''annullato'')', test_h.oid(5)), 'lo staff annulla l''ordine 5 (in consegna con r4)');
select is(test_h.rcp(5, 'delivery_cancelled'), '', 'r4 senza token rider: nessuna riga');
select lives_ok(format('select public.set_order_status(%L, ''annullato'')', test_h.oid(7)), 'lo staff annulla l''ordine 7 (pronto, senza rider)');
select is(test_h.rcp(7, 'delivery_cancelled'), '', 'annullo di un ordine pronto: nessun avviso');
select lives_ok(format('select public.set_order_status(%L, ''in_consegna''), public.set_order_status(%L, ''annullato'')', test_h.oid(10), test_h.oid(10)),
  'lo staff mette l''ordine 10 in consegna a mano (senza rider) e lo annulla');
select is(test_h.rcp(10, 'delivery_cancelled'), '', 'consegna senza rider annullata: nessun avviso');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(11)), 'r1 prende l''ordine 11');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok(format('select public.set_order_status(%L, ''annullato'')', test_h.oid(11)), 'l''admin annulla l''ordine 11 (in consegna con r1)');
select is(test_h.rcp(11, 'delivery_cancelled'), 'rider:a1', 'annullo dell''admin: delivery_cancelled a r1');
reset role;
select is(test_h.nk('delivery_cancelled'), 2::bigint, 'in tutto due delivery_cancelled (ordini 4 e 11)');
select is((select count(*) from public.notifications_outbox where kind in ('delivery_available', 'delivery_cancelled', 'delivery_released')
             and ((payload - 'order_id' - 'location_id')::text ~* '(Mario|Rossi|333|Roma|Scala|Suonare|@)' or app <> 'rider')), 0::bigint,
  'avvisi ai rider: solo app rider, nessun dato personale nei payload');
-- il cliente continua a ricevere il proprio order_status di annullo
select is(test_h.rcp(4, 'order_status'), 'customer:c1,customer:c1,customer:c1,customer:c1', 'ordine 4: il cliente ha i suoi order_status (in_preparazione, pronto, in_consegna, annullato)');

-- ===========================================================================
-- fail_outbox: errore definitivo con il gettone della presa
-- ===========================================================================
delete from public.notifications_outbox;
insert into public.notifications_outbox (id, user_id, app, kind, payload) values
  ('00000000-0000-0000-0008-000000000001', '00000000-0000-0000-0001-0000000000c1', 'customer', 'boh', '{}'),
  ('00000000-0000-0000-0008-000000000002', '00000000-0000-0000-0001-0000000000c1', 'customer', 'boh', '{}');
update public.notifications_outbox set next_attempt_at = now() + interval '1 hour' where id = '00000000-0000-0000-0008-000000000002';
set local role service_role;
select is((select string_agg(right(id::text, 1) || ':' || attempts, ',') from public.claim_outbox_batch(10)), '1:1', 'claim: presa la riga 1 (gettone 1)');
select is(public.fail_outbox('00000000-0000-0000-0008-000000000001', 2, 'permanent: x'), false, 'gettone sbagliato: false');
select is(public.fail_outbox('00000000-0000-0000-0008-000000000002', 0, 'permanent: x'), false, 'riga non presa: false');
select is(public.fail_outbox('00000000-0000-0000-0008-000000000001', 1, 'permanent: unknown kind boh' || repeat('x', 600)), true, 'gettone giusto: true');
select is(public.fail_outbox('00000000-0000-0000-0008-000000000001', 1, 'di nuovo'), false, 'seconda chiusura: false');
reset role;
-- difesa: una riga già fallita ma ancora bloccata (stato non prodotto dal codice) non si richiude né perde l'errore
update public.notifications_outbox set locked_until = now() + interval '1 minute' where id = '00000000-0000-0000-0008-000000000001';
set local role service_role;
select is(public.fail_outbox('00000000-0000-0000-0008-000000000001', 1, 'di nuovo'), false, 'riga già fallita (anche se bloccata): false');
reset role;
update public.notifications_outbox set locked_until = null where id = '00000000-0000-0000-0008-000000000001';
select is((select (failed_at = now())::text || '|' || coalesce(locked_until::text, 'null') || '|' || coalesce(sent_at::text, 'null') || '|' || char_length(last_error) || '|' || left(last_error, 28) || '|' || attempts
             from public.notifications_outbox where id = '00000000-0000-0000-0008-000000000001'),
  'true|null|null|500|permanent: unknown kind bohx|1', 'riga fallita subito (failed_at), sbloccata, errore troncato a 500, nessun altro tentativo');
select is((select coalesce(failed_at::text, 'null') || '|' || attempts from public.notifications_outbox where id = '00000000-0000-0000-0008-000000000002'), 'null|0', 'la riga non presa è intatta');
set local role service_role;
select is((select count(*) from public.claim_outbox_batch(10)), 0::bigint, 'la riga fallita non viene più presa');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok($$select public.fail_outbox(gen_random_uuid(), 1, 'x')$$, '42501', 'permission denied for function fail_outbox', 'admin (authenticated): fail_outbox negata');
reset role;
set local role anon;
select throws_ok($$select public.fail_outbox(gen_random_uuid(), 1, 'x')$$, '42501', 'permission denied for function fail_outbox', 'anon: fail_outbox negata');
reset role;

-- ===========================================================================
-- Cron: campaign-batches (finto schema cron, come in 07_push)
-- ===========================================================================
select is(public.schedule_campaign_jobs(), 'pg_cron non disponibile: nessun job', 'schedule_campaign_jobs senza pg_cron: nessun job, nessun errore');
create schema cron;
create table cron.job (jobid bigserial primary key, jobname text unique, schedule text, command text);
create function cron.schedule(job_name text, schedule text, command text) returns bigint language sql as
$$ insert into cron.job (jobname, schedule, command) values (job_name, schedule, command) returning jobid $$;
create function cron.unschedule(job_id bigint) returns boolean language sql as
$$ delete from cron.job where jobid = job_id returning true $$;
insert into cron.job (jobname, schedule, command) values ('campaign-batches', '0 0 * * *', 'vecchio'), ('altro-job', '* * * * *', 'select 1');
select is(public.schedule_campaign_jobs_cron(), 1, 'schedule_campaign_jobs_cron: 1 job');
select is(public.schedule_campaign_jobs_cron(), 1, 'rieseguita: idempotente');
select is((select string_agg(jobname || '|' || schedule || '|' || command, E'\n' order by jobname) from cron.job),
  E'altro-job|* * * * *|select 1\ncampaign-batches|* * * * *|select public.run_campaign_batches()', 'job campaign-batches ogni minuto; gli altri job restano');
select lives_ok((select command from cron.job where jobname = 'campaign-batches'), 'il comando del job si esegue');
drop schema cron cascade;

select * from finish();
rollback;
