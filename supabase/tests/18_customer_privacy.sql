begin;
create extension if not exists pgtap;
select plan(137);

-- ===========================================================================
-- Consenso con versione, esportazione ed eliminazione dell'account (0020): set_marketing_consent,
-- log_marketing_consent (versione della transazione con ripiego su app_setting), export_my_data,
-- delete_my_account.
-- Fixture (superutente). Prefissi UUID: 0001 utenti, 0002 sedi, 0004 ordini, 0008 turni,
-- 0009 chiavi di idempotenza.
-- c1 ("Mario Rossi") cliente con dati (ordini, punti, consensi, token, coda); c2 altro cliente;
-- c3 cliente per gli ordini aperti; e1 staff Lequile; ad admin; a1 rider di Lequile.
-- ===========================================================================
insert into public.locations (id, name, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes) values
  ('00000000-0000-0000-0002-000000000001', 'Lequile', '{}', true, true, 2.00, 30);

insert into auth.users (id, email, raw_user_meta_data, created_at) values
  ('00000000-0000-0000-0001-0000000000c1', 'c1@x.it', '{"full_name":"Mario Rossi","phone":"3331112222"}', '2026-01-02 10:00:00+00'),
  ('00000000-0000-0000-0001-0000000000c2', 'c2@x.it', '{"full_name":"Giulia Neri","phone":"3209998888"}', '2026-02-03 10:00:00+00'),
  ('00000000-0000-0000-0001-0000000000c3', 'c3@x.it', '{}', now()),
  ('00000000-0000-0000-0001-0000000000a1', 'r1@x.it', '{"full_name":"Bruno Rider"}', now()),
  ('00000000-0000-0000-0001-0000000000e1', 'e1@x.it', '{}', now()),
  ('00000000-0000-0000-0001-0000000000ad', 'ad@x.it', '{}', now());
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000a1';
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000e1';
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0001-0000000000ad';
insert into public.push_tokens (id, user_id, token, platform, app, marketing_consent, created_at) values
  ('00000000-0000-0000-000b-000000000001', '00000000-0000-0000-0001-0000000000c1', 'tok-c1', 'android', 'customer', false, '2026-03-01 10:00:00+00'),
  ('00000000-0000-0000-000b-000000000002', '00000000-0000-0000-0001-0000000000c2', 'tok-c2', 'ios', 'customer', true, now()),
  ('00000000-0000-0000-000b-000000000003', '00000000-0000-0000-0001-0000000000ad', 'tok-ad', 'android', 'staff', false, now());

create schema test_h;
grant usage on schema test_h to authenticated, anon;
create function test_h.o(n int) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0004-' || lpad(n::text, 12, '0'))::uuid $$;
-- registro dei consensi di un utente come 'granted:versione' in ordine
create function test_h.log(p_user uuid) returns text language sql stable security definer as $$
  select coalesce(string_agg(granted::text || ':' || coalesce(policy_version, '-'), ',' order by created_at), '')
    from public.consent_log where user_id = p_user
$$;
create function test_h.consent(p_token text) returns boolean language sql stable security definer as
$$ select marketing_consent from public.push_tokens where token = p_token $$;
create function test_h.status(n int, s public.order_status) returns boolean language sql security definer as
$$ update public.orders set status = s where id = test_h.o(n) returning true $$;
create function test_h.exists_user(p_user uuid) returns boolean language sql stable security definer as
$$ select exists (select 1 from auth.users where id = p_user) $$;
grant execute on all functions in schema test_h to authenticated, anon;

-- ===========================================================================
-- Catalogo e ACL
-- ===========================================================================
select ok((select prosecdef and 'search_path=""' = any(proconfig) and provolatile = v from pg_proc where oid = f::regprocedure),
          f || ': security definer, search_path vuoto, volatilità ' || v)
  from (values ('public.set_marketing_consent(text, boolean, text)', 'v'), ('public.export_my_data()', 's'),
               ('public.delete_my_account()', 'v')) x(f, v);
select is((select proacl::text from pg_proc where oid = f::regprocedure), '{postgres=X/postgres,authenticated=X/postgres}',
          f || ': EXECUTE solo a authenticated')
  from unnest(array['public.set_marketing_consent(text, boolean, text)', 'public.export_my_data()', 'public.delete_my_account()']) f;
select is(pg_get_function_result(f::regprocedure), r, f || ' restituisce ' || r)
  from (values ('public.set_marketing_consent(text, boolean, text)', 'void'), ('public.export_my_data()', 'jsonb'),
               ('public.delete_my_account()', 'void')) x(f, r);
