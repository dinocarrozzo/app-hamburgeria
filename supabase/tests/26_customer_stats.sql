begin;
create extension if not exists pgtap;
select plan(166);

-- ===========================================================================
-- Report e segmenti dei clienti, segmenti nelle campagne (0030, decisions §45).
-- Fixture (superutente). Prefissi UUID: 0001 utenti, 0002 sedi, 0003 prodotti, 0004 ordini,
-- 0007 categorie, 0009 chiavi di idempotenza. Giorni = giorni di calendario a Roma, ore 12.
--   c1 Anna   ordini a 90, 20 e 5 giorni (uno in preparazione) + uno annullato; consenso
--   c2 Bruno  registrato da 30 giorni, nessun ordine; token senza consenso
--   c3 Carla  registrata da 31 giorni, solo un ordine ANNULLATO; consenso RITIRATO
--   c4 Dario  ultimo ordine a 45 giorni, solo ritiro; consenso
--   c5 Elena  ultimo ordine a 120 giorni, solo consegna; token SENZA consenso
--   c6 Fabio  ultimo ordine a 121 giorni, solo consegna, a Lecce; consenso
--   c7 Gina   ultimo ordine a 44 giorni, solo ritiro, 80 punti; consenso
--   c8 Ivo    grande spesa, poi account ELIMINATO (ordini anonimizzati); consenso
--   e1 staff (con ordine e token clienti con consenso), a1 rider, ad admin: mai nei numeri
-- ===========================================================================
create schema test_h;
create function test_h.u(p text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0001-' || lpad(p, 12, '0'))::uuid $$;
create function test_h.d(n int) returns timestamptz language sql stable as
$$ select ((now() at time zone 'Europe/Rome')::date - n + time '12:00') at time zone 'Europe/Rome' $$;
create function test_h.today(n int default 0) returns date language sql stable as $$ select (now() at time zone 'Europe/Rome')::date - n $$;

insert into public.locations (id, name) values
  ('00000000-0000-0000-0002-000000000001', 'Lequile'), ('00000000-0000-0000-0002-000000000002', 'Lecce');
insert into public.categories (id, name) values
  ('00000000-0000-0000-0007-000000000001', 'Panini'), ('00000000-0000-0000-0007-000000000002', 'Contorni');
insert into public.products (id, category_id, name, base_price) values
  ('00000000-0000-0000-0003-000000000001', '00000000-0000-0000-0007-000000000001', 'Bacon Burger', 8),
  ('00000000-0000-0000-0003-000000000002', '00000000-0000-0000-0007-000000000002', 'Patatine', 3);
insert into public.rewards (name, points_cost, active) values ('Bibita', 100, true), ('Menu', 300, true), ('Spento', 50, false);

insert into auth.users (id, email, raw_user_meta_data, created_at) values
  (test_h.u('c1'), 'anna@x.it',  '{"full_name":"Anna Abituale","phone":"+39 333 111-2222"}', test_h.d(200)),
  (test_h.u('c2'), 'bruno@x.it', '{"full_name":"Bruno_Mai 100%"}', test_h.d(30)),
  (test_h.u('c3'), 'carla@x.it', '{"full_name":"Carla Annullata"}', test_h.d(31)),
  (test_h.u('c4'), 'dario@x.it', '{"full_name":"Dario Dormiente"}', test_h.d(300)),
  (test_h.u('c5'), 'elena@x.it', '{"full_name":"Elena Dormiente"}', test_h.d(300)),
  (test_h.u('c6'), 'fabio@x.it', '{"full_name":"Fabio Perso"}', test_h.d(300)),
  (test_h.u('c7'), 'gina@x.it',  '{"full_name":"Gina Vicina"}', test_h.d(300)),
  (test_h.u('c8'), 'ivo@x.it',   '{"full_name":"Ivo Eliminato","phone":"3498887777"}', test_h.d(1)),
  (test_h.u('e1'), 'staff@x.it', '{"full_name":"Staff Lequile"}', test_h.d(1)),
  (test_h.u('a1'), 'rider@x.it', '{"full_name":"Rider"}', test_h.d(1)),
  (test_h.u('ad'), 'admin@x.it', '{"full_name":"Admin"}', test_h.d(1));
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000001' where id = test_h.u('e1');
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000001' where id = test_h.u('a1');
update public.profiles set role = 'admin' where id = test_h.u('ad');

insert into public.push_tokens (user_id, token, platform, app, marketing_consent) values
  (test_h.u('c1'), 'tok-c1', 'android', 'customer', true),
  (test_h.u('c1'), 'tok-c1b', 'ios', 'customer', false),
  (test_h.u('c2'), 'tok-c2', 'android', 'customer', false),
  (test_h.u('c3'), 'tok-c3', 'android', 'customer', true),
  (test_h.u('c4'), 'tok-c4', 'android', 'customer', true),
  (test_h.u('c5'), 'tok-c5', 'android', 'customer', false),
  (test_h.u('c6'), 'tok-c6', 'android', 'customer', true),
  (test_h.u('c7'), 'tok-c7', 'android', 'customer', true),
  (test_h.u('c8'), 'tok-c8', 'android', 'customer', true),
  (test_h.u('e1'), 'tok-e1', 'android', 'customer', true);

-- ordine: n, cliente, sede (1 Lequile, 2 Lecce), tipo, stato, giorni fa, prodotti, consegna
create function test_h.ord(n int, p_user text, p_loc int, p_type public.order_type, p_status public.order_status,
                           p_days int, p_subtotal numeric, p_fee numeric default 0) returns void language sql as $$
  insert into public.orders (id, idempotency_key, user_id, location_id, type, time_mode, status, subtotal, delivery_fee, total, phone, customer_name, created_at)
  values (('00000000-0000-0000-0004-' || lpad(n::text, 12, '0'))::uuid, ('00000000-0000-0000-0009-' || lpad(n::text, 12, '0'))::uuid,
          test_h.u(p_user), ('00000000-0000-0000-0002-' || lpad(p_loc::text, 12, '0'))::uuid, p_type, 'asap', p_status,
          p_subtotal, p_fee, p_subtotal + p_fee, '333', 'Nome', test_h.d(p_days))
$$;
select test_h.ord(1, 'c1', 1, 'pickup', 'completato', 90, 10);
select test_h.ord(2, 'c1', 1, 'delivery', 'completato', 20, 20, 2);
select test_h.ord(3, 'c1', 2, 'pickup', 'in_preparazione', 5, 30);
select test_h.ord(4, 'c1', 1, 'pickup', 'annullato', 1, 100);
select test_h.ord(5, 'c3', 1, 'pickup', 'annullato', 3, 50);
select test_h.ord(6, 'c4', 1, 'pickup', 'completato', 45, 15);
select test_h.ord(7, 'c5', 1, 'delivery', 'completato', 120, 23, 2);
select test_h.ord(8, 'c6', 2, 'delivery', 'completato', 121, 40);
select test_h.ord(9, 'c7', 1, 'pickup', 'completato', 44, 12);
select test_h.ord(10, 'c8', 1, 'pickup', 'completato', 10, 500);
select test_h.ord(11, 'e1', 1, 'pickup', 'completato', 2, 900);

insert into public.order_items (order_id, product_id, product_name, quantity, unit_price, is_reward, position)
select ('00000000-0000-0000-0004-' || lpad(v.o::text, 12, '0'))::uuid, v.p, v.n, v.q, 1, v.r, v.pos from (values
  (1, '00000000-0000-0000-0003-000000000001'::uuid, 'Bacon vecchio nome', 2, false, 1),
  (2, '00000000-0000-0000-0003-000000000001'::uuid, 'Bacon Burger', 2, false, 1),
  (2, '00000000-0000-0000-0003-000000000002'::uuid, 'Patatine', 3, false, 2),
  (2, null::uuid, 'Bibita', 9, true, 3),
  (3, null::uuid, 'Panino tolto', 5, false, 1),
  (4, '00000000-0000-0000-0003-000000000002'::uuid, 'Patatine', 20, false, 1)) v(o, p, n, q, r, pos);

insert into public.loyalty_ledger (user_id, order_id, delta, reason, created_at)
select test_h.u(v.u), ('00000000-0000-0000-0004-' || lpad(v.o::text, 12, '0'))::uuid, v.d, v.r, test_h.d(v.days) from (values
  ('c1', 2, 60, 'order_earn', 20), ('c1', 2, -50, 'reward_redeem', 20), ('c1', 3, 30, 'order_earn', 5),
  ('c1', 4, -50, 'reward_redeem', 1), ('c1', 4, 50, 'reward_refund', 1),
  ('c4', 6, 100, 'order_earn', 45), ('c5', 7, 79, 'order_earn', 120), ('c6', 8, 99, 'order_earn', 121), ('c7', 9, 80, 'order_earn', 44),
  ('c8', 10, 90, 'order_earn', 10), ('e1', 11, 90, 'order_earn', 2)) v(u, o, d, r, days);

-- Anna ha poi ritirato il consenso su un ALTRO dispositivo: resta con consenso
insert into public.consent_log (user_id, granted, created_at) values (test_h.u('c1'), false, now() + interval '1 hour');

create function test_h.seg(p_key text) returns text language sql stable security definer as $$
  select coalesce(string_agg(right(s.user_id::text, 2), ',' order by s.user_id), '') from public.customer_segment_rows() s where s.key = p_key
$$;
-- 'chiave:totale/con consenso' per ogni segmento, dalla RPC
create function test_h.counts() returns text language sql stable as $$
  select string_agg((e ->> 'key') || ':' || (e ->> 'total') || '/' || (e ->> 'consented'), ' ' order by n)
    from jsonb_array_elements(public.customer_segments()) with ordinality t(e, n)
$$;
-- id (ultime due cifre) di un elenco, nell'ordine ricevuto
create function test_h.ids(p jsonb) returns text language sql immutable as $$
  select (p ->> 'total') || '|' || coalesce((select string_agg(right(e ->> 'user_id', 2), ',' order by n)
    from jsonb_array_elements(p -> 'rows') with ordinality t(e, n)), '')
$$;
create function test_h.aud(p_kind text, p_seg jsonb) returns int language sql stable as
$$ select (public.preview_audience(p_kind, p_seg) ->> 'recipients')::int $$;
create function test_h.rcp(p_title text) returns text language sql stable security definer as $$
  select coalesce(string_agg(right(q.user_id::text, 2), ',' order by q.user_id), '') from public.notifications_outbox q
   where q.payload ->> 'campaign_id' = (select id::text from public.campaigns where title = p_title)
$$;
grant usage on schema test_h to authenticated, anon;
grant execute on all functions in schema test_h to authenticated, anon;

-- ===========================================================================
-- Catalogo e privilegi
-- ===========================================================================
select ok((select prosecdef and provolatile = 's' and 'search_path=""' = any(proconfig) from pg_proc where oid = f::regprocedure),
          f || ': security definer, stable, search_path vuoto')
  from unnest(array['public.customer_dashboard(date,date,uuid)', 'public.customer_list(text,uuid,text,boolean,text,integer,integer)',
                    'public.customer_detail(uuid)', 'public.customer_segments()', 'public.preview_audience(text,jsonb)']) f;
select is((select proacl::text from pg_proc where oid = f::regprocedure), '{postgres=X/postgres,authenticated=X/postgres}', f || ': EXECUTE solo a authenticated')
  from unnest(array['public.customer_dashboard(date,date,uuid)', 'public.customer_list(text,uuid,text,boolean,text,integer,integer)',
                    'public.customer_detail(uuid)', 'public.customer_segments()', 'public.preview_audience(text,jsonb)']) f;
select ok((select proacl::text = '{postgres=X/postgres}' and 'search_path=""' = any(proconfig) from pg_proc where oid = f::regprocedure),
          f || ': interna, search_path vuoto')
  from unnest(array['public.customer_segment_config()', 'public.customer_days_ago(timestamptz)',
                    'public.customer_metrics()', 'public.customer_segment_rows()', 'public.customer_segment_catalog()', 'public.customer_stats_guard()',
                    'public.campaign_segment_ok(jsonb)', 'public.campaign_recipients(text,jsonb)']) f;
select is((select proacl::text from pg_proc where oid = 'public.customer_order_counts(public.order_status)'::regprocedure), '{postgres=X/postgres}',
  'customer_order_counts: interna');
select has_index('public', 'orders', 'orders_created_at_idx', 'indice ordini per data');
select has_index('public', 'loyalty_ledger', 'loyalty_ledger_created_at_idx', 'indice movimenti punti per data');

-- ===========================================================================
-- Accesso: staff, rider, cliente -> forbidden; senza sessione -> not_authenticated; anon -> 42501
-- ===========================================================================
create table test_h.calls (n int, sql text);
insert into test_h.calls values
  (1, $$select public.customer_dashboard('2026-01-01', '2026-01-31')$$), (2, $$select public.customer_list()$$),
  (3, $$select public.customer_detail(test_h.u('c1'))$$), (4, $$select public.customer_segments()$$),
  (5, $$select public.preview_audience('promotion', '{"type":"preset","key":"persi"}')$$),
  -- gli argomenti non validi non cambiano la risposta: prima l'autorizzazione
  (6, $$select public.customer_dashboard(null, null)$$), (7, $$select public.customer_list(p_limit => 0)$$),
  (8, $$select public.customer_detail(null)$$);
grant select on test_h.calls to authenticated, anon;

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok(sql, 'P0001', 'forbidden', 'staff: ' || sql) from test_h.calls order by n;
select is((select count(*)::int from public.profiles), 1, 'staff: dalla tabella profili legge solo il proprio');
select is((select count(*)::int from public.loyalty_ledger where user_id <> auth.uid()), 0, 'staff: nessun movimento punti altrui');
select is((select count(*)::int from public.consent_log where user_id <> auth.uid()), 0, 'staff: nessun consenso altrui');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok(sql, 'P0001', 'forbidden', 'rider: ' || sql) from test_h.calls order by n;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok(sql, 'P0001', 'forbidden', 'cliente: ' || sql) from test_h.calls order by n;
set local request.jwt.claim.sub = '';
select throws_ok(sql, 'P0001', 'not_authenticated', 'senza sessione: ' || sql) from test_h.calls order by n;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok(s, '42501', null, 'anche l''admin non esegue le funzioni interne: ' || s)
  from unnest(array['select * from public.customer_metrics()', 'select * from public.customer_segment_rows()',
                    'select * from public.campaign_recipients(''promotion'', ''{"type":"all"}'')']) s;
set local role anon;
set local request.jwt.claim.sub = '';
select throws_ok(sql, '42501', null, 'anon: ' || sql) from test_h.calls order by n;
reset role;

-- ===========================================================================
-- Consenso ritirato (c3) e account eliminato (c8), dalle vere RPC dei clienti
-- ===========================================================================
select is(test_h.seg('grandi_clienti'), 'c8', 'prima dell''eliminazione Ivo è il cliente che ha speso di più');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c3';
select lives_ok($$select public.set_marketing_consent('tok-c3', false, 'v1')$$, 'c3 ritira il consenso');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c8';
select lives_ok($$select public.delete_my_account()$$, 'c8 elimina l''account');
reset role;

-- ===========================================================================
-- Segmenti (limiti dei giorni compresi)
-- ===========================================================================
select is(test_h.seg(k), e, 'segmento ' || k || ': ' || e) from (values
  ('nuovi', 'c2'), ('mai_ordinato', 'c2,c3'), ('abituali', 'c1'), ('dormienti', 'c4,c5'), ('persi', 'c6'),
  ('grandi_clienti', 'c1'), ('solo_ritiro', 'c4,c7'), ('solo_consegna', 'c5,c6'), ('vicini_premio', 'c6,c7')) v(k, e);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is(test_h.counts(), 'nuovi:1/0 mai_ordinato:2/0 abituali:1/1 dormienti:2/1 persi:1/1 grandi_clienti:1/1 solo_ritiro:2/2 solo_consegna:2/1 vicini_premio:2/2',
  'customer_segments: totale e con consenso, nell''ordine del catalogo');
select is((select e ->> 'rule' from jsonb_array_elements(public.customer_segments()) e where e ->> 'key' = 'dormienti'),
  'Ultimo ordine tra 45 e 120 giorni fa', 'la regola mostrata viene dalle costanti');

-- ===========================================================================
-- Cruscotto
-- ===========================================================================
select is(public.customer_dashboard(test_h.today(120), test_h.today()),
  '{"registered_customers":7,"new_customers":2,"consented_customers":4,"ordering_customers":4,"recurring_customers":1,"repeat_rate":0.2500,
    "orders":6,"revenue":114.00,"avg_ticket":19.00,"orders_per_customer":1.50,"points_earned":349,"points_redeemed":50}'::jsonb,
  'cruscotto 120 giorni, tutte le sedi: niente annullati, staff né account eliminati; premio stornato non contato');
