-- 0029: push «Ordine ricevuto» alla creazione dell'ordine (decisions §44). Prefisso UUID 0025.
begin;
create extension if not exists pgtap;
select plan(18);

insert into public.locations (id, name, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes) values
  ('00000000-0000-0000-0025-000000000001', 'Lequile',
   '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}',
   true, true, 2.00, 30);
insert into public.categories (id, name) values ('00000000-0000-0000-0025-000000000007', 'Panini');
insert into public.products (id, category_id, name, base_price, available) values
  ('00000000-0000-0000-0025-000000000003', '00000000-0000-0000-0025-000000000007', 'Bacon Burger', 8.00, true);
insert into public.location_products (location_id, product_id, price_override, available) values
  ('00000000-0000-0000-0025-000000000001', '00000000-0000-0000-0025-000000000003', null, true);
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0025-0000000000c1', 'c1@x.it', '{"full_name":"C1"}'),
  ('00000000-0000-0000-0025-0000000000c2', 'c2@x.it', '{"full_name":"C2"}'),
  ('00000000-0000-0000-0025-0000000000e1', 'e1@x.it', '{}');
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0025-000000000001'
 where id = '00000000-0000-0000-0025-0000000000e1';

insert into public.push_tokens (user_id, token, platform, app) values
  ('00000000-0000-0000-0025-0000000000e1', 'tok-staff-25', 'android', 'staff');

create function pg_temp.po(p_key uuid) returns uuid language sql as $$
  select public.place_order(p_key, '00000000-0000-0000-0025-000000000001', 'pickup'::public.order_type, 'asap'::public.time_mode,
    null, '333 1234567', null, null, null,
    jsonb_build_array(jsonb_build_object('product_id', '00000000-0000-0000-0025-000000000003', 'quantity', 1,
                                         'option_ids', '[]'::jsonb, 'removed_ingredient_ids', '[]'::jsonb)))
$$;
grant execute on function pg_temp.po(uuid) to authenticated;

-- firma e grant invariati (16 parametri, solo authenticated)
select is((select pronargs from pg_proc where oid = 'public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)'::regprocedure),
  16::smallint, 'place_order: ancora 16 parametri');
select ok(has_function_privilege('authenticated', 'public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)', 'execute')
      and not has_function_privilege('anon', 'public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)', 'execute')
      and not has_function_privilege('service_role', 'public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)', 'execute'),
  'place_order: grant invariati (solo authenticated)');

-- ordine con utente: UNA riga order_received
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0025-0000000000c1';
create temp table r1 as select pg_temp.po('00000000-0000-0000-0025-0000000000a1') as id;
grant select on r1 to authenticated;
reset role;

select is((select count(*) from public.notifications_outbox where kind = 'order_received'), 1::bigint, 'ordine con utente: una riga order_received');
select is((select count(*) from public.notifications_outbox where kind = 'order_received'
            and payload ->> 'order_id' = (select id::text from r1)), 1::bigint, 'la riga è dell''ordine appena creato');
select is((select user_id from public.notifications_outbox where kind = 'order_received'), '00000000-0000-0000-0025-0000000000c1'::uuid,
  'destinatario: il cliente che ha ordinato');
select is((select app from public.notifications_outbox where kind = 'order_received'), 'customer', 'app customer');
select is((select payload ->> 'status' from public.notifications_outbox where kind = 'order_received'), 'nuovo', 'payload: stato nuovo');
select is((select payload ->> 'time_mode' from public.notifications_outbox where kind = 'order_received'), 'asap', 'payload: time_mode');
select ok((select sent_at is null and failed_at is null from public.notifications_outbox where kind = 'order_received'),
  'la riga è in attesa di invio');

-- ritento con la stessa chiave: stesso ordine, nessuna seconda notifica
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0025-0000000000c1';
select is(pg_temp.po('00000000-0000-0000-0025-0000000000a1'), (select id from r1), 'ritento: stesso ordine');
reset role;
select is((select count(*) from public.notifications_outbox where kind = 'order_received'), 1::bigint,
  'ritento con la stessa chiave: ancora UNA riga order_received');
select is((select count(*) from public.orders), 1::bigint, 'ritento: nessun secondo ordine');

-- un ordine nuovo (altra chiave) genera la sua notifica
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0025-0000000000c2';
select lives_ok($$select pg_temp.po('00000000-0000-0000-0025-0000000000a2')$$, 'altro cliente, altra chiave: ordine creato');
reset role;
select is((select count(*) from public.notifications_outbox where kind = 'order_received'), 2::bigint, 'due ordini distinti: due righe');

-- ordine senza utente (account cancellato): nessuna notifica
delete from public.notifications_outbox where kind = 'order_received';
update public.orders set user_id = null where id = (select id from r1);
select lives_ok($$select public.queue_order_notification((select id from r1), 'order_received')$$, 'queue su ordine senza utente: nessun errore');
select is((select count(*) from public.notifications_outbox where kind = 'order_received'), 0::bigint, 'ordine senza utente: nessuna riga');

-- nessuna regressione (il trigger di new_order è differito al commit: lo forziamo): lo staff riceve ancora new_order, il cliente ancora order_accepted
set constraints all immediate;
select ok(exists (select 1 from public.notifications_outbox where kind = 'new_order' and user_id = '00000000-0000-0000-0025-0000000000e1'),
  'staff: new_order accodato come prima');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0025-0000000000e1';
select public.accept_order((select id from public.orders where user_id = '00000000-0000-0000-0025-0000000000c2'), now() + interval '30 minutes');
reset role;
select is((select count(*) from public.notifications_outbox where kind = 'order_accepted' and user_id = '00000000-0000-0000-0025-0000000000c2'), 1::bigint,
  'accettazione: una riga order_accepted, separata da order_received');

select * from finish();
rollback;