select ok((select prosecdef and 'search_path=""' = any(proconfig) and proacl::text = '{postgres=X/postgres}'
             from pg_proc where oid = 'public.log_marketing_consent()'::regprocedure),
  'log_marketing_consent: ridefinita con gli stessi attributi e privilegi');
select is((select count(*)::int from pg_trigger where tgname = 'push_tokens_consent_log' and tgrelid = 'public.push_tokens'::regclass
             and tgfoid = 'public.log_marketing_consent()'::regprocedure), 1, 'trigger push_tokens_consent_log invariato');
select ok((select prosrc ~ 'from public\.profiles p\s+where p\.id = v_uid\s+for update' from pg_proc where oid = 'public.delete_my_account()'::regprocedure),
  'delete_my_account: blocco FOR UPDATE della riga del profilo (sorgente; la corsa reale è in e2e-sql.sh)');
select is((select proacl::text || '|' || prosecdef || '|' || coalesce('search_path=""' = any(proconfig), false) from pg_proc
             where oid = 'public.anonymize_customer_orders(uuid)'::regprocedure),
  '{postgres=X/postgres}|false|true', 'anonymize_customer_orders: interna (nessun EXECUTE), invoker, search_path vuoto');
select is((select string_agg(e.enumlabel, ',' order by e.enumsortorder) from pg_enum e where e.enumtypid = 'public.order_status'::regtype),
  'nuovo,accettato,in_preparazione,pronto,in_consegna,completato,annullato',
  'stati degli ordini noti: delete_my_account considera aperto tutto tranne completato e annullato (un nuovo stato va rivisto)');
select ok(not has_function_privilege('service_role', f, 'execute') and not has_function_privilege('anon', f, 'execute'), f || ': né anon né service_role')
  from unnest(array['public.set_marketing_consent(text, boolean, text)', 'public.export_my_data()', 'public.delete_my_account()']) f;

-- ===========================================================================
-- set_marketing_consent
-- ===========================================================================
set local role anon;
select throws_ok('select public.set_marketing_consent(''tok-c1'', true, ''v1'')', '42501', 'permission denied for function set_marketing_consent', 'anon: negato');
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok('select public.set_marketing_consent(null, null, null)', 'P0001', 'not_authenticated', 'senza sessione: not_authenticated (prima di tutto)');

set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok(format('select public.set_marketing_consent(%L, %s, %L)', 'tok-c1', g, v), 'P0001', 'invalid_request', 'invalid_request: ' || t)
  from (values ('null', 'v1', 'consenso null'), ('true', null, 'versione null'), ('true', '', 'versione vuota'),
               ('true', '   ', 'versione di spazi'), ('false', repeat('a', 101), 'versione di 101 caratteri'), ('true', 'v 1', 'spazio'),
               ('true', 'v/1', 'barra'), ('true', 'v1;x', 'punto e virgola'), ('true', E'v1\n', 'a capo finale'),
               ('true', 'versiòne', 'lettera accentata')) x(g, v, t);
select throws_ok('select public.set_marketing_consent(''tok-sconosciuto'', null, ''v1'')', 'P0001', 'invalid_request',
  'parametri non validi con un token sconosciuto: invalid_request prima di token_not_found');
select throws_ok('select public.set_marketing_consent(''tok-sconosciuto'', true, ''v1'')', 'P0001', 'invalid_policy_version',
  'concessione con versione non pubblicata e token sconosciuto: invalid_policy_version prima di token_not_found');
select throws_ok('select public.set_marketing_consent(''tok-sconosciuto'', false, ''v1'')', 'P0001', 'token_not_found', 'token sconosciuto -> token_not_found');
select throws_ok('select public.set_marketing_consent(null, false, ''v1'')', 'P0001', 'token_not_found', 'token null -> token_not_found');
select throws_ok('select public.set_marketing_consent(''tok-c2'', false, ''v1'')', 'P0001', 'token_not_found', 'token di un altro cliente -> token_not_found');
select is(test_h.consent('tok-c2'), true, 'il consenso di c2 non è cambiato');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok('select public.set_marketing_consent(''tok-ad'', false, ''v1'')', 'P0001', 'token_not_found', 'token proprio ma dell''app staff -> token_not_found');
select is(test_h.consent('tok-ad'), false, 'token staff invariato');

-- versioni ammesse per CONCEDERE: solo quella in vigore, app_setting('marketing_policy_version')
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok('select public.set_marketing_consent(''tok-c1'', true, ''marketing-2026-12-v1'')', 'P0001', 'invalid_policy_version',
  'nessuna versione pubblicata (impostazione assente): concessione rifiutata');
set local app.settings.marketing_policy_version = 'marketing-2026-12-v1';
select throws_ok('select public.set_marketing_consent(''tok-c1'', true, ''marketing-2026-11'')', 'P0001', 'invalid_policy_version',
  'versione diversa da quella in vigore -> invalid_policy_version');