select is(public.customer_dashboard(test_h.today(29), test_h.today(), '00000000-0000-0000-0002-000000000002'),
  '{"registered_customers":2,"new_customers":0,"consented_customers":2,"ordering_customers":1,"recurring_customers":0,"repeat_rate":0,
    "orders":1,"revenue":30.00,"avg_ticket":30.00,"orders_per_customer":1.00,"points_earned":30,"points_redeemed":0}'::jsonb,
  'cruscotto 30 giorni, Lecce: solo clienti, ordini e punti di quella sede');
select is(public.customer_dashboard('2020-01-01', '2020-01-31'),
  '{"registered_customers":7,"new_customers":0,"consented_customers":4,"ordering_customers":0,"recurring_customers":0,"repeat_rate":null,
    "orders":0,"revenue":0,"avg_ticket":null,"orders_per_customer":null,"points_earned":0,"points_redeemed":0}'::jsonb,
  'periodo vuoto: zeri e rapporti nulli, nessuna divisione per zero');
select is(public.customer_dashboard(test_h.today(45), test_h.today(45)) ->> 'orders', '1', 'un solo giorno: estremi compresi');
select is(public.customer_dashboard(test_h.today(46), test_h.today(46)) ->> 'orders', '0', 'il giorno prima: niente');
select throws_ok(s, 'P0001', e, s || ' -> ' || e) from (values
  ($$select public.customer_dashboard(null, '2026-01-01')$$, 'invalid_period'),
  ($$select public.customer_dashboard('2026-01-02', '2026-01-01')$$, 'invalid_period'),
  ($$select public.customer_dashboard('-infinity', 'infinity')$$, 'invalid_period'),
  ($$select public.customer_dashboard('2000-01-01', '2026-01-01')$$, 'invalid_period'),
  ($$select public.customer_dashboard('2026-01-01', '2026-01-02', '00000000-0000-0000-0002-0000000000ff')$$, 'location_not_found')) v(s, e);

