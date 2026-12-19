begin;
create extension if not exists pgtap;
select plan(178);

-- ===========================================================================
-- 0025 (Fase 3, Blocco A): rinvii delivery_waiting finché la consegna è libera, chiusura dei
-- turni dimenticati, job. Fixture (superutente); now() è fisso nella transazione.
-- Sedi: L1 Lequile, L2 Lecce, L3 Galatina. Rider: a1 (L1, token, in turno), a2 (L1, senza token,
-- in turno), a3 (L2, token, in turno), a4 (L1, token, mai in turno), a5 (L1, token, entra dopo),
-- a6 (L3, token, entra dopo); b1..b9, ba, bb rider di L1 per i turni dimenticati. e1 staff L1.
-- ===========================================================================
insert into public.locations (id, name, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes)
select ('00000000-0000-0000-0002-00000000000' || n)::uuid, nm,
       '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}',
       true, true, 2.00, 30
  from (values (1, 'Lequile'), (2, 'Lecce'), (3, 'Galatina')) v(n, nm);
insert into public.categories (id, name) values ('00000000-0000-0000-0007-000000000001', 'Contorni');
insert into public.products (id, category_id, name, base_price) values
  ('00000000-0000-0000-0003-000000000001', '00000000-0000-0000-0007-000000000001', 'Patatine', 3.00);
insert into public.location_products (location_id, product_id)
  select l.id, '00000000-0000-0000-0003-000000000001' from public.locations l;

insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0001-0000000000' || u)::uuid, u || '@x.it', '{}'
  from unnest(array['c1', 'c2', 'c3', 'e1', 'a1', 'a2', 'a3', 'a4', 'a5', 'a6', 'b1', 'b2', 'b3', 'b4', 'b5', 'b6', 'b7', 'b8', 'b9', 'ba', 'bb']) u;
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000001'
 where right(id::text, 2) in ('a1', 'a2', 'a4', 'a5', 'b1', 'b2', 'b3', 'b4', 'b5', 'b6', 'b7', 'b8', 'b9', 'ba', 'bb');
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000002' where right(id::text, 2) = 'a3';
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000003' where right(id::text, 2) = 'a6';
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000001' where right(id::text, 2) = 'e1';
insert into public.push_tokens (user_id, token, platform, app)
select ('00000000-0000-0000-0001-0000000000' || u)::uuid, 'tok-' || u, 'android', 'rider' from unnest(array['a1', 'a3', 'a4', 'a5', 'a6']) u;