select throws_ok('select public.set_marketing_consent(''tok-c1'', true, ''MARKETING-2026-12-V1'')', 'P0001', 'invalid_policy_version',
  'confronto esatto (maiuscole diverse) -> invalid_policy_version');
select is(test_h.consent('tok-c1') || '|' || test_h.log('00000000-0000-0000-0001-0000000000c1'), 'false|', 'concessioni rifiutate: consenso e registro invariati');
select lives_ok('select public.set_marketing_consent(''tok-c1'', true, ''marketing-2026-12-v1'')', 'c1 concede il consenso con la versione in vigore');
select is(test_h.consent('tok-c1'), true, 'token di c1 con consenso');
select is(test_h.log('00000000-0000-0000-0001-0000000000c1'), 'true:marketing-2026-12-v1', 'registro: concessione con la versione passata');
select is((select token_id from public.consent_log where user_id = '00000000-0000-0000-0001-0000000000c1'), '00000000-0000-0000-000b-000000000001'::uuid,
  'registro: riga legata al token');
select is(nullif(current_setting('hamburgeria.consent_policy_version', true), ''), null, 'la versione della chiamata non resta impostata nella transazione');
select throws_ok('select public.set_marketing_consent(''tok-c1'', true, ''marketing-2027-01'')', 'P0001', 'invalid_policy_version',
  'già concesso, versione non pubblicata: rifiutata comunque');
select lives_ok('select public.set_marketing_consent(''tok-c1'', true, ''marketing-2026-12-v1'')', 'stesso valore con la versione in vigore: nessun errore');
select is(test_h.log('00000000-0000-0000-0001-0000000000c1'), 'true:marketing-2026-12-v1', 'stesso valore: nessuna nuova riga');
select lives_ok(format('select public.set_marketing_consent(%L, false, %L)', 'tok-c1', repeat('a', 100)),
  'ritiro con una versione non pubblicata di 100 caratteri: il ritiro è sempre ammesso');
select is(test_h.log('00000000-0000-0000-0001-0000000000c1'), 'true:marketing-2026-12-v1,false:' || repeat('a', 100), 'registro: ritiro con la sua versione');
-- le altre vie per concedere sono chiuse
select throws_ok('select public.register_push_token(''tok-c1'', ''android'', ''customer'', true)', 'P0001', 'invalid_request',
  'register_push_token con consenso true -> invalid_request');
select throws_ok('update public.push_tokens set marketing_consent = true where token = ''tok-c1''', '42501', 'permission denied for table push_tokens',
  'scrittura diretta del consenso negata (grant di colonna revocato)');
select throws_ok('insert into public.push_tokens (user_id, token, platform, app, marketing_consent) values (auth.uid(), ''tok-c1-x'', ''ios'', ''customer'', true)',
  '42501', 'permission denied for table push_tokens', 'INSERT diretto con consenso negato');
select is(test_h.consent('tok-c1') || '|' || test_h.log('00000000-0000-0000-0001-0000000000c1'), 'false|true:marketing-2026-12-v1,false:' || repeat('a', 100),
  'vie chiuse: consenso e registro invariati');
select is(has_column_privilege('authenticated', 'public.push_tokens', 'marketing_consent', 'UPDATE')
          or has_column_privilege('authenticated', 'public.push_tokens', 'marketing_consent', 'INSERT'), false,
  'authenticated: né UPDATE né INSERT su push_tokens.marketing_consent');
-- il ritiro da register_push_token resta possibile (versione dal ripiego)
select lives_ok('select public.set_marketing_consent(''tok-c1'', true, ''marketing-2026-12-v1'')', 'c1 concede di nuovo');
select lives_ok('select public.register_push_token(''tok-c1'', ''android'', ''customer'', null)', 'register_push_token senza consenso: invariato');
select is(test_h.consent('tok-c1'), true, 'consenso null: il valore resta');
select lives_ok('select public.register_push_token(''tok-c1'', ''android'', ''customer'', false)', 'register_push_token ritira il consenso');
select is(test_h.log('00000000-0000-0000-0001-0000000000c1'),
  'true:marketing-2026-12-v1,false:' || repeat('a', 100) || ',true:marketing-2026-12-v1,false:marketing-2026-12-v1',
  'register_push_token: ritiro con la versione dal ripiego (la precedente non trapela)');