-- ===========================================================================
-- Elenco
-- ===========================================================================
select is(test_h.ids(public.customer_list()), '7|c1,c7,c4,c5,c6,c2,c3', 'elenco: ultimo ordine prima, chi non ha ordini in fondo');
select is(test_h.ids(public.customer_list(p_sort => 'spent')), '7|c1,c6,c5,c4,c7,c2,c3', 'per spesa');
select is(test_h.ids(public.customer_list(p_sort => 'orders')), '7|c1,c4,c5,c6,c7,c2,c3', 'per numero di ordini, poi id');
select is(test_h.ids(public.customer_list(p_sort => 'registered', p_limit => 3)), '7|c2,c3,c1', 'per registrazione, i più recenti prima');
select is(test_h.ids(public.customer_list(p_sort => 'name')), '7|c1,c2,c3,c4,c5,c6,c7', 'per nome');
select is(test_h.ids(public.customer_list(p_limit => 3, p_offset => 3)), '7|c5,c6,c2', 'seconda pagina: il totale resta 7');
select is(test_h.ids(public.customer_list(p_limit => 3, p_offset => 9)), '7|', 'oltre la fine: righe vuote');
select is(test_h.ids(public.customer_list(p_search => s)), e, 'ricerca ' || quote_literal(s) || ' -> ' || e) from (values
  ('  DORMIENTE ', '2|c4,c5'), ('gina@X.it', '1|c7'), ('333 1112222', '1|c1'), ('12', '0|'), ('%', '1|c2'), ('_', '1|c2'),
  ('ivo', '0|'), ('3498887777', '0|'), ('staff', '0|'), ('   ', '7|c1,c7,c4,c5,c6,c2,c3')) v(s, e);