create schema test_h;
grant usage on schema test_h to authenticated, anon, service_role;
create function test_h.u(p text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0001-0000000000' || p)::uuid $$;
create function test_h.loc(n int) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0002-00000000000' || n)::uuid $$;
create function test_h.k(n int) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0009-' || lpad(n::text, 12, '0'))::uuid $$;
create function test_h.accepted(p_id uuid) returns uuid language sql security definer as
$$ update public.orders set status = 'accettato' where id = p_id returning id $$;
create function test_h.po(n int, p_loc int default 1, p_type text default 'delivery') returns uuid language sql as $$
  select test_h.accepted(public.place_order(
    p_idempotency_key => test_h.k(n), p_location_id => test_h.loc(p_loc), p_type => p_type::public.order_type,
    p_time_mode => 'asap', p_requested_time => null, p_phone => '333 1234567', p_email => null,
    p_address => 'Via Roma 1', p_note => 'nota riservata',
    p_items => jsonb_build_array(jsonb_build_object('product_id', '00000000-0000-0000-0003-000000000001', 'quantity', 1)),
    p_reward_id => null, p_customer_name => 'Cliente Riservato'))
$$;
create function test_h.oid(n int) returns uuid language sql stable security definer as
$$ select id from public.orders where idempotency_key = test_h.k(n) $$;
create function test_h.o(n int) returns public.orders language sql stable security definer as
$$ select * from public.orders where idempotency_key = test_h.k(n) $$;
-- destinatari dei rinvii dell'ordine n: 'rider(ultime 2 cifre)xconteggio', in ordine
create function test_h.dw(n int) returns text language sql stable security definer as $$
  select coalesce(string_agg(r || 'x' || c, ',' order by r), '')
    from (select right(user_id::text, 2) as r, count(*) as c from public.notifications_outbox
           where kind = 'delivery_waiting' and payload ->> 'order_id' = test_h.oid(n)::text group by 1) s
$$;
-- FIXTURE: pronto da p_secs secondi, mai avvisato
create function test_h.age(n int, p_secs int) returns void language sql security definer as
$$ update public.orders set ready_at = now() - make_interval(secs => p_secs), rider_alert_at = null where idempotency_key = test_h.k(n) $$;
-- FIXTURE: ultimo rinvio p_secs secondi fa
create function test_h.alerted(n int, p_secs int) returns void language sql security definer as
$$ update public.orders set rider_alert_at = now() - make_interval(secs => p_secs) where idempotency_key = test_h.k(n) $$;
-- FIXTURE: turno aperto per il rider p da p_mins minuti (eventualmente già chiuso p_end_mins fa)
create function test_h.shift(p text, p_mins int, p_end_mins int default null) returns uuid language sql security definer as $$
  insert into public.rider_shifts (rider_id, location_id, started_at, ended_at)
  values (test_h.u(p), test_h.loc(1), now() - make_interval(mins => p_mins),
          case when p_end_mins is not null then now() - make_interval(mins => p_end_mins) end)
  returning id
$$;
create function test_h.open(p text) returns boolean language sql stable security definer as
$$ select exists (select 1 from public.rider_shifts where rider_id = test_h.u(p) and ended_at is null) $$;
-- impostazione v, poi lettura (volatile: una chiamata per riga)
create function test_h.urs(v text) returns int language plpgsql as
$$ begin perform set_config('app.settings.unclaimed_reminder_seconds', v, true); return public.unclaimed_reminder_seconds(); end $$;
create function test_h.sah(v text) returns int language plpgsql as
$$ begin perform set_config('app.settings.shift_auto_close_hours', v, true); return public.shift_auto_close_hours(); end $$;
grant execute on all functions in schema test_h to authenticated, anon, service_role;

-- ===========================================================================
-- Catalogo e privilegi
-- ===========================================================================
select has_column('public', 'orders', 'rider_alert_at', 'orders.rider_alert_at');
select col_type_is('public', 'orders', 'rider_alert_at', 'timestamp with time zone', 'orders.rider_alert_at è timestamptz');
select has_index('public', 'notifications_outbox', 'notifications_outbox_delivery_waiting_idx', 'indice per il tetto dei rinvii');
select ok((select pg_get_indexdef(i::regclass) ~ $re$\(\(payload ->> 'order_id'::text\)\), user_id\) WHERE \(kind = 'delivery_waiting'::text\)$re$
             from (values ('public.notifications_outbox_delivery_waiting_idx')) v(i)), 'indice: (order_id, user_id) solo delivery_waiting');
select ok((select prosecdef and 'search_path=""' = any(proconfig) from pg_proc where oid = f::regprocedure), f || ': security definer e search_path vuoto')
  from unnest(array['public.unclaimed_reminder_seconds()', 'public.shift_auto_close_hours()', 'public.enqueue_unclaimed_delivery_reminders(integer,integer)',
                    'public.close_stale_shifts()', 'public.schedule_rider_alert_jobs()', 'public.schedule_rider_alert_jobs_cron()']) f;
select is((select proacl::text from pg_proc where oid = f::regprocedure), '{postgres=X/postgres}',
  f || ': nessun EXECUTE a PUBLIC, anon, authenticated, service_role')
  from unnest(array['public.unclaimed_reminder_seconds()', 'public.shift_auto_close_hours()', 'public.enqueue_unclaimed_delivery_reminders(integer,integer)',
                    'public.close_stale_shifts()', 'public.schedule_rider_alert_jobs()', 'public.schedule_rider_alert_jobs_cron()']) f;
select ok((select provolatile = 's' from pg_proc where oid = f::regprocedure), f || ': stable')
  from unnest(array['public.unclaimed_reminder_seconds()', 'public.shift_auto_close_hours()']) f;
select is((select pronargdefaults::int from pg_proc where oid = 'public.enqueue_unclaimed_delivery_reminders(integer,integer)'::regprocedure), 2,
  'enqueue_unclaimed_delivery_reminders: entrambi i parametri con default');
select is((select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname = f), 1::bigint, f || ': una sola funzione')
  from unnest(array['enqueue_unclaimed_delivery_reminders', 'close_stale_shifts']) f;
-- blocchi (le corse vere sono in scripts/e2e-sql.sh, sezione (r))
select ok((select prosrc ~* 'for\s+update\s+of\s+o\s+skip\s+locked' from pg_proc where oid = 'public.enqueue_unclaimed_delivery_reminders(integer,integer)'::regprocedure),
  'rinvii: righe degli ordini FOR UPDATE SKIP LOCKED (sorgente)');
select ok((select prosrc ~* 'from\s+public\.rider_shifts\s+s.*for\s+update\s+skip\s+locked' from pg_proc where oid = 'public.close_stale_shifts()'::regprocedure),
  'turni dimenticati: turni FOR UPDATE SKIP LOCKED (sorgente)');
