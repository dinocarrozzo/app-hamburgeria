begin;
create extension if not exists pgtap;
select plan(333);

-- ===========================================================================
-- 07 notifiche push (decisions §9.1): trigger del nuovo ordine (constraint trigger DIFFERITO:
-- gira al commit, quando le righe dell'ordine esistono), rinvii degli ordini non visti,
-- funzioni del mittente (claim_outbox_batch / finish_outbox), grant a service_role,
-- cablaggio pg_cron/pg_net protetto.
--
-- pgTAP gira in UNA transazione che finisce con rollback: il trigger differito non arriverebbe
-- mai al commit. Lo si fa scattare con "set constraints public.orders_new_order_push immediate",
-- che esegue subito gli eventi in sospeso (come farebbe il commit), e poi lo si rimette deferred.
-- now() è fisso per tutta la transazione.
--
-- Fixture (superutente). Prefissi UUID: 0001 utenti, 0002 sedi, 0003 prodotti, 0007 categorie,
-- 0009 chiavi di idempotenza, 0012 righe outbox, 0013 ordini inseriti direttamente.
-- Utenti: c1..c7 clienti (c4 ha un token 'staff' inserito da superutente: ex staff retrocesso),
-- e1 staff Lequile con token staff, e2 staff Lequile senza token, e3 staff Lequile con solo token
-- customer, e4 staff Lecce con token staff, a1 admin con token staff, a2 admin con solo token customer.
-- ===========================================================================
insert into public.locations (id, name, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes) values
  ('00000000-0000-0000-0002-000000000001', 'Lequile', '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true, true, 2.00, 30),
  ('00000000-0000-0000-0002-000000000002', 'Lecce',   '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true, true, 1.00, 30),
  ('00000000-0000-0000-0002-000000000003', 'Chiusa',  '{}', true, true, 2.00, 30),
  ('00000000-0000-0000-0002-000000000004', 'Vuota',   '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true, true, 0.00, 30);
insert into public.categories (id, name) values ('00000000-0000-0000-0007-000000000001', 'Panini');
insert into public.products (id, category_id, name, base_price, available) values
  ('00000000-0000-0000-0003-000000000001', '00000000-0000-0000-0007-000000000001', 'Burger', 8.00, true),
  ('00000000-0000-0000-0003-000000000002', '00000000-0000-0000-0007-000000000001', 'Patatine', 3.00, true),
  ('00000000-0000-0000-0003-000000000003', '00000000-0000-0000-0007-000000000001', 'Bibita', 2.00, true);
insert into public.location_products (location_id, product_id)
  select l, p from unnest(array['00000000-0000-0000-0002-000000000001','00000000-0000-0000-0002-000000000002','00000000-0000-0000-0002-000000000004']::uuid[]) l,
                   unnest(array['00000000-0000-0000-0003-000000000001','00000000-0000-0000-0003-000000000002','00000000-0000-0000-0003-000000000003']::uuid[]) p;

insert into auth.users (id, email, raw_user_meta_data)
  select ('00000000-0000-0000-0001-0000000000' || u)::uuid, u || '@x.it', '{}'
    from unnest(array['c1','c2','c3','c4','c5','c6','c7','e1','e2','e3','e4','a1','a2']) u;
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000001'
 where id in ('00000000-0000-0000-0001-0000000000e1', '00000000-0000-0000-0001-0000000000e2', '00000000-0000-0000-0001-0000000000e3');
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000002' where id = '00000000-0000-0000-0001-0000000000e4';
update public.profiles set role = 'admin' where id in ('00000000-0000-0000-0001-0000000000a1', '00000000-0000-0000-0001-0000000000a2');
insert into public.push_tokens (user_id, token, platform, app) values
  ('00000000-0000-0000-0001-0000000000c1', 'tok-c1', 'android', 'customer'),
  ('00000000-0000-0000-0001-0000000000c4', 'tok-c4-staff', 'android', 'staff'),
  ('00000000-0000-0000-0001-0000000000e1', 'tok-e1', 'android', 'staff'),
  ('00000000-0000-0000-0001-0000000000e1', 'tok-e1-bis', 'android', 'staff'),
  ('00000000-0000-0000-0001-0000000000e3', 'tok-e3', 'android', 'customer'),
  ('00000000-0000-0000-0001-0000000000e4', 'tok-e4', 'android', 'staff'),
  ('00000000-0000-0000-0001-0000000000a1', 'tok-a1', 'android', 'staff'),
  ('00000000-0000-0000-0001-0000000000a2', 'tok-a2', 'android', 'customer');

-- ---------------------------------------------------------------------------
-- Helper (schema della transazione, annullato col rollback)
-- ---------------------------------------------------------------------------
create schema test_h;
grant usage on schema test_h to authenticated, anon, service_role;
create function test_h.k(n int) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0009-' || lpad(n::text, 12, '0'))::uuid $$;
create function test_h.u(p text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0001-0000000000' || p)::uuid $$;
create function test_h.loc(n int) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0002-' || lpad(n::text, 12, '0'))::uuid $$;
create function test_h.ob(n int) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0012-' || lpad(n::text, 12, '0'))::uuid $$;
create function test_h.ro(n int) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0013-' || lpad(n::text, 12, '0'))::uuid $$;
create function test_h.line(p int, q int) returns jsonb language sql immutable as
$$ select jsonb_build_object('product_id', ('00000000-0000-0000-0003-' || lpad(p::text, 12, '0'))::uuid, 'quantity', q) $$;
create function test_h.po(p_key int, p_items jsonb, p_loc int default 1, p_type text default 'delivery', p_mode text default 'asap', p_req timestamptz default null)
returns uuid language sql as $$
  select public.place_order(test_h.k(p_key), test_h.loc(p_loc), p_type::public.order_type, p_mode::public.time_mode,
    p_req, '333 1234567', null, 'Via Roma 1', null, p_items, null)
$$;
-- id dell'ordine con chiave n (letto da superutente)
create function test_h.oid(n int) returns uuid language sql stable security definer as
$$ select id from public.orders where idempotency_key = test_h.k(n) $$;
-- destinatari (ultime 2 cifre dell'id utente, ordinati) delle righe outbox di un ordine e di un kind
create function test_h.rcp(p_order uuid, p_kind text) returns text language sql stable security definer as
$$ select coalesce(string_agg(right(user_id::text, 2), ',' order by right(user_id::text, 2)), '')
     from public.notifications_outbox where payload ->> 'order_id' = p_order::text and kind = p_kind $$;
-- payload distinti delle righe outbox di un ordine e di un kind (deve essere uno solo)
create function test_h.pl(p_order uuid, p_kind text) returns jsonb language sql stable security definer as
$$ select case when count(distinct payload) = 1 then min(payload::text)::jsonb end
     from public.notifications_outbox where payload ->> 'order_id' = p_order::text and kind = p_kind $$;
-- righe outbox di un kind
create function test_h.nk(p_kind text) returns bigint language sql stable security definer as
$$ select count(*) from public.notifications_outbox where kind = p_kind $$;
create function test_h.alert(p_order uuid) returns timestamptz language sql stable security definer as
$$ select last_alert_at from public.orders where id = p_order $$;
-- beneficiari di EXECUTE (escluso il proprietario; 'PUBLIC' per il grantee 0), ordinati
create function test_h.fn_grantees(p regprocedure) returns text language sql stable as
$$ select coalesce(string_agg(case when a.grantee = 0 then 'PUBLIC' else a.grantee::regrole::text end, ',' order by 1), '')
     from pg_proc f, aclexplode(f.proacl) a
    where f.oid = p and a.privilege_type = 'EXECUTE' and a.grantee <> f.proowner $$;
-- esegue un'istruzione di scrittura come ruolo corrente e restituisce le righe toccate
create function test_h.nrows(p_sql text) returns bigint language plpgsql as
$$ declare r bigint; begin execute p_sql; get diagnostics r = row_count; return r; end $$;
-- unseen_reminder_minutes() con l'impostazione al valore v (solo per questa chiamata)
create function test_h.urm(v text) returns int language plpgsql as
$$ declare r int; begin perform set_config('app.settings.unseen_reminder_minutes', v, true); r := public.unseen_reminder_minutes();
   perform set_config('app.settings.unseen_reminder_minutes', '', true); return r; end $$;
-- chiamate registrate dal finto net.http_post (sezione cablaggio)
create table test_h.calls (n serial, url text, body jsonb, headers jsonb, timeout_ms int);
grant execute on all functions in schema test_h to authenticated, anon, service_role;


-- ===========================================================================
-- Catalogo: funzioni (security definer, search_path vuoto, ACL esatte), trigger, grant
-- ===========================================================================
select is((select prosecdef from pg_proc where oid = f::regprocedure), true, f || ': security definer')
  from unnest(array['public.enqueue_new_order_push()','public.push_staff_recipients(uuid)','public.enqueue_unseen_order_reminders(integer)',
                    'public.claim_outbox_batch(integer)','public.finish_outbox(uuid,integer,boolean,text,integer)','public.request_push_drain(text)',
                    'public.notify_push_sender()','public.cleanup_notifications_outbox()','public.schedule_push_jobs()',
                    'public.unseen_reminder_minutes()','public.cron_push_drain()','public.schedule_push_jobs_cron(boolean)']) f;
select ok((select 'search_path=""' = any(proconfig) from pg_proc where oid = f::regprocedure), f || ': search_path vuoto')
  from unnest(array['public.enqueue_new_order_push()','public.push_staff_recipients(uuid)','public.enqueue_unseen_order_reminders(integer)',
                    'public.claim_outbox_batch(integer)','public.finish_outbox(uuid,integer,boolean,text,integer)','public.request_push_drain(text)',
                    'public.notify_push_sender()','public.cleanup_notifications_outbox()','public.schedule_push_jobs()',
                    'public.unseen_reminder_minutes()','public.cron_push_drain()','public.schedule_push_jobs_cron(boolean)']) f;
select is(test_h.fn_grantees(f::regprocedure), g, f || ': EXECUTE a [' || g || '] (oltre al proprietario)')
  from (values ('public.enqueue_unseen_order_reminders(integer)', 'service_role'),
               ('public.claim_outbox_batch(integer)', 'service_role'),
               ('public.finish_outbox(uuid,integer,boolean,text,integer)', 'service_role'),
               ('public.enqueue_new_order_push()', ''),
               ('public.push_staff_recipients(uuid)', ''),
               ('public.request_push_drain(text)', ''),
               ('public.notify_push_sender()', ''),
               ('public.cleanup_notifications_outbox()', ''),
               ('public.schedule_push_jobs()', ''),
               ('public.unseen_reminder_minutes()', 'service_role'),
               ('public.cron_push_drain()', ''),
               ('public.schedule_push_jobs_cron(boolean)', '')) v(f, g);
select is(to_regprocedure('public.finish_outbox(uuid,boolean,text,integer)'), null, 'la vecchia firma di finish_outbox (senza gettone) non esiste');
select is(has_function_privilege(r, f, 'execute'), r = 'service_role', r || ' EXECUTE su ' || f || ': ' || (r = 'service_role')::text)
  from unnest(array['public.enqueue_unseen_order_reminders(integer)','public.claim_outbox_batch(integer)','public.finish_outbox(uuid,integer,boolean,text,integer)','public.unseen_reminder_minutes()']) f,
       unnest(array['anon','authenticated','service_role']) r;
select is(has_function_privilege(r, f, 'execute'), false, r || ' senza EXECUTE su ' || f)
  from unnest(array['public.enqueue_new_order_push()','public.push_staff_recipients(uuid)','public.request_push_drain(text)',
                    'public.notify_push_sender()','public.cleanup_notifications_outbox()','public.schedule_push_jobs()',
                    'public.cron_push_drain()','public.schedule_push_jobs_cron(boolean)']) f,
       unnest(array['anon','authenticated','service_role']) r;

select is((select t.tgconstraint <> 0 and t.tgdeferrable and t.tginitdeferred and t.tgenabled = 'O'
                  and t.tgfoid = 'public.enqueue_new_order_push()'::regprocedure
                  and (t.tgtype & 1) = 1 /* row */ and (t.tgtype & 4) = 4 /* insert */ and (t.tgtype & 2) = 0 /* after */
             from pg_trigger t where t.tgrelid = 'public.orders'::regclass and t.tgname = 'orders_new_order_push'), true,
  'orders_new_order_push: constraint trigger AFTER INSERT FOR EACH ROW, deferrable initially deferred, su enqueue_new_order_push');
select is((select (t.tgtype & 1) = 0 /* statement */ and (t.tgtype & 4) = 4 and t.tgtype & 2 = 0 and t.tgenabled = 'O'
                  and t.tgfoid = 'public.notify_push_sender()'::regprocedure and t.tgnewtable is not null
             from pg_trigger t where t.tgrelid = 'public.notifications_outbox'::regclass and t.tgname = 'notifications_outbox_notify_sender'), true,
  'notifications_outbox_notify_sender: AFTER INSERT FOR EACH STATEMENT con tabella di transizione, su notify_push_sender');

-- grant a service_role: un privilegio alla volta
select is(has_table_privilege('service_role', t, p), e, 'service_role ' || p || ' su ' || t || ': ' || e::text)
  from (values
    ('public.push_tokens','select',true),('public.push_tokens','delete',true),('public.push_tokens','insert',false),('public.push_tokens','update',false),
    ('public.push_tokens','truncate',false),('public.push_tokens','references',false),('public.push_tokens','trigger',false),
    ('public.notifications_outbox','select',true),('public.notifications_outbox','insert',false),('public.notifications_outbox','update',false),
    ('public.notifications_outbox','delete',false),('public.notifications_outbox','truncate',false),('public.notifications_outbox','references',false),
    ('public.notifications_outbox','trigger',false),
    -- dal Blocco C (0016) service_role non legge più profili, righe e sedi, e degli ordini solo id e
    -- stato (vedi 14_rider_push.sql)
    ('public.profiles','select',false),('public.orders','select',false),('public.order_items','select',false),('public.locations','select',false)
  ) v(t, p, e);
select is(has_column_privilege('service_role', 'public.notifications_outbox', c, 'update'),
          c in ('sent_at','failed_at','attempts','last_error','next_attempt_at','locked_until'),
          'service_role update di colonna ' || c || ' su notifications_outbox: ' || (c in ('sent_at','failed_at','attempts','last_error','next_attempt_at','locked_until'))::text)
  from unnest(array['id','user_id','app','kind','payload','created_at','sent_at','failed_at','attempts','last_error','next_attempt_at','locked_until']) c;
-- client: nessun accesso alla coda
select is(has_table_privilege(r, 'public.notifications_outbox', p), false, r || ' senza ' || p || ' su notifications_outbox')
  from unnest(array['anon','authenticated']) r, unnest(array['select','insert','update','delete','truncate','references','trigger']) p;
select is(has_any_column_privilege(r, 'public.notifications_outbox', p), false, r || ' senza privilegi di colonna ' || p || ' su notifications_outbox')
  from unnest(array['anon','authenticated']) r, unnest(array['select','insert','update','references']) p;
select is((select count(*) from pg_policies where schemaname = 'public' and tablename = 'notifications_outbox'), 0::bigint, 'notifications_outbox: nessuna policy (RLS senza righe per i client)');

-- ===========================================================================
-- Trigger del nuovo ordine
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
-- ordine di 3 righe (quantità 2+1+1: items_count conta le righe, non le quantità) in consegna a Lequile
select isnt(test_h.po(1, jsonb_build_array(test_h.line(1, 2), test_h.line(2, 1), test_h.line(3, 1))), null, 'c1: ordine di 3 righe creato con place_order');
reset role;
select is(test_h.nk('new_order'), 0::bigint, 'trigger differito: prima del commit nessuna riga new_order');
select is(test_h.alert(test_h.oid(1)), null, 'trigger differito: prima del commit last_alert_at è nullo');
set constraints public.orders_new_order_push immediate;  -- come al commit
set constraints public.orders_new_order_push deferred;
select is(test_h.rcp(test_h.oid(1), 'new_order'), 'a1,e1',
  'new_order: solo admin con token staff (a1) e staff della sede con token staff (e1); non e2 (senza token), e3 (solo token customer), e4 (altra sede), a2 (admin senza token staff), c1 (cliente), c4 (cliente con token staff)');
select is((select count(*) from public.notifications_outbox where kind = 'new_order' and user_id = test_h.u('e1')), 1::bigint, 'new_order: una sola riga per utente anche con più token staff');
select is(test_h.pl(test_h.oid(1), 'new_order'),
  jsonb_build_object('order_id', test_h.oid(1), 'location_id', test_h.loc(1), 'location_name', 'Lequile', 'type', 'delivery',
                     'items_count', 3, 'time_mode', 'asap', 'requested_time', null, 'total', 23.00),
  'new_order: payload completo (items_count = 3 righe viste al commit, total 8×2+3+2+2 = 23,00)');
select is((select string_agg(distinct app || '|' || attempts || '|' || (sent_at is null) || '|' || (failed_at is null) || '|' || (next_attempt_at = now()), ',')
             from public.notifications_outbox where kind = 'new_order'), 'staff|0|true|true|true', 'new_order: app=staff, pronte all''invio');
select is(test_h.alert(test_h.oid(1)), now(), 'new_order: last_alert_at = now() sull''ordine');
-- gli emettitori esistenti (workflow ordini) restano messaggi per il cliente: app='customer' di default
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.accept_order(%L, now() + interval ''20 minutes'')', test_h.oid(1)), 'admin accetta l''ordine 1');
reset role;
select is((select string_agg(right(user_id::text, 2) || ':' || app, ',') from public.notifications_outbox where kind = 'order_accepted' and payload ->> 'order_id' = test_h.oid(1)::text),
  'c1:customer', 'order_accepted (queue_order_notification invariata): una riga per il cliente con app=customer');

-- ordine programmato con ritiro a Lecce: destinatari a1 ed e4
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select isnt(test_h.po(2, jsonb_build_array(test_h.line(1, 1)), 2, 'pickup', 'scheduled', now() + interval '2 hours'), null, 'c2: ordine programmato a Lecce');
reset role;
set constraints public.orders_new_order_push immediate;
set constraints public.orders_new_order_push deferred;
select is(test_h.rcp(test_h.oid(2), 'new_order'), 'a1,e4', 'new_order Lecce: a1 ed e4 (non e1, staff di Lequile)');
select is(test_h.pl(test_h.oid(2), 'new_order'),
  jsonb_build_object('order_id', test_h.oid(2), 'location_id', test_h.loc(2), 'location_name', 'Lecce', 'type', 'pickup',
                     'items_count', 1, 'time_mode', 'scheduled', 'requested_time', date_trunc('minute', now() + interval '2 hours'), 'total', 8.00),
  'new_order Lecce: payload con requested_time e total');

-- un errore dentro il trigger non fa fallire l'ordine: un CHECK (solo in questa transazione) fa
-- fallire l'insert in outbox; il blocco d'eccezione lo trasforma in WARNING
alter table public.notifications_outbox add constraint test_reject_new_order check (kind <> 'new_order') not valid;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c3';
select isnt(test_h.po(3, jsonb_build_array(test_h.line(2, 1))), null, 'c3: ordine creato mentre la coda rifiuta new_order');
reset role;
select lives_ok($$set constraints public.orders_new_order_push immediate$$, 'trigger in errore: l''esecuzione al commit non solleva (WARNING), l''ordine resta');
set constraints public.orders_new_order_push deferred;
alter table public.notifications_outbox drop constraint test_reject_new_order;
select is((select status::text from public.orders where id = test_h.oid(3)), 'nuovo', 'trigger in errore: l''ordine esiste');
select is(test_h.rcp(test_h.oid(3), 'new_order') || '/' || coalesce(test_h.alert(test_h.oid(3))::text, 'null'), '/null',
  'trigger in errore: nessuna riga e last_alert_at nullo (corpo annullato; il rinvio lo recupererà)');

-- nessun destinatario registrato: nessuna riga, last_alert_at comunque impostato
delete from public.push_tokens where token = 'tok-a1';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c3';
select isnt(test_h.po(4, jsonb_build_array(test_h.line(1, 1)), 4), null, 'c3: ordine nella sede Vuota (nessuno staff) senza admin registrati');
reset role;
set constraints public.orders_new_order_push immediate;
set constraints public.orders_new_order_push deferred;
select is(test_h.rcp(test_h.oid(4), 'new_order'), '', 'nessun destinatario registrato: nessuna riga new_order');
select is(test_h.alert(test_h.oid(4)), now(), 'nessun destinatario: last_alert_at impostato comunque');
insert into public.push_tokens (user_id, token, platform, app) values (test_h.u('a1'), 'tok-a1', 'android', 'staff');
select is(test_h.nk('new_order'), 4::bigint, 'in totale 4 righe new_order (2 + 2 + 0 + 0)');

-- ===========================================================================
-- Rinvii degli ordini non visti (enqueue_unseen_order_reminders)
-- Ordini inseriti da superutente con il trigger disattivato (created_at/last_alert_at controllati).
-- ===========================================================================
alter table public.orders disable trigger orders_new_order_push;
insert into public.orders (id, idempotency_key, user_id, location_id, type, time_mode, status, subtotal, delivery_fee, total, phone, created_at, last_alert_at) values
  (test_h.ro(1), gen_random_uuid(), test_h.u('c5'), test_h.loc(1), 'delivery', 'asap', 'nuovo',     10, 2, 12, '1', now() - interval '5 minutes', null),
  (test_h.ro(2), gen_random_uuid(), test_h.u('c5'), test_h.loc(1), 'pickup',   'asap', 'nuovo',     10, 0, 10, '1', now() - interval '5 minutes' + interval '1 second', null),
  (test_h.ro(3), gen_random_uuid(), test_h.u('c5'), test_h.loc(1), 'pickup',   'asap', 'nuovo',     10, 0, 10, '1', now() - interval '1 hour', now() - interval '4 minutes 59 seconds'),
  (test_h.ro(4), gen_random_uuid(), test_h.u('c6'), test_h.loc(2), 'pickup',   'asap', 'nuovo',     10, 0, 10, '1', now() - interval '1 hour', now() - interval '5 minutes'),
  (test_h.ro(5), gen_random_uuid(), test_h.u('c6'), test_h.loc(1), 'pickup',   'asap', 'accettato', 10, 0, 10, '1', now() - interval '1 hour', null),
  (test_h.ro(6), gen_random_uuid(), test_h.u('c6'), test_h.loc(3), 'pickup',   'asap', 'nuovo',     10, 0, 10, '1', now() - interval '1 hour', null),
  (test_h.ro(7), gen_random_uuid(), test_h.u('c7'), test_h.loc(1), 'pickup',   'asap', 'annullato', 10, 0, 10, '1', now() - interval '1 hour', null);
alter table public.orders enable trigger orders_new_order_push;

set local role service_role;
select throws_ok($$select public.enqueue_unseen_order_reminders(0)$$, 'P0001', 'invalid_request', 'rinvii: p_minutes = 0 -> invalid_request');
select throws_ok($$select public.enqueue_unseen_order_reminders(-1)$$, 'P0001', 'invalid_request', 'rinvii: p_minutes negativo -> invalid_request');
select throws_ok($$select public.enqueue_unseen_order_reminders(null)$$, 'P0001', 'invalid_request', 'rinvii: p_minutes null -> invalid_request');
select is(public.enqueue_unseen_order_reminders(5), 2,
  'rinvii(5): 2 ordini (R1 creato da 5 minuti esatti, R4 avvisato da 5 minuti); esclusi R2 (5 min - 1 s), R3 (avvisato da 4:59), R5 accettato, R6 sede chiusa, R7 annullato, ordini appena creati');
select is(public.enqueue_unseen_order_reminders(5), 0, 'rinvii: una seconda chiamata subito dopo restituisce 0 (idempotente nella finestra)');
reset role;
select is(test_h.rcp(test_h.ro(1), 'order_unseen'), 'a1,e1', 'order_unseen R1 (Lequile): a1 ed e1 (stessi destinatari del nuovo ordine)');
select is(test_h.rcp(test_h.ro(4), 'order_unseen'), 'a1,e4', 'order_unseen R4 (Lecce): a1 ed e4');
select is(test_h.pl(test_h.ro(1), 'order_unseen'),
  jsonb_build_object('order_id', test_h.ro(1), 'location_id', test_h.loc(1), 'location_name', 'Lequile', 'type', 'delivery', 'minutes_waiting', 5),
  'order_unseen R1: payload completo (minutes_waiting dalla creazione)');
select is(test_h.pl(test_h.ro(4), 'order_unseen') ->> 'minutes_waiting', '60', 'order_unseen R4: minutes_waiting = 60 (dalla creazione, non dall''ultimo avviso)');
select is(test_h.nk('order_unseen'), 4::bigint, 'order_unseen: 4 righe in tutto (nessuna per gli ordini esclusi, nessun doppione)');
select is((select string_agg(distinct app, ',') from public.notifications_outbox where kind = 'order_unseen'), 'staff', 'order_unseen: app=staff');
select is((select string_agg(right(id::text, 1) || ':' || coalesce((last_alert_at = now())::text, 'null'), ',' order by id) from public.orders where id::text like '00000000-0000-0000-0013-%'),
  '1:true,2:null,3:false,4:true,5:null,6:null,7:null', 'rinvii: last_alert_at aggiornato solo per R1 e R4');
set local role service_role;
select is(public.enqueue_unseen_order_reminders(1), 2, 'rinvii(1): R2 (creato da 4:59) e R3 (avvisato da 4:59) superano la soglia di 1 minuto; R1/R4 appena avvisati, ordini del trigger avvisati o creati adesso');
reset role;
select is(test_h.rcp(test_h.ro(2), 'order_unseen') || '/' || test_h.rcp(test_h.ro(3), 'order_unseen'), 'a1,e1/a1,e1', 'rinvii(1): R2 e R3 avvisati');
-- ordine il cui trigger è fallito (last_alert_at nullo, creato adesso): recuperato quando supera la soglia
update public.orders set created_at = now() - interval '10 minutes' where id = test_h.oid(3);
set local role service_role;
select is(public.enqueue_unseen_order_reminders(5), 1, 'rinvii: recupera l''ordine il cui trigger new_order era fallito');
reset role;
select is(test_h.rcp(test_h.oid(3), 'order_unseen'), 'a1,e1', 'rinvii: l''ordine recuperato avvisa a1 ed e1');

-- Tetto dei rinvii: al massimo 360 per ordine (0023, decisions §28; era 60 in 0022/§27 e 6 in §13; si contano le righe già accodate per ordine e destinatario,
-- in qualsiasi stato; ogni rinvio genera una riga per destinatario). Un ordine al tetto non accoda altro
-- ma last_alert_at avanza comunque, così la scansione non lo rivaluta a ogni minuto.
alter table public.orders disable trigger orders_new_order_push;
insert into public.orders (id, idempotency_key, user_id, location_id, type, time_mode, status, subtotal, delivery_fee, total, phone, created_at, last_alert_at) values
  (test_h.ro(8), gen_random_uuid(), test_h.u('c5'), test_h.loc(1), 'pickup', 'asap', 'nuovo', 10, 0, 10, '1', now() - interval '2 hours', now() - interval '10 minutes'),
  (test_h.ro(9), gen_random_uuid(), test_h.u('c5'), test_h.loc(1), 'pickup', 'asap', 'nuovo', 10, 0, 10, '1', now() - interval '2 hours', now() - interval '10 minutes');
alter table public.orders enable trigger orders_new_order_push;
-- R8 ha già 359 rinvii (a1 ed e1, stati misti: inviato, fallito, in coda) e un new_order che non conta
insert into public.notifications_outbox (user_id, app, kind, payload, sent_at, failed_at)
select u, 'staff', 'order_unseen', jsonb_build_object('order_id', test_h.ro(8)),
       case when g in (1, 2) then now() - interval '1 hour' end, case when g = 3 then now() - interval '30 minutes' end
  from generate_series(1, 359) g, unnest(array[test_h.u('a1'), test_h.u('e1')]) u;
insert into public.notifications_outbox (user_id, app, kind, payload)
values (test_h.u('a1'), 'staff', 'new_order', jsonb_build_object('order_id', test_h.ro(8)));
set local role service_role;
select is(public.enqueue_unseen_order_reminders(5), 2, 'tetto: R8 (359 rinvii: il 360° parte) e R9 (nessun rinvio) sono avvisati');
reset role;
select is((select count(*) from public.notifications_outbox where kind = 'order_unseen' and payload ->> 'order_id' = test_h.ro(8)::text), 720::bigint, 'tetto: R8 ha ora 360 rinvii (720 righe): il 360° è stato accodato');
select is((select count(*) from public.notifications_outbox where kind = 'order_unseen' and payload ->> 'order_id' = test_h.ro(9)::text), 2::bigint, 'tetto: R9 ha 1 rinvio (2 righe)');
update public.orders set last_alert_at = now() - interval '10 minutes' where id in (test_h.ro(8), test_h.ro(9));
set local role service_role;
select is(public.enqueue_unseen_order_reminders(5), 1, 'tetto: R8 (360 rinvii) è saltato e non conta nel risultato; R9 riceve il 2°');
reset role;
select is((select count(*) from public.notifications_outbox where kind = 'order_unseen' and payload ->> 'order_id' = test_h.ro(8)::text), 720::bigint, 'tetto: R8 non riceve il 361° rinvio');
select is((select count(*) from public.notifications_outbox where kind = 'order_unseen' and payload ->> 'order_id' = test_h.ro(9)::text), 4::bigint, 'tetto: gli altri ordini non sono toccati (R9 ha 2 rinvii)');
select is((select last_alert_at = now() from public.orders where id = test_h.ro(8)), true, 'tetto: last_alert_at di R8 aggiornato comunque (scansione economica)');
set local role service_role;
select is(public.enqueue_unseen_order_reminders(5), 0, 'tetto: subito dopo nessun ordine è eleggibile (R8 non rivalutato fino alla prossima finestra)');
reset role;

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok($$select public.enqueue_unseen_order_reminders(5)$$, '42501', 'permission denied for function enqueue_unseen_order_reminders', 'admin (authenticated): rinvii -> 42501');
set local role anon;
set local request.jwt.claim.sub = '';
select throws_ok($$select public.enqueue_unseen_order_reminders(5)$$, '42501', 'permission denied for function enqueue_unseen_order_reminders', 'anon: rinvii -> 42501');
reset role;

-- ===========================================================================
-- claim_outbox_batch / finish_outbox
-- ===========================================================================
delete from public.notifications_outbox;
insert into public.notifications_outbox (id, user_id, kind, created_at, sent_at, failed_at, next_attempt_at, locked_until, attempts) values
  (test_h.ob(1), test_h.u('c1'), 't', now() - interval '3 minutes',  null, null, now() - interval '3 minutes', null, 0),
  (test_h.ob(2), test_h.u('c1'), 't', now() - interval '2 minutes',  null, null, now() - interval '2 minutes', null, 0),
  (test_h.ob(3), test_h.u('c1'), 't', now() - interval '1 minute',   null, null, now(), null, 0),                          -- next_attempt_at = now(): pronto
  (test_h.ob(4), test_h.u('c1'), 't', now() - interval '9 minutes',  now(), null, now(), null, 1),                         -- già inviato
  (test_h.ob(5), test_h.u('c1'), 't', now() - interval '8 minutes',  null, now(), now(), null, 5),                         -- fallito
  (test_h.ob(6), test_h.u('c1'), 't', now() - interval '7 minutes',  null, null, now() + interval '1 second', null, 1),     -- ritento futuro
  (test_h.ob(7), test_h.u('c1'), 't', now() - interval '6 minutes',  null, null, now(), now() + interval '1 minute', 1),    -- bloccato
  (test_h.ob(8), test_h.u('c1'), 't', now() - interval '10 seconds', null, null, now(), now() - interval '1 second', 1),    -- blocco scaduto
  (test_h.ob(9), test_h.u('c1'), 't', now() - interval '5 minutes',  null, null, now(), now(), 1);                         -- blocco che scade adesso: ancora bloccato

set local role service_role;
select is((select string_agg(right(id::text, 1) || ':' || attempts || ':' || (locked_until = now() + interval '2 minutes'), ',' order by created_at) from public.claim_outbox_batch(2)),
  '1:1:true,2:1:true', 'claim(2): i 2 più vecchi da inviare, attempts+1, locked_until = now()+2 minuti');
select is((select string_agg(right(id::text, 1) || ':' || attempts, ',') from public.claim_outbox_batch(100)),
  '3:1,8:2', 'claim(100): restano 3 (next_attempt_at = now()) e 8 (blocco scaduto), in ordine di created_at; esclusi inviati, falliti, ritenti futuri, bloccati');
select is((select count(*) from public.claim_outbox_batch(100)), 0::bigint, 'claim: le righe appena prese (bloccate) non vengono riprese');
reset role;
update public.notifications_outbox set locked_until = now() - interval '1 second' where id = test_h.ob(1);
set local role service_role;
select is((select string_agg(right(id::text, 1) || ':' || attempts, ',') from public.claim_outbox_batch(100)), '1:2', 'claim: scaduto il blocco la riga torna disponibile (attempts 2)');

-- finish: ok (gettone = attempts restituito dal claim: ob1 ora ha attempts 2)
select is(public.finish_outbox(test_h.ob(1), 2, true, null, null), true, 'finish ok con il gettone giusto: true');
reset role;
select is((select (sent_at = now())::text || '|' || coalesce(locked_until::text, 'null') || '|' || coalesce(last_error, 'null') from public.notifications_outbox where id = test_h.ob(1)),
  'true|null|null', 'finish ok: sent_at = now(), blocco ed errore azzerati');
set local role service_role;
select is(public.finish_outbox(test_h.ob(1), 2, false, 'tardi', 10), false, 'finish errore su riga già inviata: false');
select is(public.finish_outbox(test_h.ob(1), 2, true, null, null), false, 'finish ok ripetuto su riga già inviata: false');
reset role;
select is((select (sent_at = now())::text || '|' || coalesce(last_error, 'null') || '|' || (failed_at is null) || '|' || attempts from public.notifications_outbox where id = test_h.ob(1)),
  'true|null|true|2', 'la riga inviata è rimasta invariata');

-- chiusura in ritardo: la presa di A (ob2, gettone 1) scade e B la riprende (gettone 2)
update public.notifications_outbox set locked_until = now() - interval '1 second' where id = test_h.ob(2);
set local role service_role;
select is((select string_agg(right(id::text, 1) || ':' || attempts, ',') from public.claim_outbox_batch(100)), '2:2', 'B riprende ob2 scaduta (gettone 2)');
select is(public.finish_outbox(test_h.ob(2), 1, true, null, null), false, 'finish ok di A con il gettone vecchio: false');
select is(public.finish_outbox(test_h.ob(2), 1, false, 'timeout', 0), false, 'finish errore di A con il gettone vecchio: false');
reset role;
select is((select coalesce(sent_at::text, 'null') || '|' || (locked_until = now() + interval '2 minutes') || '|' || coalesce(last_error, 'null') || '|' || attempts from public.notifications_outbox where id = test_h.ob(2)),
  'null|true|null|2', 'la presa di B è intatta (non inviata, ancora bloccata, nessun errore)');
set local role service_role;
select is((select count(*) from public.claim_outbox_batch(100)), 0::bigint, 'C non può prendere ob2 mentre B la sta inviando');
-- finish: errore con ritento (B)
select is(public.finish_outbox(test_h.ob(2), 2, false, repeat('é', 600), 30), true, 'finish errore di B con il gettone giusto: true');
select is(public.finish_outbox(test_h.ob(2), 2, true, null, null), false, 'seconda chiusura con lo stesso gettone (riga già sbloccata): false');
select is(public.finish_outbox(test_h.ob(2), 2, false, 'doppione', 5), false, 'seconda chiusura in errore con lo stesso gettone: false');
reset role;
select is((select char_length(last_error) || '|' || (next_attempt_at = now() + interval '30 seconds') || '|' || coalesce(locked_until::text, 'null') || '|' || (failed_at is null) || '|' || attempts
             from public.notifications_outbox where id = test_h.ob(2)),
  '500|true|null|true|2', 'finish errore: last_error troncato a 500 caratteri, ritento tra 30 s, sbloccata, non fallita, attempts invariato');
set local role service_role;
select is(public.finish_outbox(test_h.ob(3), 1, false, 'x', null), true, 'finish errore ob3');
reset role;
update public.notifications_outbox set locked_until = now() - interval '1 second' where id = test_h.ob(8);
set local role service_role;
select is(public.finish_outbox(test_h.ob(8), 2, false, 'x', -5), true, 'finish dopo la scadenza della presa ma prima di una nuova presa: si applica');
reset role;
select is((select next_attempt_at = now() + interval '60 seconds' from public.notifications_outbox where id = test_h.ob(3)), true, 'finish errore: ritento di default 60 s');
select is((select next_attempt_at = now() from public.notifications_outbox where id = test_h.ob(8)), true, 'finish errore: ritento negativo -> subito (0 s)');
update public.notifications_outbox set sent_at = null, attempts = 4, locked_until = now() + interval '2 minutes' where id = test_h.ob(1);
set local role service_role;
select is(public.finish_outbox(test_h.ob(1), 4, false, null, 1000000), true, 'finish errore con 4 tentativi: true');
reset role;
select is((select (failed_at is null) || '|' || (next_attempt_at = now() + interval '86400 seconds') from public.notifications_outbox where id = test_h.ob(1)),
  'true|true', 'finish errore con 4 tentativi: ancora da ritentare (ritento limitato a 1 giorno)');
update public.notifications_outbox set attempts = 5, failed_at = null, locked_until = now() + interval '2 minutes' where id = test_h.ob(1);
set local role service_role;
select is(public.finish_outbox(test_h.ob(1), 5, false, 'boom', 10), true, 'finish errore al 5° tentativo: true');
reset role;
select is((select (failed_at = now()) || '|' || coalesce(last_error, 'null') || '|' || coalesce(locked_until::text, 'null') from public.notifications_outbox where id = test_h.ob(1)),
  'true|boom|null', 'finish errore al 5° tentativo: failed_at = now() (abbandonata)');
set local role service_role;
select is(public.finish_outbox(test_h.ob(1), 5, false, 'ancora', 10), false, 'finish su riga fallita: false');
select is(public.finish_outbox('00000000-0000-0000-0012-0000000000ff', 1, true, null, null), false, 'finish con id sconosciuto: false');
select is(public.finish_outbox(null, 1, true, null, null), false, 'finish con id null: false');
select is(public.finish_outbox(test_h.ob(3), null, true, null, null), false, 'finish con gettone null: false');
select throws_ok($$select public.finish_outbox('00000000-0000-0000-0012-000000000002', 2, null, null, null)$$, 'P0001', 'invalid_request', 'finish con p_ok null -> invalid_request');
reset role;
select is((select last_error from public.notifications_outbox where id = test_h.ob(1)), 'boom', 'la riga fallita è rimasta invariata');
-- ritento scaduto: la riga torna disponibile; quelle fallite e inviate no
update public.notifications_outbox set next_attempt_at = now() - interval '1 second' where id = test_h.ob(2);
set local role service_role;
select is((select string_agg(right(id::text, 1) || ':' || attempts, ',') from public.claim_outbox_batch(100)), '2:3,8:3',
  'claim: le righe in errore tornano al loro next_attempt_at (2 scaduto, 8 con ritento 0 s); non 3 (ritento tra 60 s), non la fallita, non l''inviata');

-- tentativi esauriti senza esito (mittente morto/timeout, finish mai chiamato): il claim abbandona
reset role;
delete from public.notifications_outbox;
insert into public.notifications_outbox (id, user_id, kind, created_at, next_attempt_at, locked_until, attempts, last_error, sent_at) values
  (test_h.ob(1), test_h.u('c1'), 'm', now() - interval '5 minutes', now() - interval '5 minutes', now() - interval '1 second', 5, null, null),  -- presa scaduta
  (test_h.ob(2), test_h.u('c1'), 'm', now() - interval '4 minutes', now() - interval '4 minutes', null, 5, 'prev', null),                      -- non bloccata, errore precedente
  (test_h.ob(3), test_h.u('c1'), 'm', now() - interval '3 minutes', now() - interval '3 minutes', now() + interval '1 minute', 5, null, null),  -- presa ancora valida
  (test_h.ob(4), test_h.u('c1'), 'm', now() - interval '2 minutes', now() - interval '2 minutes', now() - interval '1 second', 4, null, null),  -- ultimo tentativo
  (test_h.ob(5), test_h.u('c1'), 'm', now() - interval '1 minutes', now() - interval '1 minutes', null, 5, null, now());                       -- inviata
set local role service_role;
select is((select string_agg(right(id::text, 1) || ':' || attempts, ',') from public.claim_outbox_batch(100)), '4:5', 'claim: prende solo l''ultimo tentativo di ob4 (5); ob1/ob2 esauriti, ob3 in presa, ob5 inviata');
reset role;
select is((select string_agg(right(id::text, 1) || ':' || coalesce((failed_at = now())::text, 'null') || ':' || coalesce(last_error, 'null'), ',' order by id) from public.notifications_outbox),
  '1:true:max attempts reached without result,2:true:prev,3:null:null,4:null:null,5:null:null',
  'claim: abbandonati i messaggi con 5 tentativi e presa scaduta (errore conservato se c''era); non quello ancora in presa, non l''inviato');
select is((select locked_until from public.notifications_outbox where id = test_h.ob(1)), null, 'abbandonato: blocco azzerato');
-- il mittente di ob4 muore: scaduta la presa, il claim successivo la abbandona
update public.notifications_outbox set locked_until = now() - interval '1 second' where id in (test_h.ob(3), test_h.ob(4));
set local role service_role;
select is((select count(*) from public.claim_outbox_batch(100)), 0::bigint, 'claim dopo la morte del mittente: nessuna riga presa');
reset role;
select is((select string_agg(right(id::text, 1), ',' order by id) from public.notifications_outbox where failed_at = now()), '1,2,3,4', 'ob3 e ob4 abbandonati (attempts non cresce oltre 5)');
select is((select max(attempts) from public.notifications_outbox), 5, 'nessun messaggio supera 5 tentativi');
update public.notifications_outbox set failed_at = now() - interval '31 days' where id = test_h.ob(4);
select is(public.cleanup_notifications_outbox(), 1, 'un messaggio abbandonato dal claim rientra nella pulizia dei 30 giorni');
select is((select count(*) from public.notifications_outbox where id = test_h.ob(4)), 0::bigint, 'ob4 cancellato dalla pulizia');

-- limite: 1..100, null -> 50
reset role;
delete from public.notifications_outbox;
insert into public.notifications_outbox (user_id, kind, created_at) select test_h.u('c1'), 'bulk', now() - make_interval(secs => g) from generate_series(1, 200) g;
set local role service_role;
select is((select count(*) from public.claim_outbox_batch(0)), 1::bigint, 'claim(0) -> 1 riga (limite minimo)');
select is((select count(*) from public.claim_outbox_batch(-5)), 1::bigint, 'claim(-5) -> 1 riga');
select is((select count(*) from public.claim_outbox_batch(null)), 50::bigint, 'claim(null) -> 50 righe (default)');
select is((select count(*) from public.claim_outbox_batch(1000)), 100::bigint, 'claim(1000) -> 100 righe (limite massimo)');
select is((select count(*) from public.claim_outbox_batch(1000)), 48::bigint, 'claim: restano 48 righe');
reset role;
select is((select count(*) from public.notifications_outbox where attempts = 1 and locked_until = now() + interval '2 minutes'), 200::bigint, 'claim: ogni riga presa una sola volta');
select ok((select prosrc ~* 'for\s+update\s+skip\s+locked' from pg_proc where oid = 'public.claim_outbox_batch(integer)'::regprocedure),
  'claim_outbox_batch usa FOR UPDATE SKIP LOCKED (sorgente; il comportamento fra due sessioni è verificato a parte)');

-- solo service_role
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok($$select * from public.claim_outbox_batch(10)$$, '42501', 'permission denied for function claim_outbox_batch', 'admin (authenticated): claim -> 42501');
select throws_ok($$select public.finish_outbox(gen_random_uuid(), 1, true, null, null)$$, '42501', 'permission denied for function finish_outbox', 'admin (authenticated): finish -> 42501');
select throws_ok($$select * from public.notifications_outbox$$, '42501', 'permission denied for table notifications_outbox', 'admin (authenticated): SELECT outbox -> 42501');
select throws_ok($$update public.notifications_outbox set sent_at = now()$$, '42501', 'permission denied for table notifications_outbox', 'admin (authenticated): UPDATE outbox -> 42501');
set local role anon;
set local request.jwt.claim.sub = '';
select throws_ok($$select * from public.claim_outbox_batch(10)$$, '42501', 'permission denied for function claim_outbox_batch', 'anon: claim -> 42501');
select throws_ok($$select public.finish_outbox(gen_random_uuid(), 1, true, null, null)$$, '42501', 'permission denied for function finish_outbox', 'anon: finish -> 42501');
select throws_ok($$select * from public.notifications_outbox$$, '42501', 'permission denied for table notifications_outbox', 'anon: SELECT outbox -> 42501');
-- service_role: niente insert/delete diretti sulla coda, update solo sulle colonne di stato
set local role service_role;
select throws_ok($$insert into public.notifications_outbox (kind) values ('x')$$, '42501', 'permission denied for table notifications_outbox', 'service_role: INSERT outbox -> 42501');
select throws_ok($$delete from public.notifications_outbox$$, '42501', 'permission denied for table notifications_outbox', 'service_role: DELETE outbox -> 42501');
select throws_ok($$update public.notifications_outbox set payload = '{}'$$, '42501', 'permission denied for table notifications_outbox', 'service_role: UPDATE payload -> 42501');
select lives_ok($$update public.notifications_outbox set last_error = 'manuale' where kind = 'nessuna'$$, 'service_role: UPDATE di una colonna di stato ammesso');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c1', 'tok-sr', 'android', 'customer')$$, '42501', 'permission denied for table push_tokens', 'service_role: INSERT push_tokens -> 42501');
select is((select count(*) from public.push_tokens where token = 'tok-e1'), 1::bigint, 'service_role: legge push_tokens');
select is(test_h.nrows($q$delete from public.push_tokens where token = 'tok-c1'$q$), 1::bigint, 'service_role: cancella un token (UNREGISTERED)');
reset role;

-- ===========================================================================
-- Cablaggio: request_push_drain, trigger notify_push_sender, pulizia, schedule_push_jobs
-- ===========================================================================
-- soglia dei rinvii dall'impostazione: mai errori
select is(public.unseen_reminder_minutes(), 5, 'unseen_reminder_minutes: impostazione assente (NULL) -> 5');
select is(test_h.urm(v), e, 'unseen_reminder_minutes(' || quote_literal(v) || ') -> ' || e)
  from (values ('', 5), ('abc', 5), ('0', 5), ('-3', 5), (' 7 ', 7), ('99999', 5), ('1440', 1440), ('1441', 5), ('12', 12), ('1.5', 5), ('7 7', 5)) x(v, e);
set local role service_role;
select is(public.unseen_reminder_minutes(), 5, 'unseen_reminder_minutes eseguibile da service_role');
reset role;
set local role authenticated;
select throws_ok($$select public.unseen_reminder_minutes()$$, '42501', 'permission denied for function unseen_reminder_minutes', 'authenticated: unseen_reminder_minutes -> 42501');
reset role;

select is((select count(*) from pg_extension where extname in ('pg_cron', 'pg_net')), 0::bigint, 'in locale pg_cron e pg_net non ci sono (la migrazione si è applicata senza)');
select is(public.schedule_push_jobs(), 'pg_cron non disponibile: nessun job', 'schedule_push_jobs senza pg_cron: nessun job, nessun errore (rieseguibile)');
select is(public.request_push_drain('test'), false, 'request_push_drain senza impostazioni né pg_net: false, nessun errore');
set local app.settings.functions_url = 'https://progetto.supabase.co/functions/v1/';
set local app.settings.webhook_secret = 's3greto';
select is(public.request_push_drain('test'), false, 'request_push_drain con impostazioni ma senza pg_net: false, nessun errore');
select lives_ok($$insert into public.notifications_outbox (kind) values ('w1')$$, 'insert in outbox senza pg_net: nessun errore');

-- finto pg_net (stessa firma di net.http_post) che registra le chiamate
create schema net;
create function net.http_post(url text, body jsonb default '{}', params jsonb default '{}', headers jsonb default '{}', timeout_milliseconds int default 5000)
returns bigint language sql as $$ insert into test_h.calls (url, body, headers, timeout_ms) values (url, body, headers, timeout_milliseconds) returning n::bigint $$;
select is(public.request_push_drain('cron'), true, 'request_push_drain con impostazioni e pg_net: true');
select is((select url || '|' || (headers ->> 'x-webhook-secret') || '|' || (headers ->> 'Content-Type') || '|' || (body ->> 'reason') from test_h.calls order by n desc limit 1),
  'https://progetto.supabase.co/functions/v1/send-push|s3greto|application/json|cron', 'request_push_drain: POST a <functions_url>/send-push con x-webhook-secret');
select is((select timeout_ms from test_h.calls order by n desc limit 1), 30000, 'request_push_drain: timeout pg_net di 30000 ms (la chiamata è asincrona)');
delete from test_h.calls;
insert into public.notifications_outbox (kind) values ('w2'), ('w3'), ('w4');
select is((select count(*) || '|' || min(body ->> 'reason') from test_h.calls), '1|outbox_insert', 'insert di 3 righe in outbox in un''istruzione: una sola chiamata a send-push');
insert into public.notifications_outbox (kind) select 'w5' where false;
select is((select count(*) from test_h.calls), 1::bigint, 'insert di 0 righe in outbox: nessuna chiamata');
set local app.settings.webhook_secret = '';
select is(public.request_push_drain('x'), false, 'segreto vuoto: nessuna chiamata');
set local app.settings.webhook_secret = 's3greto';
set local app.settings.functions_url = '';
select is(public.request_push_drain('x'), false, 'URL vuoto: nessuna chiamata');
select is((select count(*) from test_h.calls), 1::bigint, 'nessuna chiamata con impostazioni vuote');
set local app.settings.functions_url = 'https://progetto.supabase.co/functions/v1';
set local app.settings.webhook_secret = '  s3greto  ';
select is(public.request_push_drain('x'), true, 'segreto con spazi attorno: chiamata eseguita');
select is((select headers ->> 'x-webhook-secret' from test_h.calls order by n desc limit 1), 's3greto', 'segreto ripulito dagli spazi (btrim)');
set local app.settings.webhook_secret = '   ';
select is(public.request_push_drain('x'), false, 'segreto di soli spazi: nessuna chiamata');
set local app.settings.webhook_secret = 's3greto';
-- job push-outbox-drain: chiama send-push solo se c'è qualcosa da prendere
delete from test_h.calls;
update public.notifications_outbox set sent_at = now() where sent_at is null;
select is(public.cron_push_drain(), false, 'cron_push_drain con coda vuota (tutto inviato): nessuna chiamata');
insert into public.notifications_outbox (kind, next_attempt_at) values ('futuro', now() + interval '1 minute');
insert into public.notifications_outbox (kind, locked_until) values ('in presa', now() + interval '1 minute');
insert into public.notifications_outbox (kind, failed_at) values ('fallito', now());
delete from test_h.calls;
select is(public.cron_push_drain(), false, 'cron_push_drain con soli messaggi futuri, in presa o falliti: nessuna chiamata');
insert into public.notifications_outbox (kind) values ('pronto');
delete from test_h.calls;
select is(public.cron_push_drain(), true, 'cron_push_drain con un messaggio pronto: chiamata');
select is((select count(*) || '|' || min(body ->> 'reason') from test_h.calls), '1|cron', 'cron_push_drain: una chiamata con reason cron');
-- una chiamata HTTP che fallisce non blocca l'insert
create or replace function net.http_post(url text, body jsonb default '{}', params jsonb default '{}', headers jsonb default '{}', timeout_milliseconds int default 5000)
returns bigint language plpgsql as $$ begin raise exception 'rete giù'; end $$;
select lives_ok($$insert into public.notifications_outbox (kind) values ('w6')$$, 'net.http_post che fallisce: l''insert in outbox riesce (WARNING)');
select is(test_h.nk('w6'), 1::bigint, 'la riga w6 è in coda');
-- anche il trigger del nuovo ordine con pg_net che fallisce: l'ordine resta e la coda si riempie
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c4';
select isnt(test_h.po(5, jsonb_build_array(test_h.line(1, 1))), null, 'c4: ordine con pg_net in errore');
reset role;
select lives_ok($$set constraints public.orders_new_order_push immediate$$, 'nuovo ordine con pg_net in errore: il commit non fallisce');
set constraints public.orders_new_order_push deferred;
select is(test_h.rcp(test_h.oid(5), 'new_order'), 'a1,e1', 'nuovo ordine con pg_net in errore: righe new_order accodate (le prenderà il cron)');
drop schema net cascade;

-- corpo della pianificazione con un finto schema cron (stesse funzioni usate di pg_cron)
create schema cron;
create table cron.job (jobid bigserial primary key, jobname text unique, schedule text, command text);
create function cron.schedule(job_name text, schedule text, command text) returns bigint language sql as
$$ insert into cron.job (jobname, schedule, command) values (job_name, schedule, command) returning jobid $$;
create function cron.unschedule(job_id bigint) returns boolean language sql as
$$ delete from cron.job where jobid = job_id returning true $$;
insert into cron.job (jobname, schedule, command) values ('enqueue-unseen-order-reminders', '0 0 * * *', 'vecchio'), ('altro-job', '* * * * *', 'select 1');
select is(public.schedule_push_jobs_cron(true), 4, 'schedule_push_jobs_cron(con pg_net): 4 job');
select is(public.schedule_push_jobs_cron(true), 4, 'schedule_push_jobs_cron rieseguita: ancora 4 job (idempotente)');
select is((select string_agg(jobname || '|' || schedule || '|' || command, E'\n' order by jobname) from cron.job),
  'altro-job|* * * * *|select 1' || E'\n' ||
  'cron-run-details-cleanup|17 3 * * *|delete from cron.job_run_details where end_time < now() - interval ''7 days''' || E'\n' ||
  'enqueue-unseen-order-reminders|10 seconds|select public.enqueue_unseen_order_reminders_seconds(public.unseen_reminder_seconds(), 2)' || E'\n' ||
  'push-outbox-cleanup|27 3 * * *|select public.cleanup_notifications_outbox()' || E'\n' ||
  'push-outbox-drain|10 seconds|select public.cron_push_drain()',
  'job pianificati con nomi, orari e comandi attesi; il job omonimo vecchio è sostituito, gli altri job non toccati');
select is(public.schedule_push_jobs_cron(false), 3, 'schedule_push_jobs_cron(senza pg_net): 3 job');
select is((select string_agg(jobname, ',' order by jobname) from cron.job), 'altro-job,cron-run-details-cleanup,enqueue-unseen-order-reminders,push-outbox-cleanup',
  'senza pg_net push-outbox-drain viene tolto e non ricreato');
-- i comandi dei job girano davvero (con la coda e gli ordini del test)
select lives_ok((select command from cron.job where jobname = 'enqueue-unseen-order-reminders'), 'il comando del job dei rinvii si esegue senza errori');
set local app.settings.unseen_reminder_seconds = 'abc';
select lives_ok((select command from cron.job where jobname = 'enqueue-unseen-order-reminders'), 'il comando del job dei rinvii non solleva con un''impostazione non valida');
select lives_ok((select command from cron.job where jobname = 'push-outbox-cleanup'), 'il comando del job di pulizia della coda si esegue');

-- ===========================================================================
-- 0023 (decisions §28): soglia in secondi, rinvii ogni 10 s, pianificazione con ripiego
-- ===========================================================================
create function test_h.nk_o(o uuid) returns bigint language sql as
$$ select count(*) from public.notifications_outbox where kind = 'order_unseen' and payload ->> 'order_id' = o::text $$;
-- unseen_reminder_seconds(): 10..3600, ripiego 10, mai errori
select is(public.unseen_reminder_seconds(), 10, 'unseen_reminder_seconds: impostazione assente -> 10');
create function test_h.urs(v text) returns int language plpgsql as
$$ declare r int; begin perform set_config('app.settings.unseen_reminder_seconds', v, true); r := public.unseen_reminder_seconds();
   perform set_config('app.settings.unseen_reminder_seconds', '', true); return r; end $$;
select is(test_h.urs(v), e, 'unseen_reminder_seconds(' || quote_literal(v) || ') -> ' || e)
  from (values ('', 10), ('abc', 10), ('0', 10), ('9', 10), ('10', 10), ('-3', 10), (' 30 ', 30), ('60', 60), ('3600', 3600), ('3601', 10), ('99999', 10), ('12.5', 10), ('7 7', 10)) x(v, e);
set local app.settings.unseen_reminder_minutes = '1';
select is(public.unseen_reminder_seconds(), 10, 'unseen_reminder_seconds ignora unseen_reminder_minutes (resta solo per compatibilità)');
set local app.settings.unseen_reminder_minutes = '';
set local role service_role;
select is(public.unseen_reminder_seconds(), 10, 'unseen_reminder_seconds eseguibile da service_role');
reset role;
set local role authenticated;
select throws_ok($$select public.unseen_reminder_seconds()$$, '42501', 'permission denied for function unseen_reminder_seconds', 'authenticated: unseen_reminder_seconds -> 42501');
select throws_ok($$select public.enqueue_unseen_order_reminders_seconds(10, 2)$$, '42501', 'permission denied for function enqueue_unseen_order_reminders_seconds', 'authenticated: enqueue_unseen_order_reminders_seconds -> 42501');
reset role;
set local role anon;
select throws_ok($$select public.enqueue_unseen_order_reminders_seconds(10, 2)$$, '42501', 'permission denied for function enqueue_unseen_order_reminders_seconds', 'anon: enqueue_unseen_order_reminders_seconds -> 42501');
reset role;
select is((select proacl::text from pg_proc where oid = 'public.enqueue_unseen_order_reminders_seconds(int,int)'::regprocedure), '{postgres=X/postgres,service_role=X/postgres}', 'enqueue_unseen_order_reminders_seconds: solo service_role (e proprietario)');
select is((select proacl::text from pg_proc where oid = 'public.enqueue_unseen_order_reminders(int)'::regprocedure), '{postgres=X/postgres,service_role=X/postgres}', 'enqueue_unseen_order_reminders: privilegi invariati');
select is((select proacl::text from pg_proc where oid = 'public.unseen_reminder_seconds()'::regprocedure), '{postgres=X/postgres,service_role=X/postgres}', 'unseen_reminder_seconds: solo service_role');
select is((select proacl::text from pg_proc where oid = 'public.cron_schedule_every_10s(text,text)'::regprocedure), '{postgres=X/postgres}', 'cron_schedule_every_10s: interna (nessun client)');

-- rinvii in secondi: R20 avvisato da 12 s, R21 da 9 s, R22 da 8 s, R23 da 7 s (sede aperta, 'nuovo')
alter table public.orders disable trigger orders_new_order_push;
insert into public.orders (id, idempotency_key, user_id, location_id, type, time_mode, status, subtotal, delivery_fee, total, phone, created_at, last_alert_at) values
  (test_h.ro(20), gen_random_uuid(), test_h.u('c5'), test_h.loc(1), 'pickup', 'asap', 'nuovo', 10, 0, 10, '1', now() - interval '1 hour', now() - interval '12 seconds'),
  (test_h.ro(21), gen_random_uuid(), test_h.u('c5'), test_h.loc(1), 'pickup', 'asap', 'nuovo', 10, 0, 10, '1', now() - interval '1 hour', now() - interval '9 seconds'),
  (test_h.ro(22), gen_random_uuid(), test_h.u('c5'), test_h.loc(1), 'pickup', 'asap', 'nuovo', 10, 0, 10, '1', now() - interval '1 hour', now() - interval '8 seconds'),
  (test_h.ro(23), gen_random_uuid(), test_h.u('c5'), test_h.loc(1), 'pickup', 'asap', 'nuovo', 10, 0, 10, '1', now() - interval '1 hour', now() - interval '7 seconds');
alter table public.orders enable trigger orders_new_order_push;
set local role service_role;
select throws_ok($$select public.enqueue_unseen_order_reminders_seconds(0, 0)$$, 'P0001', 'invalid_request', 'rinvii in secondi: p_seconds = 0 -> invalid_request');
select throws_ok($$select public.enqueue_unseen_order_reminders_seconds(null, 0)$$, 'P0001', 'invalid_request', 'rinvii in secondi: p_seconds null -> invalid_request');
select throws_ok($$select public.enqueue_unseen_order_reminders_seconds(10, 10)$$, 'P0001', 'invalid_request', 'rinvii in secondi: tolleranza >= soglia -> invalid_request');
select throws_ok($$select public.enqueue_unseen_order_reminders_seconds(10, -1)$$, 'P0001', 'invalid_request', 'rinvii in secondi: tolleranza negativa -> invalid_request');
select throws_ok($$select public.enqueue_unseen_order_reminders_seconds(10, null)$$, 'P0001', 'invalid_request', 'rinvii in secondi: tolleranza null -> invalid_request');
select lives_ok($$select public.enqueue_unseen_order_reminders_seconds(10, 0)$$, 'rinvii(10 s, senza tolleranza): si esegue');
reset role;
select is(test_h.nk_o(test_h.ro(20)), 2::bigint, 'rinvii 10 s: R20 (avvisato da 12 s) riceve il rinvio (2 righe: a1, e1)');
select is(test_h.nk_o(test_h.ro(21)), 0::bigint, 'rinvii 10 s senza tolleranza: R21 (da 9 s) non ancora');
select is((select last_alert_at = now() from public.orders where id = test_h.ro(20)), true, 'rinvii 10 s: last_alert_at di R20 aggiornato');
select is((select last_alert_at = now() from public.orders where id = test_h.ro(21)), false, 'rinvii 10 s: last_alert_at di R21 invariato');
-- con tolleranza 2 (come il job): R21 (9 s) e R22 (8 s) sì, R23 (7 s) no, R20 appena avvisato no
set local role service_role;
select is((select count(*) from (select public.enqueue_unseen_order_reminders_seconds(10, 2)) x), 1::bigint, 'rinvii 10 s con tolleranza 2: giro eseguito');
reset role;
select is(test_h.nk_o(test_h.ro(21)) || '/' || test_h.nk_o(test_h.ro(22)) || '/' || test_h.nk_o(test_h.ro(23)) || '/' || test_h.nk_o(test_h.ro(20)),
  '2/2/0/2', 'rinvii 10 s con tolleranza 2: R21 (9 s) e R22 (8 s) sì, R23 (7 s) no, R20 (appena avvisato) non raddoppia');
set local role service_role;
select is(public.enqueue_unseen_order_reminders_seconds(10, 2) >= 0, true, 'rinvii: richiamata subito dopo non solleva');
select is(test_h.nk_o(test_h.ro(21)), 2::bigint, 'rinvii: una seconda chiamata nella stessa finestra non duplica (R21 resta a 2 righe)');
-- involucro in minuti: soglia di 1 minuto = 60 s
reset role;
update public.orders set last_alert_at = now() - interval '59 seconds' where id = test_h.ro(23);
set local role service_role;
select is(public.enqueue_unseen_order_reminders(1) >= 0, true, 'involucro in minuti: enqueue_unseen_order_reminders(1) si esegue');
reset role;
select is(test_h.nk_o(test_h.ro(23)), 0::bigint, 'involucro in minuti: 1 minuto = 60 s (59 s non bastano)');
update public.orders set last_alert_at = now() - interval '60 seconds' where id = test_h.ro(23);
set local role service_role;
select is(public.enqueue_unseen_order_reminders(1) >= 1, true, 'involucro in minuti: a 60 s il rinvio parte');
reset role;
select is(test_h.nk_o(test_h.ro(23)), 2::bigint, 'involucro in minuti: R23 avvisato a 60 s');

-- pianificazione: se pg_cron rifiuta '10 seconds' si ricade sul minuto (WARNING, nessun errore)
create or replace function cron.schedule(job_name text, schedule text, command text) returns bigint language plpgsql as
$$ begin
  if schedule like '% seconds' then raise exception 'invalid schedule'; end if;
  insert into cron.job (jobname, schedule, command) values (job_name, schedule, command);
  return 1;
end $$;
select is(public.schedule_push_jobs_cron(true), 4, 'pianificazione con pg_cron vecchio (niente secondi): 4 job comunque');
select is((select string_agg(jobname || '|' || schedule, ',' order by jobname) from cron.job where jobname in ('enqueue-unseen-order-reminders', 'push-outbox-drain')),
  'enqueue-unseen-order-reminders|* * * * *,push-outbox-drain|* * * * *', 'senza secondi: ripiego a ogni minuto per i due job');
drop schema cron cascade;

-- pulizia giornaliera: inviate o fallite da più di 30 giorni
delete from public.notifications_outbox;
insert into public.notifications_outbox (id, kind, created_at, sent_at, failed_at) values
  (test_h.ob(1), 'c', now() - interval '40 days', now() - interval '31 days', null),
  (test_h.ob(2), 'c', now() - interval '40 days', null, now() - interval '31 days'),
  (test_h.ob(3), 'c', now() - interval '40 days', now() - interval '29 days', null),
  (test_h.ob(4), 'c', now() - interval '40 days', null, now() - interval '29 days'),
  (test_h.ob(5), 'c', now() - interval '40 days', null, null),
  (test_h.ob(6), 'c', now() - interval '40 days', now() - interval '30 days' + interval '1 second', null);
select is(public.cleanup_notifications_outbox(), 2, 'pulizia: cancella 2 righe (inviata e fallita da 31 giorni)');
select is((select string_agg(right(id::text, 1), ',' order by id) from public.notifications_outbox), '3,4,5,6', 'pulizia: restano le recenti e quelle ancora da inviare (anche se vecchie)');

-- tablet condiviso: e2 (staff Lequile, finora senza token) prende i token del tablet di e1
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select lives_ok($$select public.register_push_token('tok-e1', 'android', 'staff')$$, 'e2 registra il token del tablet già di e1');
select lives_ok($$select public.register_push_token('tok-e1-bis', 'android', 'staff')$$, 'e2 registra anche il secondo token di e1');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c3';
select isnt(test_h.po(6, jsonb_build_array(test_h.line(1, 1))), null, 'c3: nuovo ordine a Lequile dopo il cambio di turno');
reset role;
set constraints public.orders_new_order_push immediate;
set constraints public.orders_new_order_push deferred;
select is(test_h.rcp(test_h.oid(6), 'new_order'), 'a1,e2', 'i destinatari seguono il tablet: e2 riceve, e1 non più');

select * from finish();
rollback;