select is(test_h.ids(public.customer_list(p_consent => true)), '4|c1,c7,c4,c6', 'filtro con consenso (il ritirato non c''è)');
select is(test_h.ids(public.customer_list(p_consent => false)), '3|c5,c2,c3', 'filtro senza consenso');
select is(test_h.ids(public.customer_list(p_location_id => '00000000-0000-0000-0002-000000000002')), '2|c1,c6', 'filtro sede');
select is(test_h.ids(public.customer_list(p_segment => 'dormienti', p_consent => true)), '1|c4', 'segmento e consenso insieme');
select is(public.customer_list(p_search => 'anna') -> 'rows' -> 0,
  jsonb_build_object('user_id', test_h.u('c1'), 'full_name', 'Anna Abituale', 'email', 'anna@x.it', 'phone', '+39 333 111-2222',
    'registered_at', test_h.d(200), 'orders_count', 3, 'total_spent', 62.00, 'last_order_at', test_h.d(5), 'days_since_last_order', 5,
    'favorite_location', 'Lequile', 'points', 40, 'marketing_consent', true, 'segments', '["abituali","grandi_clienti"]'::jsonb), 'riga completa');
select throws_ok('select public.customer_list(' || a || ')', 'P0001', 'invalid_request', 'customer_list(' || a || ') -> invalid_request')
  from unnest(array['p_limit => 0', 'p_limit => 101', 'p_limit => null', 'p_offset => -1', 'p_sort => ''email''', 'p_segment => ''vip''',
                    'p_search => repeat(''a'', 101)']) a;