select is((select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname = 'schedule_push_jobs_cron'
             and prosrc ~ 'delivery|stale'), 0::bigint, 'schedule_push_jobs_cron non ridefinita (nessun job rider dentro)');

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok(c, '42501', null, 'authenticated: ' || c || ' negato')
  from unnest(array['select public.enqueue_unclaimed_delivery_reminders()', 'select public.close_stale_shifts()',
                    'select public.unclaimed_reminder_seconds()', 'select public.shift_auto_close_hours()',
                    'select public.schedule_rider_alert_jobs()', 'select public.schedule_rider_alert_jobs_cron()']) c;
reset role;
set local role service_role;
select throws_ok(c, '42501', null, 'service_role: ' || c || ' negato')
  from unnest(array['select public.enqueue_unclaimed_delivery_reminders()', 'select public.close_stale_shifts()',
                    'select public.unclaimed_reminder_seconds()', 'select public.shift_auto_close_hours()']) c;
reset role;
set local role anon;
select throws_ok('select public.enqueue_unclaimed_delivery_reminders()', '42501', null, 'anon: rinvii negati');
reset role;

-- ===========================================================================
-- Impostazioni
-- ===========================================================================
select is(public.unclaimed_reminder_seconds(), 40, 'unclaimed_reminder_seconds assente: 40');
select is(public.shift_auto_close_hours(), 14, 'shift_auto_close_hours assente: 14');
select is(test_h.urs(v), e, 'unclaimed_reminder_seconds ' || quote_literal(v) || ' -> ' || e)
  from (values ('9', 40), ('10', 10), (' 30 ', 30), ('3600', 3600), ('3601', 40), ('0', 40), ('-5', 40), ('abc', 40), ('', 40), ('45.5', 40), ('99999', 40)) v(v, e);
select is(test_h.sah(v), e, 'shift_auto_close_hours ' || quote_literal(v) || ' -> ' || e)
  from (values ('3', 14), ('4', 4), (' 12 ', 12), ('48', 48), ('49', 14), ('x', 14), ('', 14), ('100', 14)) v(v, e);
select set_config('app.settings.unclaimed_reminder_seconds', '', true), set_config('app.settings.shift_auto_close_hours', '', true);