select lives_ok('select public.set_marketing_consent(''tok-c1'', false, ''A.b_c-9'')', 'stesso valore (false): nessun errore');
select is(test_h.log('00000000-0000-0000-0001-0000000000c1') ~ 'A\.b_c-9', false, 'stesso valore: nessuna riga');
select lives_ok('select public.set_marketing_consent(''tok-c1'', true, ''marketing-2026-12-v1'')', 'concessione');
select lives_ok('select public.set_marketing_consent(''tok-c1'', false, ''A.b_c-9'')', 'ritiro con versione A.b_c-9');
select is(right(test_h.log('00000000-0000-0000-0001-0000000000c1'), 14), ',false:A.b_c-9', 'versione con lettere, cifre, punto, trattino basso e trattino');
select is(test_h.log('00000000-0000-0000-0001-0000000000c2'), 'true:-', 'c2: solo la riga della fixture (inserimento con consenso, nessuna versione configurata)');

-- ===========================================================================
-- Dati di c1 per esportazione ed eliminazione
-- ===========================================================================
reset role;
insert into public.rider_shifts (id, rider_id, location_id, started_at, ended_at) values
  ('00000000-0000-0000-0008-000000000001', '00000000-0000-0000-0001-0000000000a1', '00000000-0000-0000-0002-000000000001', now() - interval '4 hours', now() - interval '1 hour');
insert into public.orders (id, idempotency_key, user_id, location_id, type, time_mode, requested_time, promised_time, status,
                           subtotal, delivery_fee, total, phone, email, address, note, created_at, customer_name, address_notes,
                           dest_lat, dest_lng, rider_id, rider_shift_id, rider_claimed_at, delivered_at, paid_with, last_alert_at) values
  (test_h.o(1), '00000000-0000-0000-0009-000000000001', '00000000-0000-0000-0001-0000000000c1', '00000000-0000-0000-0002-000000000001',
   'delivery', 'asap', null, now() - interval '2 hours', 'completato', 10.50, 2.00, 12.50, '333 1112222', 'c1@x.it', 'Via Roma 1', 'Ben cotto',
   now() - interval '3 hours', 'Mario Rossi', 'Scala B', 40.3051, 18.1342, '00000000-0000-0000-0001-0000000000a1',
   '00000000-0000-0000-0008-000000000001', now() - interval '150 minutes', now() - interval '120 minutes', 'cash', now()),
  (test_h.o(2), '00000000-0000-0000-0009-000000000002', '00000000-0000-0000-0001-0000000000c1', '00000000-0000-0000-0002-000000000001',
   'pickup', 'asap', null, null, 'annullato', 3.00, 0, 3.00, '333 1112222', null, null, 'Senza sale', now() - interval '2 hours', 'Mario Rossi', null,
   null, null, null, null, null, null, null, null),
  (test_h.o(3), '00000000-0000-0000-0009-000000000003', '00000000-0000-0000-0001-0000000000c2', '00000000-0000-0000-0002-000000000001',
   'delivery', 'asap', null, null, 'completato', 3.00, 2.00, 5.00, '320 9998888', 'c2@x.it', 'Via Lecce 9', 'Citofono', now() - interval '1 hour',
   'Giulia Neri', 'Int. 2', 40.31, 18.13, null, null, null, null, null, null),
  (test_h.o(4), '00000000-0000-0000-0009-000000000004', '00000000-0000-0000-0001-0000000000c3', '00000000-0000-0000-0002-000000000001',
   'pickup', 'asap', null, null, 'nuovo', 3.00, 0, 3.00, '333 0000000', null, null, null, now(), null, null, null, null, null, null, null, null, null, null),
  (test_h.o(5), '00000000-0000-0000-0009-000000000005', '00000000-0000-0000-0001-0000000000e1', '00000000-0000-0000-0002-000000000001',
   'pickup', 'asap', null, null, 'nuovo', 3.00, 0, 3.00, '333 0000001', null, null, null, now(), 'Staff', null, null, null, null, null, null, null, null, null);
insert into public.order_items (order_id, product_id, product_name, quantity, unit_price, addons, removed_ingredients, is_reward, position) values
  (test_h.o(1), null, 'Classic Burger', 1, 8.00, '[]', '["cipolla"]', false, 1),
  (test_h.o(1), null, 'Coca-Cola', 1, 2.50, '[]', '[]', false, 2),
  (test_h.o(2), null, 'Patatine', 1, 3.00, '[]', '[]', false, 1),
  (test_h.o(3), null, 'Patatine', 1, 3.00, '[]', '[]', false, 1),
  (test_h.o(4), null, 'Patatine', 1, 3.00, '[]', '[]', false, 1),
  (test_h.o(5), null, 'Patatine', 1, 3.00, '[]', '[]', false, 1);