-- ===========================================================================
-- Scheda
-- ===========================================================================
select is(public.customer_detail(test_h.u('c1')) - 'marketing_consent_at' - 'registered_at',
  jsonb_build_object('user_id', test_h.u('c1'), 'full_name', 'Anna Abituale', 'email', 'anna@x.it', 'phone', '+39 333 111-2222',
    'orders_count', 3, 'total_spent', 62.00, 'avg_ticket', 20.67, 'first_order_at', test_h.d(90), 'last_order_at', test_h.d(5),
    'days_since_last_order', 5, 'pickup_count', 2, 'delivery_count', 1, 'favorite_type', 'pickup', 'favorite_location', 'Lequile',
    'points', 40, 'marketing_consent', true, 'segments', '["abituali","grandi_clienti"]'::jsonb,
    'top_products', '[{"name":"Panino tolto","quantity":5},{"name":"Bacon Burger","quantity":4},{"name":"Patatine","quantity":3}]'::jsonb,
    'top_categories', '[{"name":"Panini","quantity":4},{"name":"Contorni","quantity":3}]'::jsonb),
  'scheda: niente annullati né premi; prodotto rinominato in una riga sola; prodotto cancellato senza categoria');
select is((public.customer_detail(test_h.u('c1')) ->> 'marketing_consent_at')::timestamptz,
  (select max(created_at) from public.consent_log where user_id = test_h.u('c1') and granted), 'con consenso: data della concessione, non del ritiro su un altro dispositivo');