-- ===========================================================================
-- Rinvii
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select isnt(test_h.po(1), null::uuid, 'ordine 1 (Lequile)');
select isnt(test_h.po(2, 1, 'pickup'), null::uuid, 'asporto 2 (Lequile)');
select isnt(test_h.po(3, 2), null::uuid, 'ordine 3 (Lecce)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select isnt(test_h.po(4, 3), null::uuid, 'ordine 4 (Galatina, nessun rider in turno)');
select isnt(test_h.po(5), null::uuid, 'ordine 5 (Lequile)');
select isnt(test_h.po(6), null::uuid, 'ordine 6 (Lequile)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c3';
select isnt(test_h.po(n), null::uuid, 'ordine ' || n || ' (Lequile, per i turni dimenticati)') from generate_series(7, 13) n;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok($$select public.start_shift()$$, 'a1 apre il turno');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select lives_ok($$select public.start_shift()$$, 'a2 apre il turno');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a3';
select lives_ok($$select public.start_shift()$$, 'a3 apre il turno');
reset role;
update public.orders set status = 'pronto' where id in (test_h.oid(1), test_h.oid(2), test_h.oid(3), test_h.oid(4));
select test_h.age(n, 0) from unnest(array[1, 2, 3, 4]) n;

select is(public.enqueue_unclaimed_delivery_reminders(), 0, 'appena pronte: nessun rinvio');
-- FIXTURE: a4 ha avuto un turno a Lequile, già chiuso (il rinvio non deve raggiungerlo)
select is(test_h.shift('a4', 300, 60) is not null, true, 'a4: turno a Lequile chiuso da un''ora');
select test_h.age(1, 39);
select is(public.enqueue_unclaimed_delivery_reminders(), 0, 'pronta da 39 s (soglia 40, tolleranza 0): nessun rinvio');
select is((test_h.o(1)).rider_alert_at, null::timestamptz, 'rider_alert_at ancora nulla');
select test_h.age(1, 40);
select is(public.enqueue_unclaimed_delivery_reminders(), 1, 'pronta da 40 s: una consegna avvisata');
select is(test_h.dw(1), 'a1x1', 'solo a1: in turno nella sede con token (non a2 senza token, a3 altra sede, a4 con turno chiuso)');
select is((select payload || jsonb_build_object('app', app) from public.notifications_outbox where kind = 'delivery_waiting' and payload ->> 'order_id' = test_h.oid(1)::text),
  jsonb_build_object('order_id', test_h.oid(1), 'location_id', test_h.loc(1), 'minutes_waiting', 0, 'app', 'rider'),
  'payload {order_id, location_id, minutes_waiting} e app rider; nessun dato personale');
select is((test_h.o(1)).rider_alert_at, now(), 'rider_alert_at = adesso');
select is(public.enqueue_unclaimed_delivery_reminders(), 0, 'subito dopo: nessun nuovo rinvio');
-- job reale: soglia 40, tolleranza 2, giri ogni 10 s -> rinvio ogni 40 s (prima della fine della sirena di ~45 s)
select test_h.alerted(1, 39);
select is(public.enqueue_unclaimed_delivery_reminders(null, 0), 0, 'ultimo rinvio 39 s fa, tolleranza 0: niente');
select is(public.enqueue_unclaimed_delivery_reminders(null, 2), 1, 'ultimo rinvio 39 s fa, tolleranza 2: rinvio');
select test_h.alerted(1, 37);
select is(public.enqueue_unclaimed_delivery_reminders(null, 2), 0, 'ultimo rinvio 37 s fa, tolleranza 2: niente');
select test_h.alerted(1, 30);
select is(public.enqueue_unclaimed_delivery_reminders(null, 2), 0, 'giro precedente (30 s fa): niente, il rinvio parte al giro dei 40 s');
select test_h.alerted(1, 10);
select is(public.enqueue_unclaimed_delivery_reminders(10, 0), 1, 'soglia esplicita 10 s: rinvio');
select is(test_h.dw(1), 'a1x3', 'a1 ha ricevuto 3 rinvii (nessun dedup: sono rinvii)');
-- soglia dall'impostazione (FIXTURE: pronta da 10,5 minuti, così conta solo l'ultimo rinvio)
update public.orders set ready_at = now() - interval '10 minutes 30 seconds' where id = test_h.oid(1);
select set_config('app.settings.unclaimed_reminder_seconds', '60', true);
select test_h.alerted(1, 50);
select is(public.enqueue_unclaimed_delivery_reminders(), 0, 'impostazione 60: 50 s non bastano');
select test_h.alerted(1, 60);
select is(public.enqueue_unclaimed_delivery_reminders(), 1, 'impostazione 60: dopo 60 s rinvio');
select set_config('app.settings.unclaimed_reminder_seconds', '9', true);
select test_h.alerted(1, 10);
select is(public.enqueue_unclaimed_delivery_reminders(), 0, 'impostazione non valida (9): ripiego 40, 10 s non bastano');
select set_config('app.settings.unclaimed_reminder_seconds', '', true);
-- minuti di attesa da ready_at
select test_h.alerted(1, 40);
select is(public.enqueue_unclaimed_delivery_reminders(), 1, 'rinvio con pronta da 10,5 minuti');
select is((select max((payload ->> 'minutes_waiting')::int) from public.notifications_outbox where kind = 'delivery_waiting' and payload ->> 'order_id' = test_h.oid(1)::text),
  10, 'minutes_waiting = minuti interi da ready_at');
-- validazione
select throws_ok(c, 'P0001', 'invalid_request', c || ' -> invalid_request')
  from unnest(array['select public.enqueue_unclaimed_delivery_reminders(0, 0)', 'select public.enqueue_unclaimed_delivery_reminders(-1, 0)',
                    'select public.enqueue_unclaimed_delivery_reminders(10, 10)', 'select public.enqueue_unclaimed_delivery_reminders(10, -1)',
                    'select public.enqueue_unclaimed_delivery_reminders(10, null)', 'select public.enqueue_unclaimed_delivery_reminders(null, 40)']) c;
select is(public.enqueue_unclaimed_delivery_reminders(10, 9), 0, 'tolleranza 9 con soglia 10: ammessa');

-- nessuno in turno a Galatina: nessuna riga e rider_alert_at resta nulla; chi entra dopo è avvisato
select test_h.age(4, 600);
select is(public.enqueue_unclaimed_delivery_reminders(), 0, 'Galatina senza rider in turno: nessuna consegna avvisata');
select is(test_h.dw(4) || '|' || coalesce((test_h.o(4)).rider_alert_at::text, 'null'), '|null', 'nessuna riga e rider_alert_at nulla (si riprova)');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a6';
select lives_ok($$select public.start_shift()$$, 'a6 apre il turno a Galatina dopo');
reset role;
select is(public.enqueue_unclaimed_delivery_reminders(), 1, 'al giro successivo la consegna di Galatina è avvisata');
select is(test_h.dw(4), 'a6x1', 'a6, entrato dopo, riceve il rinvio');
select is((select (payload ->> 'minutes_waiting')::int from public.notifications_outbox where kind = 'delivery_waiting' and payload ->> 'order_id' = test_h.oid(4)::text),
  10, 'con i minuti di attesa');
select is((test_h.o(4)).rider_alert_at, now(), 'rider_alert_at impostata solo ora');
-- Lecce: solo a3
select test_h.age(3, 100);
select is(public.enqueue_unclaimed_delivery_reminders(), 1, 'Lecce: consegna avvisata');
select is(test_h.dw(3), 'a3x1', 'Lecce: solo a3');
-- asporto mai (anche con una ready_at forzata)
update public.orders set ready_at = now() - interval '10 minutes', rider_alert_at = null where id = test_h.oid(2);
select is(public.enqueue_unclaimed_delivery_reminders(), 0, 'asporto pronto da 10 minuti: nessun rinvio');
select is(test_h.dw(2), '', 'asporto: nessuna riga');
-- a5 entra in turno: riceve i rinvii successivi
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a5';
select lives_ok($$select public.start_shift()$$, 'a5 apre il turno a Lequile');
reset role;
select test_h.alerted(1, 40);
select is(public.enqueue_unclaimed_delivery_reminders(), 1, 'rinvio dopo l''ingresso di a5');
select is(test_h.dw(1), 'a1x6,a5x1', 'a5 entrato dopo riceve il rinvio; a4 fuori turno mai');

-- ordine non più libero: accettato, preso, rilasciato, annullato
update public.orders set created_at = now() - interval '1 hour', ready_at = now() - interval '10 minutes' where id = test_h.oid(5);
select is(public.enqueue_unclaimed_delivery_reminders(), 0, 'consegna ancora accettata: nessun rinvio');
update public.orders set status = 'pronto' where id = test_h.oid(5);
select test_h.age(5, 300);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(5)), 'a1 prende la 5');
reset role;
select is(public.enqueue_unclaimed_delivery_reminders(), 0, 'consegna presa: nessun rinvio');
select is(test_h.dw(5), '', 'consegna presa: nessuna riga');
-- niente sirena a chi ha una consegna in corso (sicurezza alla guida): né rinvii né delivery_available
select test_h.alerted(1, 40);
select is(public.enqueue_unclaimed_delivery_reminders(), 1, 'ordine 1 ancora libero: rinvio');
select is(test_h.dw(1), 'a1x6,a5x2', 'a1 in consegna non riceve il rinvio; a5 sì');
update public.orders set status = 'pronto' where id = test_h.oid(6);
select is((select string_agg(right(user_id::text, 2), ',' order by user_id) from public.notifications_outbox
            where kind = 'delivery_available' and payload ->> 'order_id' = test_h.oid(6)::text),
  'a5', 'nuova consegna pronta: delivery_available a a5, non ad a1 in consegna');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.release_delivery(%L)', test_h.oid(5)), 'lo staff toglie la 5 ad a1');