insert into public.loyalty_ledger (user_id, order_id, delta, reason, created_at) values
  ('00000000-0000-0000-0001-0000000000c1', null, 100, 'order_earn', now() - interval '5 hours'),
  ('00000000-0000-0000-0001-0000000000c1', test_h.o(1), 10, 'order_earn', now() - interval '1 hour'),
  ('00000000-0000-0000-0001-0000000000c2', test_h.o(3), 3, 'order_earn', now());
insert into public.notifications_outbox (user_id, app, kind, payload) values
  ('00000000-0000-0000-0001-0000000000c1', 'customer', 'order_status', jsonb_build_object('order_id', test_h.o(1), 'status', 'completato')),
  ('00000000-0000-0000-0001-0000000000c2', 'customer', 'order_status', jsonb_build_object('order_id', test_h.o(3), 'status', 'completato'));
insert into public.notifications_outbox (user_id, app, kind, payload, created_at, sent_at) values
  ('00000000-0000-0000-0001-0000000000c1', 'customer', 'campaign_promotion',
   jsonb_build_object('campaign_id', '00000000-0000-0000-000c-000000000001', 'title', 'Menu della settimana', 'body', 'Testo segreto',
                      'image_url', 'https://img.invalid/x.png', 'deep_link', 'hamburgeria://menu'),
   now() - interval '30 minutes', now() - interval '29 minutes'),
  ('00000000-0000-0000-0001-0000000000c1', 'customer', 'rider_near', jsonb_build_object('order_id', test_h.o(1), 'title', 'non esportare'), now() - interval '20 minutes', null), -- title: difesa, solo le campagne lo esportano
  ('00000000-0000-0000-0001-0000000000e1', 'staff', 'new_order',
   jsonb_build_object('order_id', test_h.o(3), 'location_name', 'Lequile', 'total', 5.00), now(), null);
insert into public.rider_events (order_id, rider_id, kind, actor_id) values
  (test_h.o(1), '00000000-0000-0000-0001-0000000000a1', 'claim', '00000000-0000-0000-0001-0000000000a1'),
  (test_h.o(1), '00000000-0000-0000-0001-0000000000a1', 'complete', '00000000-0000-0000-0001-0000000000a1');

-- ===========================================================================
-- export_my_data
-- ===========================================================================
set local role anon;
select throws_ok('select public.export_my_data()', '42501', 'permission denied for function export_my_data', 'anon: export negato');
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok('select public.export_my_data()', 'P0001', 'not_authenticated', 'senza sessione: not_authenticated');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is((select array_agg(k order by k) from jsonb_object_keys(public.export_my_data()) k),
  array['devices', 'generated_at', 'loyalty', 'marketing_consent_log', 'notifications', 'orders', 'profile', 'scope'], 'export: chiavi esatte');
select is(public.export_my_data() ->> 'scope', 'app_clienti', 'export: scope app_clienti');
select is((select string_agg(e ->> 'kind' || '|' || coalesce(e ->> 'order_id', '-') || '|' || coalesce(e ->> 'campaign_id', '-') || '|' || coalesce(e ->> 'title', '-')
                             || '|' || (e ->> 'sent_at' is not null), ',' order by e ->> 'created_at')
             from jsonb_array_elements(public.export_my_data() -> 'notifications') e),
  'campaign_promotion|-|00000000-0000-0000-000c-000000000001|Menu della settimana|true,rider_near|' || test_h.o(1) || '|-|-|false,order_status|' || test_h.o(1) || '|-|-|false',
  'export: notifiche ricevute (app clienti), con ordine o campagna e titolo della campagna');
select is((select count(*)::int from jsonb_array_elements(public.export_my_data() -> 'notifications') e
             where (select array_agg(k order by k) from jsonb_object_keys(e) k) <> array['campaign_id', 'created_at', 'kind', 'order_id', 'sent_at', 'title']), 0,
  'export: ogni notifica con kind, created_at, sent_at, order_id, campaign_id, title (niente payload)');
select is(public.export_my_data()::text ~ '(Testo segreto|img\.invalid|hamburgeria://|attempts|last_error)', false,
  'export: nessun testo, immagine, link o dato tecnico delle notifiche');
select is(public.export_my_data() -> 'generated_at', to_jsonb(now()), 'export: generated_at = adesso');
select is(public.export_my_data() -> 'profile',
  jsonb_build_object('full_name', 'Mario Rossi', 'phone', '3331112222', 'email', 'c1@x.it', 'registered_at', '2026-01-02 10:00:00+00'::timestamptz),
  'export: profilo con data di registrazione da auth.users');
select is(public.export_my_data() -> 'orders', (select jsonb_agg(to_jsonb(m)) from public.my_orders(50) m),
  'export: tutti gli ordini nello stesso formato di my_orders');
