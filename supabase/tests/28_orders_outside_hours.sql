-- 0032: ordini a sede chiusa (decisions §54). Prefisso UUID 0028. pgTAP gira in una transazione:
-- now() è fisso, quindi l'apertura si simula cambiando gli orari della sede e retrodatando gli ordini.
begin;
create extension if not exists pgtap;
select plan(71);

create schema test_h;
grant usage on schema test_h to authenticated;
create function test_h.id(n text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0028-' || lpad(n, 12, '0'))::uuid $$;
create function test_h.always() returns jsonb language sql immutable as
$$ select jsonb_object_agg(d, '[["00:00","24:00"]]'::jsonb) from unnest(array['mon','tue','wed','thu','fri','sat','sun']) d $$;
-- orari con una sola fascia da p_from a p_to (meno di 24 ore), spezzata alla mezzanotte di Roma
create function test_h.hours(p_from timestamptz, p_to timestamptz) returns jsonb language plpgsql stable as $$
declare
  f timestamp := p_from at time zone 'Europe/Rome';
  t timestamp := p_to at time zone 'Europe/Rome';
  days text[] := array['mon','tue','wed','thu','fri','sat','sun'];
  kf text := days[extract(isodow from f)::int];
  kt text := days[extract(isodow from t)::int];
begin
  if f::date = t::date then
    return jsonb_build_object(kf, jsonb_build_array(jsonb_build_array(to_char(f, 'HH24:MI'), to_char(t, 'HH24:MI'))));
  end if;
  return jsonb_build_object(kf, jsonb_build_array(jsonb_build_array(to_char(f, 'HH24:MI'), '24:00')))
      || case when t::time = '00:00' then '{}'::jsonb
              else jsonb_build_object(kt, jsonb_build_array(jsonb_build_array('00:00', to_char(t, 'HH24:MI')))) end;
end $$;
-- apertura fra 3 ore, chiusura 6 ore dopo l'apertura
create function test_h.opening() returns timestamptz language sql stable as
$$ select date_trunc('minute', now()) + interval '3 hours' $$;
create function test_h.closed_hours() returns jsonb language sql stable as
$$ select test_h.hours(test_h.opening(), test_h.opening() + interval '6 hours') $$;
create function test_h.po(p_key int, p_mode text, p_req timestamptz, p_type text default 'pickup') returns uuid language sql as $$
  select public.place_order(test_h.id('9' || lpad(p_key::text, 3, '0')), test_h.id('1'), p_type::public.order_type, p_mode::public.time_mode,
    p_req, '333 1234567', null, 'Via Roma 1', null,
    jsonb_build_array(jsonb_build_object('product_id', test_h.id('3'), 'quantity', 2)))
$$;
create function test_h.oid(p_key int) returns uuid language sql stable security definer as
$$ select id from public.orders where idempotency_key = test_h.id('9' || lpad(p_key::text, 3, '0')) $$;
create function test_h.n(p_key int, p_kind text) returns bigint language sql stable security definer as
$$ select count(*) from public.notifications_outbox where kind = p_kind and payload ->> 'order_id' = test_h.oid(p_key)::text $$;
create function test_h.w(p_hours jsonb, p_at timestamptz) returns text language sql stable security definer as $$
  select coalesce((select to_char(opens_at at time zone 'Europe/Rome', 'Dy DD HH24:MI') || ' / ' || to_char(closes_at at time zone 'Europe/Rome', 'Dy DD HH24:MI')
                     from public.next_opening_window(p_hours, p_at)), 'nessuna') $$;

-- ===========================================================================
-- next_opening_window: orari veri, istanti fissi (16/12/2026 = mercoledì, ora solare +01)
-- ===========================================================================
create temp table h as select
  (select jsonb_object_agg(d, '[["00:00","00:30"],["18:00","24:00"]]'::jsonb) from unnest(array['mon','tue','wed','thu','fri','sat','sun']) d) as lequile,
  (select jsonb_object_agg(d, '[["12:00","15:30"],["18:00","24:00"]]'::jsonb) from unnest(array['mon','tue','wed','thu','fri','sat','sun']) d) as lecce;
select is(test_h.w((select lequile from h), '2026-12-16 15:00+01'), 'Wed 16 18:00 / Thu 17 00:30', 'Lequile, pomeriggio: 18:00 fino alle 00:30 del giorno dopo');
select is(test_h.w((select lequile from h), '2026-12-17 00:30+01'), 'Thu 17 18:00 / Fri 18 00:30', 'Lequile, chiusura esatta 00:30: apre alle 18:00');
select is(test_h.w((select lequile from h), '2026-12-17 00:29+01'), 'nessuna', 'Lequile, 00:29: ancora aperta');
select is(test_h.w((select lequile from h), '2026-12-16 23:59+01'), 'nessuna', 'Lequile, 23:59: aperta');
select is(test_h.w((select lecce from h), '2026-12-16 09:00+01'), 'Wed 16 12:00 / Wed 16 15:30', 'due fasce: la mattina vale il pranzo');
select is(test_h.w((select lecce from h), '2026-12-16 16:00+01'), 'Wed 16 18:00 / Thu 17 00:00', 'due fasce: il pomeriggio vale la cena, fino alle 24:00');
select is(test_h.w('{"tue":[["19:00","23:00"]]}', '2026-12-16 10:00+01'), 'Tue 22 19:00 / Tue 22 23:00', 'solo martedì: il martedì dopo');
select is(test_h.w('{"tue":[["19:00","23:00"]]}', '2026-12-15 23:00+01'), 'Tue 22 19:00 / Tue 22 23:00', 'solo martedì, appena chiuso: fra una settimana');
select is(test_h.w('{"wed":[["14:00","18:00"],["10:00","12:00"]]}', '2026-12-16 08:00+01'), 'Wed 16 10:00 / Wed 16 12:00', 'fasce non ordinate: la prima in ordine di tempo');
select is(test_h.w('{}', '2026-12-16 10:00+01'), 'nessuna', 'mai aperta: nessuna');
select is(test_h.w(null, '2026-12-16 10:00+01'), 'nessuna', 'orari null: nessuna');
select is(test_h.w('{"sun":[["18:00","23:00"]]}', '2027-03-27 10:00+01'), 'Sun 28 18:00 / Sun 28 23:00', 'cambio d''ora: sempre le 18:00 di Roma');
select is((select opens_at from public.next_opening_window('{"sun":[["18:00","23:00"]]}', '2027-03-27 10:00+01')), '2027-03-28 18:00+02'::timestamptz,
  'cambio d''ora: istante in ora legale');
select is((select count(*) from pg_proc p, aclexplode(p.proacl) a where p.pronamespace = 'public'::regnamespace
            and p.proname in ('next_opening_window', 'enqueue_new_order_alert', 'queue_order_notification', 'enqueue_new_order_push') and a.grantee <> p.proowner),
  0::bigint, 'funzioni interne: nessun EXECUTE ai client');

-- ===========================================================================
-- Fixture: sede chiusa adesso, apre fra 3 ore
-- ===========================================================================
insert into public.locations (id, name, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes) values
  (test_h.id('1'), 'Lequile', test_h.closed_hours(), true, true, 2.00, 30);
insert into public.categories (id, name) values (test_h.id('7'), 'Panini');
insert into public.products (id, category_id, name, base_price, available) values (test_h.id('3'), test_h.id('7'), 'Burger', 8.00, true);
insert into public.location_products (location_id, product_id, available) values (test_h.id('1'), test_h.id('3'), true);
insert into auth.users (id, email, raw_user_meta_data) values
  (test_h.id('c1'), 'c1@x.it', '{}'), (test_h.id('c2'), 'c2@x.it', '{}'), (test_h.id('c3'), 'c3@x.it', '{}'), (test_h.id('c4'), 'c4@x.it', '{}'),
  (test_h.id('e1'), 'e1@x.it', '{}'), (test_h.id('ad'), 'ad@x.it', '{}');
update public.profiles set role = 'staff', location_id = test_h.id('1') where id = test_h.id('e1');
update public.profiles set role = 'admin' where id = test_h.id('ad');
insert into public.push_tokens (user_id, token, platform, app) values
  (test_h.id('e1'), 'tok-e1-28', 'android', 'staff'), (test_h.id('ad'), 'tok-ad-28', 'android', 'staff');

-- ===========================================================================
-- place_order a sede chiusa
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claim.sub', test_h.id('c1')::text, true);
select throws_ok($$select test_h.po(1, 'asap', null)$$, 'P0001', 'location_closed', 'asap senza conferma dell''apertura -> location_closed (app vecchie, chiusura appena avvenuta)');
select throws_ok($$select test_h.po(1, 'asap', test_h.opening() + interval '1 minute')$$, 'P0001', 'location_closed', 'asap con un''apertura sbagliata -> location_closed');
select throws_ok($$select test_h.po(1, 'scheduled', null)$$, 'P0001', 'invalid_time', 'orario mancante -> invalid_time');
select throws_ok($$select test_h.po(1, 'scheduled', now() + interval '1 hour')$$, 'P0001', 'invalid_time', 'orario prima dell''apertura -> invalid_time');
select throws_ok($$select test_h.po(1, 'scheduled', test_h.opening())$$, 'P0001', 'invalid_time', 'orario all''apertura esatta -> invalid_time');
select throws_ok($$select test_h.po(1, 'scheduled', test_h.opening() + interval '29 minutes')$$, 'P0001', 'invalid_time', 'orario a meno di 30 minuti dall''apertura -> invalid_time');
select throws_ok($$select test_h.po(1, 'scheduled', test_h.opening() + interval '6 hours')$$, 'P0001', 'invalid_time', 'orario alla chiusura -> invalid_time');
select lives_ok($$select test_h.po(1, 'scheduled', test_h.opening() + interval '30 minutes')$$, 'orario = apertura + 30 minuti: accettato');
select lives_ok($$select test_h.po(2, 'scheduled', test_h.opening() + interval '5 hours 59 minutes')$$, 'ultimo minuto del periodo (anche oltre mezzanotte): accettato');
select lives_ok($$select test_h.po(3, 'asap', test_h.opening())$$, '«appena aprite»: accettato');
select throws_ok($$select test_h.po(4, 'asap', test_h.opening())$$, 'P0001', 'too_many_open_orders', 'il limite di 3 ordini in attesa vale anche a sede chiusa');
select is(test_h.po(3, 'asap', test_h.opening()), test_h.oid(3), 'ritento con la stessa chiave: stesso ordine');
select is((select status || '|' || time_mode || '|' || coalesce(requested_time::text, 'null') || '|' || coalesce(promised_time::text, 'null') || '|' || (opens_at = test_h.opening())
             from public.orders where id = test_h.oid(3)), 'nuovo|asap|null|null|true', '«appena aprite»: nuovo, senza orari, con l''apertura salvata');
select is((select status || '|' || time_mode || '|' || (requested_time = test_h.opening() + interval '30 minutes') || '|' || (opens_at = test_h.opening())
             from public.orders where id = test_h.oid(1)), 'nuovo|scheduled|true|true', 'programmato: nuovo, orario richiesto e apertura salvati');
select is((select opens_at from public.my_order(test_h.oid(1))), test_h.opening(), 'my_order: opens_at');
select is((select count(*) from public.my_orders() where opens_at = test_h.opening()), 3::bigint, 'my_orders: opens_at');
reset role;

-- limite dei 7 giorni e periodo successivo: con la sede chiusa vale solo la prossima apertura
update public.locations set opening_hours = test_h.closed_hours() || test_h.hours(test_h.opening() + interval '3 days', test_h.opening() + interval '3 days 2 hours') where id = test_h.id('1');
set local role authenticated;
select set_config('request.jwt.claim.sub', test_h.id('c2')::text, true);
select throws_ok($$select test_h.po(10, 'scheduled', test_h.opening() + interval '3 days 1 hour')$$, 'P0001', 'invalid_time', 'orario in un''apertura successiva -> invalid_time');
reset role;

-- ordini sospesi / sede solo consultazione: blocco come prima
update public.locations set opening_hours = test_h.closed_hours(), orders_enabled = false where id = test_h.id('1');
set local role authenticated;
select throws_ok($$select test_h.po(10, 'asap', test_h.opening())$$, 'P0001', 'orders_disabled', 'chiusa e ordini sospesi -> orders_disabled');
select throws_ok($$select test_h.po(10, 'scheduled', test_h.opening() + interval '1 hour')$$, 'P0001', 'orders_disabled', 'chiusa e ordini sospesi, con orario -> orders_disabled');
reset role;
update public.locations set orders_enabled = true, orders_supported = false where id = test_h.id('1');
set local role authenticated;
select throws_ok($$select test_h.po(10, 'asap', test_h.opening())$$, 'P0001', 'orders_disabled', 'chiusa e senza ordini online -> orders_disabled');
reset role;

-- mai aperta
update public.locations set orders_supported = true, opening_hours = '{}' where id = test_h.id('1');
set local role authenticated;
select throws_ok($$select test_h.po(10, 'asap', test_h.opening())$$, 'P0001', 'location_closed', 'sede che non apre mai: asap -> location_closed');
select throws_ok($$select test_h.po(10, 'scheduled', test_h.opening() + interval '1 hour')$$, 'P0001', 'invalid_time', 'sede che non apre mai: programmato -> invalid_time');
reset role;

-- consegna: l'arrivo di «appena aprite» è apertura + anticipo
update public.locations set opening_hours = test_h.closed_hours(),
  delivery_hours = test_h.hours(test_h.opening() + interval '1 hour', test_h.opening() + interval '5 hours') where id = test_h.id('1');
set local role authenticated;
select throws_ok($$select test_h.po(10, 'asap', test_h.opening(), 'delivery')$$, 'P0001', 'delivery_closed', 'consegna «appena aprite» prima della fascia di consegna -> delivery_closed');
select throws_ok($$select test_h.po(10, 'scheduled', test_h.opening() + interval '45 minutes', 'delivery')$$, 'P0001', 'delivery_closed', 'consegna programmata prima della fascia -> delivery_closed');
select lives_ok($$select test_h.po(10, 'scheduled', test_h.opening() + interval '1 hour', 'delivery')$$, 'consegna programmata dentro la fascia: accettata');
reset role;
update public.locations set delivery_hours = test_h.hours(test_h.opening() + interval '30 minutes', test_h.opening() + interval '5 hours') where id = test_h.id('1');
set local role authenticated;
select lives_ok($$select test_h.po(11, 'asap', test_h.opening(), 'delivery')$$, 'consegna «appena aprite» con arrivo (apertura + 30) nella fascia: accettata');
reset role;
update public.locations set delivery_hours = null where id = test_h.id('1');

-- ===========================================================================
-- Avvisi: niente allo staff finché la sede è chiusa
-- ===========================================================================
set constraints all immediate;
set constraints all deferred;
select is((select count(*) from public.notifications_outbox where app = 'staff'), 0::bigint, 'sede chiusa: nessun avviso allo staff alla creazione');
select is((select count(*) from public.orders where last_alert_at is not null), 0::bigint, 'sede chiusa: last_alert_at resta null');
select is((select count(*) from public.notifications_outbox where kind = 'order_received' and payload -> 'outside_hours' = 'true'), 5::bigint,
  'cliente: order_received con outside_hours per i 5 ordini');
update public.orders set created_at = now() - interval '5 hours';
select is(public.enqueue_unseen_order_reminders_seconds(10, 2), 0, 'sede chiusa: il job non avvisa nessuno, neanche dopo ore');
select is((select count(*) from public.notifications_outbox where app = 'staff'), 0::bigint, 'sede chiusa: ancora nessuna riga staff');

-- il cliente annulla prima dell'apertura; lo staff può accettare in anticipo
set local role authenticated;
select set_config('request.jwt.claim.sub', test_h.id('c1')::text, true);
select lives_ok($$select public.cancel_order(test_h.oid(2))$$, 'il cliente annulla prima dell''apertura');
select set_config('request.jwt.claim.sub', test_h.id('e1')::text, true);
select throws_ok($$select public.accept_order(test_h.oid(3))$$, 'P0001', 'promised_time_required', '«appena aprite»: lo staff deve indicare l''orario');
select lives_ok($$select public.accept_order(test_h.oid(10))$$, 'programmato: lo staff può accettarlo prima dell''apertura');
reset role;
select is((select status::text from public.orders where id = test_h.oid(2)), 'annullato', 'ordine annullato');
select is((select promised_time from public.orders where id = test_h.oid(10)), test_h.opening() + interval '1 hour', 'accettato con l''orario richiesto');
select is((select payload ? 'outside_hours' from public.notifications_outbox where kind = 'order_accepted'), false, 'order_accepted: payload come prima');

-- ===========================================================================
-- Apertura: la sede apre (orari attuali), primo giro del job
-- ===========================================================================
update public.locations set opening_hours = test_h.always() where id = test_h.id('1');
update public.orders set opens_at = now() - interval '5 seconds' where opens_at is not null;
select is(public.enqueue_unseen_order_reminders_seconds(10, 2), 3, 'apertura: avvisati i 3 ordini ancora in attesa');
select is((select string_agg(right(user_id::text, 2), ',' order by user_id) from public.notifications_outbox where kind = 'new_order' and payload ->> 'order_id' = test_h.oid(3)::text),
  'ad,e1', 'apertura: new_order a staff e admin');
select is((select payload from public.notifications_outbox where kind = 'new_order' and payload ->> 'order_id' = test_h.oid(3)::text and user_id = test_h.id('e1')),
  jsonb_build_object('order_id', test_h.oid(3), 'location_id', test_h.id('1'), 'location_name', 'Lequile', 'type', 'pickup', 'items_count', 1,
                     'time_mode', 'asap', 'requested_time', null, 'total', 16.00, 'outside_hours', true), 'apertura: payload esatto');
select is(test_h.n(2, 'new_order'), 0::bigint, 'ordine annullato prima dell''apertura: nessun avviso');
select is(test_h.n(10, 'new_order'), 0::bigint, 'ordine già accettato: nessun avviso');
select is((select count(*) from public.notifications_outbox where kind = 'order_unseen'), 0::bigint, 'apertura: il primo avviso non è un rinvio');
select is(public.enqueue_unseen_order_reminders_seconds(10, 2), 0, 'secondo giro subito dopo: niente di nuovo');
select is(test_h.n(1, 'new_order'), 2::bigint, 'new_order mai duplicato (una riga per destinatario)');
-- 12 secondi dopo: rinvio normale
update public.orders set last_alert_at = now() - interval '12 seconds', opens_at = now() - interval '4 minutes' where last_alert_at is not null;
select is(public.enqueue_unseen_order_reminders_seconds(10, 2), 3, 'poi partono i rinvii normali');
select is(test_h.n(1, 'new_order') || '|' || test_h.n(1, 'order_unseen'), '2|2', 'rinvio: order_unseen, non un secondo new_order');
select is((select distinct payload ->> 'minutes_waiting' from public.notifications_outbox where kind = 'order_unseen' and payload ->> 'order_id' = test_h.oid(1)::text), '4',
  'rinvio: minuti di attesa dall''apertura, non dalla notte');

-- ===========================================================================
-- Sede aperta: tutto come prima
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claim.sub', test_h.id('c3')::text, true);
select lives_ok($$select test_h.po(20, 'asap', null)$$, 'aperta: asap come prima');
select lives_ok($$select test_h.po(21, 'asap', now() - interval '1 minute')$$, 'aperta: «appena aprite» inviato un attimo dopo l''apertura vale come asap');
select lives_ok($$select test_h.po(22, 'scheduled', now() + interval '3 days')$$, 'aperta: si prenota ancora fino a 7 giorni');
reset role;
set constraints all immediate;
select is((select count(*) from public.orders where opens_at is null and requested_time is null and id in (test_h.oid(20), test_h.oid(21))), 2::bigint,
  'aperta: nessuna etichetta fuori orario, orario ignorato con asap');
select is(test_h.n(20, 'new_order') || '|' || test_h.n(22, 'new_order'), '2|2', 'aperta: new_order subito');
select is((select bool_or(payload ? 'outside_hours') from public.notifications_outbox where payload ->> 'order_id' = test_h.oid(20)::text), false,
  'aperta: payload senza outside_hours');
select is((select last_alert_at from public.orders where id = test_h.oid(20)), now(), 'aperta: last_alert_at valorizzata');
-- avviso immediato fallito (last_alert_at null) a sede aperta: resta un rinvio order_unseen, come prima
update public.orders set last_alert_at = null, created_at = now() - interval '1 minute' where id = test_h.oid(20);
update public.orders set last_alert_at = now() where id <> test_h.oid(20);
select is(public.enqueue_unseen_order_reminders_seconds(10, 2), 1, 'aperta: ordine non avvisato ripreso dal job');
select is(test_h.n(20, 'order_unseen') || '|' || test_h.n(20, 'new_order'), '2|2',
  'aperta: un ordine non avvisato si recupera con order_unseen');

select * from finish();
rollback;