reset role;
select is((test_h.o(5)).ready_at, now() - interval '300 seconds', 'il rilascio conserva ready_at (pronta da 5 minuti)');
select is(public.enqueue_unclaimed_delivery_reminders(), 1, 'consegna rilasciata: i rinvii riprendono subito');
select is(test_h.dw(5), 'a5x1', 'a1, a cui è stata tolta, non riceve il rinvio («non portarla» non viene sostituita)');
update public.rider_events set at = now() - interval '9 minutes' where order_id = test_h.oid(5) and kind = 'release';
select test_h.alerted(5, 40);
select is(public.enqueue_unclaimed_delivery_reminders(), 1, 'rilascio di 9 minuti fa: rinvio');
select is(test_h.dw(5), 'a5x2', 'a1 ancora escluso a 9 minuti');
update public.rider_events set at = now() - interval '11 minutes' where order_id = test_h.oid(5) and kind = 'release';
select test_h.alerted(5, 40);
select is(public.enqueue_unclaimed_delivery_reminders(), 1, 'rilascio di 11 minuti fa: rinvio');
select is(test_h.dw(5), 'a1x1,a5x3', 'dopo 10 minuti a1 torna a ricevere i rinvii');
-- delivery_available a un rilascio: non a chi la aveva
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select public.claim_delivery(%L)', test_h.oid(6)), 'a1 prende la 6 (non aveva ricevuto delivery_available)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.release_delivery(%L)', test_h.oid(6)), 'lo staff toglie la 6 ad a1');
reset role;
select is((select string_agg(right(user_id::text, 2), ',' order by user_id) from public.notifications_outbox
            where kind = 'delivery_available' and payload ->> 'order_id' = test_h.oid(6)::text),
  'a5', 'rilascio: nessun delivery_available ad a1 (ha già «Consegna riassegnata»)');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.cancel_order(%L)', test_h.oid(5)), 'lo staff annulla la 5');