select is(jsonb_array_length(public.export_my_data() -> 'orders'), 2, 'export: i 2 ordini di c1 (non quelli di c2, c3, staff)');
select is(public.export_my_data() -> 'loyalty',
  jsonb_build_object('balance', 110, 'movements', jsonb_build_array(
    jsonb_build_object('reason', 'order_earn', 'delta', 100, 'order_id', null, 'created_at', now() - interval '5 hours'),
    jsonb_build_object('reason', 'order_earn', 'delta', 10, 'order_id', test_h.o(1), 'created_at', now() - interval '1 hour'))),
  'export: saldo e movimenti, dal più vecchio');
select is((select string_agg((e ->> 'granted') || ':' || coalesce(e ->> 'policy_version', '-'), ',') from jsonb_array_elements(public.export_my_data() -> 'marketing_consent_log') e),
  test_h.log('00000000-0000-0000-0001-0000000000c1'), 'export: registro dei consensi completo, in ordine');
select is((select count(*)::int from jsonb_array_elements(public.export_my_data() -> 'marketing_consent_log') e
             where (select array_agg(k order by k) from jsonb_object_keys(e) k) <> array['created_at', 'granted', 'policy_version']), 0,
  'export: ogni riga del registro con granted, policy_version, created_at (niente token_id)');
select is(public.export_my_data() -> 'devices',
  jsonb_build_array(jsonb_build_object('platform', 'android', 'app', 'customer', 'marketing_consent', false, 'created_at', '2026-03-01 10:00:00+00'::timestamptz)),
  'export: dispositivi senza token');
select is(public.export_my_data()::text ~ '(tok-c1|000b-|Giulia|c2@x|3209998888|Bruno|000000a1|idempotency|last_alert|near_notified|rider_shift|0008-)', false,
  'export: nessun token o id di token, nessun dato di altri, nessun rider, nessuna colonna interna');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select is(public.export_my_data() -> 'profile' ->> 'full_name', 'Giulia Neri', 'c2: il proprio profilo');