select is((public.customer_detail(test_h.u('c3')) ->> 'marketing_consent_at')::timestamptz,
  (select max(created_at) from public.consent_log where user_id = test_h.u('c3') and not granted), 'consenso ritirato: data del ritiro');
select is(public.customer_detail(test_h.u('c2')) - array['user_id', 'full_name', 'email', 'phone', 'registered_at'],
  '{"orders_count":0,"total_spent":0,"avg_ticket":null,"first_order_at":null,"last_order_at":null,"days_since_last_order":null,"pickup_count":0,
    "delivery_count":0,"favorite_type":null,"favorite_location":null,"points":0,"marketing_consent":false,"marketing_consent_at":null,
    "segments":["nuovi","mai_ordinato"],"top_products":[],"top_categories":[]}'::jsonb, 'scheda di chi non ha mai ordinato');
select throws_ok($$select public.customer_detail(test_h.u('$$ || w || $$'))$$, 'P0001', 'customer_not_found', w || ': customer_not_found')
  from unnest(array['c8', 'e1', 'a1', 'ad']) w;

-- ===========================================================================
-- Campagne: formato dei segmenti, destinatari, invio
-- ===========================================================================
reset role;
select is(public.campaign_segment_ok(s), e, 'segmento ' || s::text || ' -> ' || e) from (values
  ('{"type":"preset","key":"dormienti"}'::jsonb, true),
  ('{"type":"preset","key":"persi","location_id":"00000000-0000-0000-0002-000000000002"}', true),
  ('{"type":"all"}', true), ('{"type":"consented"}', true),
  ('{"type":"preset"}', false), ('{"type":"preset","key":"vip"}', false), ('{"type":"preset","key":null}', false),
  ('{"type":"preset","key":1}', false), ('{"type":"all","key":"persi"}', false), ('{"type":"preset","key":"persi","extra":1}', false)) v(s, e);