reset role;
select test_h.alerted(5, 100);
select is(public.enqueue_unclaimed_delivery_reminders(), 0, 'consegna annullata: nessun rinvio');
-- ready_at nulla (ordine precedente a 0024): mai rinvii
update public.orders set ready_at = null, rider_alert_at = null, created_at = now() - interval '30 minutes' where id = test_h.oid(6);
select is(public.enqueue_unclaimed_delivery_reminders(), 0, 'ready_at nulla: nessun rinvio (ordini storici)');
select is(test_h.dw(6), '', 'ready_at nulla: nessuna riga');
-- età massima: pronta da meno di 3 ore
update public.orders set ready_at = now() - interval '3 hours 1 minute' where id = test_h.oid(6);
select is(public.enqueue_unclaimed_delivery_reminders(), 0, 'pronta da 3h01m: nessun rinvio');
update public.orders set ready_at = now() - interval '2 hours 59 minutes' where id = test_h.oid(6);
select is(public.enqueue_unclaimed_delivery_reminders(), 1, 'pronta da 2h59m: rinvio');
select is(test_h.dw(6), 'a5x1', 'rinvio ad a5 (a1 ha appena perso la 6)');
-- riapertura (da SQL: pronto -> in_preparazione -> pronto): ready_at nuova, la soglia riparte da lì
update public.orders set status = 'in_preparazione' where id = test_h.oid(6);
update public.orders set status = 'pronto' where id = test_h.oid(6);
select is((test_h.o(6)).ready_at, now(), 'riportata a pronto: ready_at = adesso');
select test_h.alerted(6, 100);
select is(public.enqueue_unclaimed_delivery_reminders(), 0, 'ultimo rinvio di 100 s fa ma pronta da adesso: nessun rinvio');
-- sede chiusa: nessun rinvio
update public.orders set ready_at = now() - interval '100 seconds', rider_alert_at = null where id = test_h.oid(6);
update public.locations set opening_hours = '{"mon":[],"tue":[],"wed":[],"thu":[],"fri":[],"sat":[],"sun":[]}' where id = test_h.loc(1);
select is(public.enqueue_unclaimed_delivery_reminders(), 0, 'sede chiusa: nessun rinvio');
update public.locations set opening_hours = (select opening_hours from public.locations where id = test_h.loc(2)) where id = test_h.loc(1);
select is(public.enqueue_unclaimed_delivery_reminders(), 1, 'sede di nuovo aperta: rinvio');
select is(test_h.dw(6), 'a5x2', 'rinvio ad a5');

-- tetto: 120 rinvii per rider e ordine (contano anche le righe fallite)
insert into public.notifications_outbox (user_id, app, kind, payload, failed_at)
select test_h.u('a1'), 'rider', 'delivery_waiting', jsonb_build_object('order_id', test_h.oid(1)), case when g % 2 = 0 then now() end
  from generate_series(1, 113) g;
select is(test_h.dw(1), 'a1x119,a5x2', 'a1 ha 119 rinvii per l''ordine 1');
select test_h.alerted(1, 40);
select is(public.enqueue_unclaimed_delivery_reminders(), 1, '119 presenti: il 120° parte');
select is(test_h.dw(1), 'a1x120,a5x3', 'a1 arriva a 120');
select test_h.alerted(1, 40);
select is(public.enqueue_unclaimed_delivery_reminders(), 1, 'a1 al tetto: la consegna è avvisata solo ad a5');
select is(test_h.dw(1), 'a1x120,a5x4', 'il 121° di a1 non parte; a5 continua (tetto per rider)');
insert into public.notifications_outbox (user_id, app, kind, payload)
select test_h.u('a5'), 'rider', 'delivery_waiting', jsonb_build_object('order_id', test_h.oid(1)) from generate_series(1, 116);
select test_h.alerted(1, 100);
select is(public.enqueue_unclaimed_delivery_reminders(), 0, 'tutti al tetto: nessuna consegna avvisata');
select is(test_h.dw(1), 'a1x120,a5x120', 'nessuna riga oltre il tetto');
select is((test_h.o(1)).rider_alert_at, now() - interval '100 seconds', 'senza righe accodate rider_alert_at non cambia');