select is(public.export_my_data()::text ~ '(Mario|c1@x|Roma|tok-)', false, 'c2: nessun dato di c1 né token');
select is(jsonb_array_length(public.export_my_data() -> 'notifications'), 1, 'c2: solo la propria notifica');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is((select jsonb_array_length(e -> 'orders') || '|' || (e -> 'loyalty' ->> 'balance') || '|' || (e ->> 'scope') || '|' || jsonb_array_length(e -> 'notifications')
             from public.export_my_data() e), '1|0|app_clienti|0',
  'staff: esporta i propri dati dell''app clienti (il proprio ordine, nessun punto, niente notifiche dello staff)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is(jsonb_array_length(public.export_my_data() -> 'orders'), 0, 'rider: nessun ordine proprio (le consegne non sono sue)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ff';
select throws_ok('select public.export_my_data()', 'P0001', 'not_authenticated', 'utente senza profilo: not_authenticated');

-- ===========================================================================
-- delete_my_account
-- ===========================================================================
set local role anon;
select throws_ok('select public.delete_my_account()', '42501', 'permission denied for function delete_my_account', 'anon: negato');
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok('select public.delete_my_account()', 'P0001', 'not_authenticated', 'senza sessione: not_authenticated');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ff';
select throws_ok('select public.delete_my_account()', 'P0001', 'not_authenticated', 'utente senza profilo: not_authenticated');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok('select public.delete_my_account()', 'P0001', 'forbidden', 'staff: forbidden (anche con un ordine aperto: forbidden prima di open_orders)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok('select public.delete_my_account()', 'P0001', 'forbidden', 'admin: forbidden (gli account del personale li gestisce l''admin)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok('select public.delete_my_account()', 'P0001', 'forbidden', 'rider: forbidden');
reset role;
select is((select count(*)::int from auth.users where id in ('00000000-0000-0000-0001-0000000000e1', '00000000-0000-0000-0001-0000000000ad', '00000000-0000-0000-0001-0000000000a1')), 3,
  'staff, admin e rider non cancellati');

-- un ordine aperto in ogni stato aperto -> open_orders, nulla cambia
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c3';
select throws_ok('select public.delete_my_account()', 'P0001', 'open_orders', 'c3 con un ordine nuovo -> open_orders');
select ok(test_h.status(4, 'accettato'), 'FIXTURE: accettato');
select throws_ok('select public.delete_my_account()', 'P0001', 'open_orders', 'c3 con un ordine accettato -> open_orders');
select ok(test_h.status(4, 'in_preparazione'), 'FIXTURE: in_preparazione');
select throws_ok('select public.delete_my_account()', 'P0001', 'open_orders', 'c3 con un ordine in_preparazione -> open_orders');
select ok(test_h.status(4, 'pronto'), 'FIXTURE: pronto');
select throws_ok('select public.delete_my_account()', 'P0001', 'open_orders', 'c3 con un ordine pronto -> open_orders');
select ok(test_h.status(4, 'in_consegna'), 'FIXTURE: in_consegna');
select throws_ok('select public.delete_my_account()', 'P0001', 'open_orders', 'c3 con un ordine in_consegna -> open_orders');
select ok(test_h.status(4, 'annullato'), 'FIXTURE: annullato');
savepoint sp_ann;
select lives_ok('select public.delete_my_account()', 'c3 con l''unico ordine annullato: eliminazione possibile');
rollback to savepoint sp_ann; -- annullata la prova: c3 torna com'era
select is(test_h.exists_user('00000000-0000-0000-0001-0000000000c3'), true, 'c3: account intatto');
reset role;
select is((select phone || '|' || user_id::text from public.orders where id = test_h.o(4)), '333 0000000|00000000-0000-0000-0001-0000000000c3', 'c3: ordine intatto');
set local role authenticated;
select ok(test_h.status(4, 'completato'), 'FIXTURE: ordine di c3 completato');
select lives_ok('select public.delete_my_account()', 'c3 con l''ordine completato: eliminazione riuscita');
select is(test_h.exists_user('00000000-0000-0000-0001-0000000000c3'), false, 'c3 cancellato da auth.users');

-- auth.users non cancellabile (su Supabase ospitato il proprietario potrebbe non avere DELETE):
-- simulato con un trigger che solleva 42501 -> account_deletion_unavailable, nulla cambia
reset role;
create function test_h.deny_delete() returns trigger language plpgsql as $$
begin raise exception using errcode = 'insufficient_privilege', message = 'permission denied for table users'; end $$;
create trigger test_deny_delete before delete on auth.users for each row execute function test_h.deny_delete();
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok('select public.delete_my_account()', 'P0001', 'account_deletion_unavailable', 'DELETE su auth.users negato (42501) -> account_deletion_unavailable');
reset role;
select is(test_h.exists_user('00000000-0000-0000-0001-0000000000c1')::text || '|' ||
          (select string_agg(coalesce(customer_name, 'null') || '/' || phone || '/' || coalesce(address, 'null'), ',' order by id) from public.orders where id in (test_h.o(1), test_h.o(2))),
  'true|Mario Rossi/333 1112222/Via Roma 1,Mario Rossi/333 1112222/null', 'dopo account_deletion_unavailable: account e ordini intatti (nessuna anonimizzazione a metà)');
drop trigger test_deny_delete on auth.users;
-- un errore diverso dal privilegio non viene mascherato
create function test_h.boom_delete() returns trigger language plpgsql as $$
begin raise exception using errcode = 'XX000', message = 'boom'; end $$;
create trigger test_boom_delete before delete on auth.users for each row execute function test_h.boom_delete();
set local role authenticated;
select throws_ok('select public.delete_my_account()', 'XX000', 'boom', 'altri errori della cancellazione: propagati così come sono');
reset role;
drop trigger test_boom_delete on auth.users;
-- l'anonimizzazione è ripetibile: due esecuzioni danno lo stesso risultato (decisions §20.1)
savepoint sp_anon;
select public.anonymize_customer_orders('00000000-0000-0000-0001-0000000000c1');
create temp table anon1 as select * from public.orders where user_id = '00000000-0000-0000-0001-0000000000c1' order by id;
select public.anonymize_customer_orders('00000000-0000-0000-0001-0000000000c1');
select is((select count(*)::int from (select * from public.orders where user_id = '00000000-0000-0000-0001-0000000000c1' except select * from anon1) d), 0,
  'anonimizzazione ripetuta: nessuna riga cambia la seconda volta');
select is((select count(*)::int from anon1 where customer_name is null and phone = '' and email is null and address is null and address_notes is null
             and note is null and dest_lat is null and dest_lng is null), 2, 'anonimizzazione: i 2 ordini di c1 senza dati personali');
select is((select string_agg(coalesce(customer_name, 'null'), ',') from public.orders where id = test_h.o(3)), 'Giulia Neri', 'anonimizzazione: solo gli ordini dell''utente indicato');
rollback to savepoint sp_anon;

-- c1: anonimizzazione e cascate (ritentata dopo il guasto)
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select lives_ok('select public.delete_my_account()', 'c1 elimina l''account (ordini conclusi)');
reset role;
select is(test_h.exists_user('00000000-0000-0000-0001-0000000000c1'), false, 'c1: riga di auth.users cancellata');
select is((select count(*)::int from public.profiles where id = '00000000-0000-0000-0001-0000000000c1'), 0, 'c1: profilo cancellato');
select is((select count(*)::int from public.push_tokens where user_id = '00000000-0000-0000-0001-0000000000c1' or token = 'tok-c1'), 0, 'c1: token cancellati');
select is((select count(*)::int from public.loyalty_ledger where user_id = '00000000-0000-0000-0001-0000000000c1'), 0, 'c1: registro punti cancellato');
select is((select count(*)::int from public.loyalty_ledger where order_id = test_h.o(1)), 0, 'c1: nessun movimento rimasto sull''ordine');
select is((select count(*)::int from public.consent_log where user_id = '00000000-0000-0000-0001-0000000000c1'), 0, 'c1: registro dei consensi cancellato');
select is((select count(*)::int from public.notifications_outbox where user_id = '00000000-0000-0000-0001-0000000000c1'
             or payload ->> 'order_id' = test_h.o(1)::text), 0, 'c1: coda delle notifiche cancellata');
select is((select string_agg(row(user_id, customer_name, phone, email, address, address_notes, note, dest_lat, dest_lng)::text, ',' order by id)
             from public.orders where id in (test_h.o(1), test_h.o(2))),
  '(,,"",,,,,,),(,,"",,,,,,)', 'ordini di c1: user_id, nome, telefono (vuoto), email, indirizzo, note indirizzo, nota, coordinate tolti');
select is((select string_agg(row(type, status, subtotal, delivery_fee, total, rider_id, rider_shift_id, paid_with,
                                 delivered_at = now() - interval '120 minutes', created_at = now() - interval '3 hours', location_id)::text, ',')
             from public.orders where id = test_h.o(1)),
  row('delivery'::public.order_type, 'completato'::public.order_status, 10.50::numeric(8,2), 2.00::numeric(8,2), 12.50::numeric(8,2),
      '00000000-0000-0000-0001-0000000000a1'::uuid, '00000000-0000-0000-0008-000000000001'::uuid, 'cash', true, true,
      '00000000-0000-0000-0002-000000000001'::uuid)::text,
  'ordine 1: tipo, stato, importi, rider, turno, pagamento, orari e sede intatti');
select is((select string_agg(product_name || 'x' || quantity || '@' || unit_price || removed_ingredients::text, ',' order by position) from public.order_items where order_id = test_h.o(1)),
  'Classic Burgerx1@8.00["cipolla"],Coca-Colax1@2.50[]', 'righe dell''ordine intatte');
select is((select count(*)::int from public.rider_events where order_id = test_h.o(1)), 2, 'eventi del rider intatti');
-- gli altri non sono toccati
select is((select row(user_id, customer_name, phone, email, address, address_notes, note, dest_lat, dest_lng)::text from public.orders where id = test_h.o(3)),
  '(00000000-0000-0000-0001-0000000000c2,"Giulia Neri","320 9998888",c2@x.it,"Via Lecce 9","Int. 2",Citofono,40.31,18.13)', 'ordine di c2 intatto');
select is((select count(*)::int from public.push_tokens where user_id = '00000000-0000-0000-0001-0000000000c2')
       || '|' || (select count(*) from public.loyalty_ledger where user_id = '00000000-0000-0000-0001-0000000000c2')
       || '|' || (select count(*) from public.notifications_outbox where user_id = '00000000-0000-0000-0001-0000000000c2')
       || '|' || (select count(*) from public.profiles where id = '00000000-0000-0000-0001-0000000000c2'), '1|1|1|1', 'c2: token, punti, coda e profilo intatti');
-- il report del turno del rider resta calcolabile, senza nome né indirizzo
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is((select string_agg(coalesce(customer_name, 'null') || '|' || coalesce(address, 'null') || '|' || duration_seconds || '|' || total || '|' || paid_with, ',')
             from public.shift_report_rows('00000000-0000-0000-0008-000000000001')),
  'null|null|1800|12.50|cash', 'report di turno: riga dell''ordine anonimizzato con nome e indirizzo null');
select is((select (s ->> 'deliveries') || '|' || (s ->> 'cash_total') || '|' || (s ->> 'avg_duration_seconds') from public.shift_report_summary('00000000-0000-0000-0008-000000000001') s),
  '1|12.50|1800', 'report di turno: riepilogo invariato');
-- dopo l'eliminazione la vecchia sessione non può più fare nulla
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok('select public.delete_my_account()', 'P0001', 'not_authenticated', 'seconda chiamata con la sessione dell''account cancellato: not_authenticated');
select is((select count(*)::int from public.my_orders()), 0, 'la vecchia sessione non vede più gli ordini anonimizzati');
select throws_ok('select public.export_my_data()', 'P0001', 'not_authenticated', 'export della vecchia sessione: not_authenticated (profilo cancellato)');

select * from finish();
rollback;