select ok((select bool_and(public.campaign_segment_ok(jsonb_build_object('type', 'preset', 'key', key))) from public.customer_segment_catalog()),
  'ogni segmento del catalogo è ammesso nelle campagne');
set local role authenticated;
select is(test_h.aud(k, s::jsonb), e, k || ' ' || s || ' -> ' || e) from (values
  ('promotion', '{"type":"all"}', 5), ('info', '{"type":"all"}', 8), ('info', '{"type":"consented"}', 5),
  ('promotion', '{"type":"preset","key":"dormienti"}', 1), ('info', '{"type":"preset","key":"dormienti"}', 2),
  ('promotion', '{"type":"preset","key":"mai_ordinato"}', 0),
  ('promotion', '{"type":"preset","key":"solo_consegna","location_id":"00000000-0000-0000-0002-000000000001"}', 0),
  ('promotion', '{"type":"preset","key":"solo_consegna","location_id":"00000000-0000-0000-0002-000000000002"}', 1)) v(k, s, e);
select throws_ok($$select public.preview_audience('sms', '{"type":"all"}')$$, 'P0001', 'invalid_request', 'tipo sconosciuto');
select throws_ok($$select public.preview_audience('promotion', '{"type":"preset","key":"vip"}')$$, 'P0001', 'invalid_segment', 'segmento sconosciuto');
select throws_ok($$select public.preview_audience('promotion', null)$$, 'P0001', 'invalid_segment', 'segmento nullo');

select lives_ok($$insert into public.campaigns (kind, title, body, segment) values
  ('promotion', 'Ci manchi', 'Torna', '{"type":"preset","key":"dormienti"}'), ('info', 'Chiuso', 'Lunedì', '{"type":"preset","key":"dormienti"}')$$,
  'l''admin salva bozze con un segmento predefinito');
select is(public.preview_campaign((select id from public.campaigns where title = 'Ci manchi')),
  '{"recipients":1,"already_received_24h":0}'::jsonb, 'anteprima della bozza = anteprima dell''editor');
select lives_ok($$select public.send_campaign(id) from public.campaigns where title in ('Ci manchi', 'Chiuso')$$, 'invio');
select is(test_h.rcp('Ci manchi'), 'c4', 'PROMOZIONE ai dormienti: solo chi ha il consenso (c5 no)');
select is(test_h.rcp('Chiuso'), 'c4,c5', 'avviso ai dormienti: come sempre, senza consenso');
select is(public.preview_audience('promotion', '{"type":"preset","key":"dormienti"}'), '{"recipients":1,"already_received_24h":1}'::jsonb,
  'anteprima dell''editor: conta chi ha già ricevuto una promozione');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c4';
select lives_ok($$select public.set_marketing_consent('tok-c4', false, 'v1')$$, 'c4 ritira il consenso');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is(test_h.aud('promotion', '{"type":"preset","key":"dormienti"}'), 0, 'dopo il ritiro nessuna promozione');
reset role;

-- ===========================================================================
-- Le costanti comandano: cambiandole cambiano segmenti e testi
-- ===========================================================================
create or replace function public.customer_segment_config()
returns table (new_days int, regular_days int, regular_min_orders int, dormant_from_days int, dormant_to_days int,
               top_percent numeric, near_reward_percent numeric)
language sql immutable set search_path = '' as $$ select 31, 89, 2, 44, 119, 40.0, 79.0 $$;
select is(test_h.seg(k), e, 'costanti cambiate, ' || k || ': ' || e) from (values
  ('nuovi', 'c2,c3'), ('abituali', 'c1'), ('dormienti', 'c4,c7'), ('persi', 'c5,c6'), ('grandi_clienti', 'c1,c6'), ('vicini_premio', 'c5,c6,c7')) v(k, e);
select is((select rule from public.customer_segment_catalog() where key = 'grandi_clienti'), 'Il 40% che ha speso di più in totale', 'testo dalla costante');
update public.rewards set active = false;
select is(test_h.seg('vicini_premio'), '', 'senza premi attivi il segmento è vuoto');

select * from finish();
rollback;