-- ===========================================================================
-- Turni dimenticati
-- ===========================================================================
reset role;
create temp table sh on commit drop as
select test_h.shift('b1', 14 * 60 + 1) as b1, test_h.shift('b2', 14 * 60 - 1) as b2, test_h.shift('b3', 20 * 60) as b3,
       test_h.shift('b4', 20 * 60, 5 * 60) as b4, test_h.shift('b5', 15 * 60) as b5,
       test_h.shift('b1', 18 * 60, 15 * 60) as b1_old, test_h.shift('ba', 24 * 60 + 1) as ba, test_h.shift('bb', 24 * 60 - 1) as bb;
-- b1 ha una consegna dimenticata su un turno VECCHIO (già chiuso): non blocca il turno attuale
update public.orders set status = 'in_consegna', rider_id = test_h.u('b1'), rider_shift_id = (select b1_old from sh), rider_claimed_at = now() - interval '17 hours'
 where id = test_h.oid(10);
-- ba (24h01m) e bb (23h59m) con una consegna dimenticata in corso dall'inizio del turno
update public.orders set status = 'in_consegna', rider_id = test_h.u('ba'), rider_shift_id = (select ba from sh), rider_claimed_at = now() - interval '23 hours 50 minutes'
 where id = test_h.oid(11);
update public.orders set status = 'in_consegna', rider_id = test_h.u('bb'), rider_shift_id = (select bb from sh), rider_claimed_at = now() - interval '23 hours 50 minutes'
 where id = test_h.oid(12);
-- b3 con una consegna in corso; b5 con una conclusa e una annullata
update public.orders set status = 'in_consegna', rider_id = test_h.u('b3'), rider_shift_id = (select b3 from sh), rider_claimed_at = now() - interval '1 hour'
 where id = test_h.oid(7);
update public.orders set status = 'completato', rider_id = test_h.u('b5'), rider_shift_id = (select b5 from sh), rider_claimed_at = now() - interval '2 hours',
       delivered_at = now() - interval '1 hour', paid_with = 'cash' where id = test_h.oid(8);
update public.orders set status = 'annullato', rider_id = test_h.u('b5'), rider_shift_id = (select b5 from sh), rider_claimed_at = now() - interval '2 hours'
 where id = test_h.oid(9);
select is(public.close_stale_shifts(), 3, 'chiusi 3 turni (b1, b5 e ba)');
select is((select string_agg(right(rider_id::text, 2) || ':' || coalesce((ended_at = now())::text, 'aperto'), ',' order by right(rider_id::text, 2))
             from public.rider_shifts where id in (select unnest(array[b1, b2, b3, b4, b5, ba, bb]) from sh)),
  'b1:true,b2:aperto,b3:aperto,b4:false,b5:true,ba:true,bb:aperto',
  '14h01m chiuso (la consegna dimenticata di un turno vecchio non conta); 13h59m aperto; con consegna in corso aperto; già chiuso invariato; '
  || 'con consegne solo concluse/annullate chiuso; con consegna in corso: oltre 24 h chiuso comunque, a 23h59m aperto');
select is((test_h.o(11)).status::text || '|' || right((test_h.o(11)).rider_id::text, 2) || '|' || ((test_h.o(11)).rider_shift_id = (select ba from sh)),
  'in_consegna|ba|true', 'consegna dimenticata: resta in consegna e assegnata (nessuna offerta ad altri rider)');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ba';
select lives_ok(format('select public.complete_delivery(%L, ''cash'')', test_h.oid(11)), 'ba può ancora concluderla a turno chiuso');
reset role;
select is((test_h.o(11)).status::text, 'completato', 'consegna dimenticata conclusa');
select is((select ended_at from public.rider_shifts where id = (select b4 from sh)), now() - interval '5 hours', 'il turno già chiuso conserva la sua fine');
select ok(test_h.open('a1') and test_h.open('a2') and test_h.open('a3') and test_h.open('a5') and test_h.open('a6'), 'i turni appena aperti restano aperti');
select is(public.close_stale_shifts(), 0, 'seconda esecuzione: nulla da chiudere');
update public.orders set status = 'completato', delivered_at = now(), paid_with = 'pos' where id = test_h.oid(7);
select is(public.close_stale_shifts(), 1, 'consegna conclusa: il turno di b3 si chiude al giro dopo');
select ok(not test_h.open('b3'), 'b3 chiuso');
-- impostazione
select set_config('app.settings.shift_auto_close_hours', '4', true);
select test_h.shift('b6', 4 * 60 + 1);
select test_h.shift('b7', 4 * 60 - 1);
select is(public.close_stale_shifts(), 2, 'impostazione 4: chiusi b2 (13h59m) e b6 (4h01m)');
select ok(not test_h.open('b2') and not test_h.open('b6') and test_h.open('b7'), 'b7 (3h59m) resta aperto');
select set_config('app.settings.shift_auto_close_hours', '3', true);
select is(public.close_stale_shifts(), 0, 'impostazione 3 non valida: ripiego 14, b7 resta aperto');
select set_config('app.settings.shift_auto_close_hours', '48', true);
-- b8 (47 h) con una consegna in corso presa 30 ore fa: con 48 ore il tetto è 48, resta aperto
update public.orders set status = 'in_consegna', rider_id = test_h.u('b8'), rider_shift_id = test_h.shift('b8', 47 * 60), rider_claimed_at = now() - interval '30 hours'
 where id = test_h.oid(13);
select test_h.shift('b9', 48 * 60 + 1);
select is(public.close_stale_shifts(), 1, 'impostazione 48: chiuso solo b9 (48h01m)');
select ok(test_h.open('b8') and not test_h.open('b9') and test_h.open('bb'), 'b8 (47 h, consegna presa 30 ore fa) e bb restano aperti');
select set_config('app.settings.shift_auto_close_hours', '49', true);
select is(public.close_stale_shifts(), 1, 'impostazione 49 non valida: ripiego 14 (tetto 24 h), b8 (47 h) chiuso comunque');
select ok(test_h.open('bb'), 'bb (23h59m con consegna in corso) ancora aperto');
select set_config('app.settings.shift_auto_close_hours', '', true);

-- ===========================================================================
-- Job (finto schema cron, come in 07_push)
-- ===========================================================================
select is(public.schedule_rider_alert_jobs(), 'pg_cron non disponibile: nessun job', 'schedule_rider_alert_jobs senza pg_cron: nessun job, nessun errore');
create schema cron;
create table cron.job (jobid bigserial primary key, jobname text unique, schedule text, command text);
create function cron.schedule(job_name text, schedule text, command text) returns bigint language sql as
$$ insert into cron.job (jobname, schedule, command) values (job_name, schedule, command) returning jobid $$;
create function cron.unschedule(job_id bigint) returns boolean language sql as
$$ delete from cron.job where jobid = job_id returning true $$;
insert into cron.job (jobname, schedule, command) values ('enqueue-unclaimed-delivery-reminders', '0 0 * * *', 'vecchio'),
  ('enqueue-unseen-order-reminders', '10 seconds', 'staff'), ('altro-job', '* * * * *', 'select 1');
select is(public.schedule_rider_alert_jobs_cron(), 2, 'schedule_rider_alert_jobs_cron: 2 job');
select is(public.schedule_rider_alert_jobs_cron(), 2, 'rieseguita: idempotente');
select is((select string_agg(jobname || '|' || schedule || '|' || command, E'\n' order by jobname) from cron.job),
  'altro-job|* * * * *|select 1' || E'\n' ||
  'enqueue-unclaimed-delivery-reminders|10 seconds|select public.enqueue_unclaimed_delivery_reminders(public.unclaimed_reminder_seconds(), 2)' || E'\n' ||
  'enqueue-unseen-order-reminders|10 seconds|staff' || E'\n' ||
  'rider-stale-shifts|*/15 * * * *|select public.close_stale_shifts()',
  'job rider: rinvii ogni 10 s con tolleranza 2, turni dimenticati ogni 15 minuti; gli altri job invariati');
select lives_ok((select command from cron.job where jobname = 'enqueue-unclaimed-delivery-reminders'), 'il comando dei rinvii si esegue');
select lives_ok((select command from cron.job where jobname = 'rider-stale-shifts'), 'il comando dei turni dimenticati si esegue');
select set_config('app.settings.unclaimed_reminder_seconds', 'non valida', true);
select lives_ok((select command from cron.job where jobname = 'enqueue-unclaimed-delivery-reminders'), 'il comando dei rinvii non solleva con un''impostazione non valida');
select set_config('app.settings.unclaimed_reminder_seconds', '10', true);
select lives_ok((select command from cron.job where jobname = 'enqueue-unclaimed-delivery-reminders'), 'con la soglia minima (10) la tolleranza 2 è ammessa');
create or replace function cron.schedule(job_name text, schedule text, command text) returns bigint language plpgsql as $$
begin
  if schedule ~ 'seconds' then raise exception 'invalid schedule: %', schedule; end if;
  insert into cron.job (jobname, schedule, command) values (job_name, schedule, command);
  return 1;
end $$;
select is(public.schedule_rider_alert_jobs_cron(), 2, 'pg_cron senza secondi: 2 job comunque');
select is((select schedule from cron.job where jobname = 'enqueue-unclaimed-delivery-reminders'), '* * * * *', 'ripiego dei rinvii: ogni minuto');
drop schema cron cascade;

select * from finish();
rollback;
