begin;
create extension if not exists pgtap;
select plan(61);

-- ===========================================================================
-- 0018: impostazioni lette da un'unica funzione app_setting(name) (prima app.settings.<name>,
-- poi Vault come ripiego), messaggio images_not_configured, close_rider_shift(p_shift_id).
-- Vault è simulato con uno schema vault e una tabella decrypted_secrets (name, decrypted_secret),
-- come su Supabase; all'inizio lo schema non c'è (ripiego assente = nessun errore).
-- Prefissi UUID: 0001 utenti, 0002 sedi, 0005 turni, 0009 chiavi.
-- ===========================================================================
insert into public.locations (id, name, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes) values
  ('00000000-0000-0000-0002-000000000001', 'Lequile', '{}', true, true, 2.00, 30),
  ('00000000-0000-0000-0002-000000000002', 'Lecce',   '{}', true, true, 1.00, 30);
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0001-0000000000c1', 'c1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a1', 'r1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a3', 'r3@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000e1', 'e1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000e2', 'e2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000ad', 'ad@x.it', '{}');
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000a1';
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000002' where id = '00000000-0000-0000-0001-0000000000a3';
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000e1';
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000002' where id = '00000000-0000-0000-0001-0000000000e2';
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0001-0000000000ad';

-- ===========================================================================
-- Catalogo
-- ===========================================================================
select ok((select prosecdef and 'search_path=""' = any(proconfig) and provolatile = 's' from pg_proc where oid = 'public.app_setting(text)'::regprocedure),
  'app_setting: security definer, stable, search_path vuoto');
select is((select proacl::text from pg_proc where oid = 'public.app_setting(text)'::regprocedure), '{postgres=X/postgres}',
  'app_setting: nessun EXECUTE a PUBLIC, anon, authenticated, service_role');
select is(pg_get_function_result('public.app_setting(text)'::regprocedure), 'text', 'app_setting restituisce text');
select is((select string_agg(p.proname, ',' order by p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.prosrc like '%app.settings.%' and p.proname <> 'app_setting'), null,
  'nessun''altra funzione di public legge app.settings.* direttamente');
select is((select string_agg(p.proname, ',' order by p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.prosrc like '%app_setting(%' and p.proname <> 'app_setting'),
  'campaign_image_url_ok,campaigns_validate,log_marketing_consent,request_push_drain,set_marketing_consent,shift_auto_close_hours,unclaimed_reminder_seconds,unseen_reminder_minutes,unseen_reminder_seconds',
  'le funzioni che leggono impostazioni passano da app_setting');
-- attributi invariati delle funzioni ridefinite
select ok((select not prosecdef and 'search_path=""' = any(proconfig) and provolatile = 's' from pg_proc where oid = 'public.campaign_image_url_ok(text)'::regprocedure),
  'campaign_image_url_ok: invariata (invoker, stable, search_path vuoto)');
select is((select coalesce(proacl::text, '') from pg_proc where oid = f::regprocedure), e,
  f || ': privilegi invariati')
  from (values ('public.campaign_image_url_ok(text)', '{postgres=X/postgres}'),
               ('public.log_marketing_consent()', '{postgres=X/postgres}'),
               ('public.campaigns_validate()', '{postgres=X/postgres}'),
               ('public.request_push_drain(text)', '{postgres=X/postgres}'),
               ('public.unseen_reminder_minutes()', '{postgres=X/postgres,service_role=X/postgres}')) v(f, e);
select ok((select prosecdef and 'search_path=""' = any(proconfig) from pg_proc where oid = f::regprocedure), f || ': security definer, search_path vuoto')
  from unnest(array['public.log_marketing_consent()', 'public.campaigns_validate()', 'public.request_push_drain(text)', 'public.unseen_reminder_minutes()']) f;
select ok((select prosecdef and 'search_path=""' = any(proconfig) and provolatile = 'v' from pg_proc where oid = 'public.close_rider_shift(uuid)'::regprocedure),
  'close_rider_shift: security definer, volatile, search_path vuoto');
select is((select proacl::text from pg_proc where oid = 'public.close_rider_shift(uuid)'::regprocedure), '{postgres=X/postgres,authenticated=X/postgres}',
  'close_rider_shift: EXECUTE solo a authenticated');
select is(pg_get_function_result('public.close_rider_shift(uuid)'::regprocedure), 'void', 'close_rider_shift restituisce void');

-- ===========================================================================
-- app_setting: impostazione, poi Vault
-- ===========================================================================
select is(public.app_setting('promo_images_base_url'), null, 'né impostazione né Vault: null, nessun errore');
set local app.settings.promo_images_base_url = '  https://a.example/promo/  ';
select is(public.app_setting('promo_images_base_url'), 'https://a.example/promo/', 'impostazione letta e ripulita dagli spazi');
set local app.settings.promo_images_base_url = '   ';
select is(public.app_setting('promo_images_base_url'), null, 'impostazione di soli spazi: null');
select is(public.app_setting(n), null, 'nome non valido ' || coalesce(quote_literal(n), 'null') || ': null')
  from unnest(array[null, '', 'Promo', 'a.b', 'x;y', repeat('a', 64)]) n;

create schema vault;
create table vault.decrypted_secrets (name text, decrypted_secret text);
insert into vault.decrypted_secrets values
  ('promo_images_base_url', ' https://v.example/promo/ '),
  ('marketing_policy_version', '2026-12'),
  ('unseen_reminder_minutes', '7'),
  ('functions_url', 'https://vault.supabase.co/functions/v1'),
  ('webhook_secret', 'segreto-vault'),
  ('vuota', '  '),
  ('Webhook_Secret', 'nome-non-ammesso');
select is(public.app_setting('promo_images_base_url'), 'https://v.example/promo/', 'impostazione vuota: ripiego su Vault (ripulito)');
set local app.settings.promo_images_base_url = 'https://a.example/promo/';
select is(public.app_setting('promo_images_base_url'), 'https://a.example/promo/', 'impostazione presente: vince sull''eventuale Vault');
select is(public.app_setting('vuota'), null, 'segreto Vault di soli spazi: null');
select is(public.app_setting('Webhook_Secret'), null, 'nome non ammesso: null anche se esiste un segreto Vault con quel nome');
select is(public.app_setting('assente'), null, 'nome assente sia nelle impostazioni sia in Vault: null');

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok($$select public.app_setting('webhook_secret')$$, '42501', 'permission denied for function app_setting', 'authenticated (anche admin): nessun accesso diretto');
reset role;
set local role anon;
select throws_ok($$select public.app_setting('webhook_secret')$$, '42501', 'permission denied for function app_setting', 'anon: nessun accesso diretto');
reset role;

-- ===========================================================================
-- Funzioni che usano app_setting, con i valori solo in Vault
-- ===========================================================================
set local app.settings.promo_images_base_url = '';
select is(public.campaign_image_url_ok('https://v.example/promo/campaigns/a.png'), true, 'immagine sotto la base di Vault: valida');
select is(public.campaign_image_url_ok('https://a.example/promo/campaigns/a.png'), false, 'immagine fuori dalla base di Vault: non valida');
select is(public.unseen_reminder_minutes(), 7, 'soglia dei rinvii da Vault');
set local app.settings.unseen_reminder_minutes = '9';
select is(public.unseen_reminder_minutes(), 9, 'soglia dei rinvii: l''impostazione vince su Vault');

create schema test_h;
create table test_h.calls (n serial, url text, headers jsonb);
create schema net;
create function net.http_post(url text, body jsonb default '{}', params jsonb default '{}', headers jsonb default '{}', timeout_milliseconds int default 5000)
returns bigint language sql as $$ insert into test_h.calls (url, headers) values (url, headers) returning n::bigint $$;
select is(public.request_push_drain('test'), true, 'request_push_drain con URL e segreto solo in Vault: chiamata');
select is((select url || '|' || (headers ->> 'x-webhook-secret') from test_h.calls order by n desc limit 1),
  'https://vault.supabase.co/functions/v1/send-push|segreto-vault', 'request_push_drain: URL e segreto da Vault');

-- consenso: versione dell'informativa da Vault
insert into public.push_tokens (user_id, token, platform, app, marketing_consent)
  values ('00000000-0000-0000-0001-0000000000c1', 'tok-c1', 'android', 'customer', true);
select is((select policy_version from public.consent_log where user_id = '00000000-0000-0000-0001-0000000000c1' order by created_at desc limit 1),
  '2026-12', 'log_marketing_consent: versione dell''informativa da Vault');
set local app.settings.marketing_policy_version = '2027-01';
update public.push_tokens set marketing_consent = false where token = 'tok-c1';
select is((select policy_version from public.consent_log where user_id = '00000000-0000-0000-0001-0000000000c1' and not granted),
  '2027-01', 'log_marketing_consent: l''impostazione vince su Vault');

-- ===========================================================================
-- campaigns_validate: images_not_configured se manca la base, invalid_image_url altrimenti
-- ===========================================================================
delete from vault.decrypted_secrets where name = 'promo_images_base_url';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok($$insert into public.campaigns (kind, title, body, image_url) values ('promotion', 'T', 'B', 'https://v.example/promo/campaigns/a.png')$$,
  'P0001', 'images_not_configured', 'senza base delle immagini (né impostazione né Vault): images_not_configured');
reset role;
insert into vault.decrypted_secrets values ('promo_images_base_url', 'https://v.example/promo/');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok($$insert into public.campaigns (kind, title, body, image_url) values ('promotion', 'T', 'B', 'https://altro.example/x.png')$$,
  'P0001', 'invalid_image_url', 'base configurata (Vault) ma immagine fuori: invalid_image_url');
select lives_ok($$insert into public.campaigns (kind, title, body, image_url) values ('promotion', 'T', 'B', 'https://v.example/promo/campaigns/a.png')$$,
  'base da Vault: immagine accettata');
select lives_ok($$insert into public.campaigns (kind, title, body) values ('promotion', 'T2', 'B')$$, 'senza immagine: sempre accettata');
reset role;

-- ===========================================================================
-- close_rider_shift(p_shift_id): chiude ESATTAMENTE il turno visto
-- ===========================================================================
insert into public.rider_shifts (id, rider_id, location_id, started_at, ended_at) values
  ('00000000-0000-0000-0005-000000000001', '00000000-0000-0000-0001-0000000000a1', '00000000-0000-0000-0002-000000000001', now() - interval '3 hours', now() - interval '2 hours'),
  ('00000000-0000-0000-0005-000000000002', '00000000-0000-0000-0001-0000000000a1', '00000000-0000-0000-0002-000000000001', now() - interval '1 hour', null),
  ('00000000-0000-0000-0005-000000000003', '00000000-0000-0000-0001-0000000000a3', '00000000-0000-0000-0002-000000000002', now() - interval '1 hour', null);

set local role anon;
select throws_ok($$select public.close_rider_shift('00000000-0000-0000-0005-000000000002')$$, '42501', 'permission denied for function close_rider_shift', 'anon: negato');
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok($$select public.close_rider_shift('00000000-0000-0000-0005-000000000002')$$, 'P0001', 'not_authenticated', 'senza sessione: not_authenticated');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok($$select public.close_rider_shift('00000000-0000-0000-0005-000000000002')$$, 'P0001', 'forbidden', 'cliente: forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok($$select public.close_rider_shift('00000000-0000-0000-0005-000000000002')$$, 'P0001', 'forbidden', 'rider (anche sul proprio turno): forbidden, usa end_shift');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select throws_ok($$select public.close_rider_shift('00000000-0000-0000-0005-000000000002')$$, 'P0001', 'forbidden', 'staff di un''altra sede: forbidden');
select throws_ok($$select public.close_rider_shift('00000000-0000-0000-0005-00000000ffff')$$, 'P0001', 'shift_not_found', 'turno inesistente: shift_not_found');
select throws_ok($$select public.close_rider_shift(null)$$, 'P0001', 'shift_not_found', 'turno null: shift_not_found');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok($$select public.close_rider_shift('00000000-0000-0000-0005-000000000001')$$, 'P0001', 'no_open_shift',
  'turno già chiuso (anche se il rider ne ha aperto un altro): no_open_shift, il turno nuovo non si tocca');
select is((select ended_at is null from public.rider_shifts where id = '00000000-0000-0000-0005-000000000002'), true, 'il turno nuovo resta aperto');

-- consegna in corso nel turno: delivery_in_progress
reset role;
insert into public.orders (idempotency_key, location_id, type, time_mode, subtotal, delivery_fee, total, phone, address, status, rider_id, rider_shift_id, rider_claimed_at)
values ('00000000-0000-0000-0009-000000000001', '00000000-0000-0000-0002-000000000001', 'delivery', 'asap', 5, 2, 7, '333', 'Via Roma 1', 'in_consegna',
        '00000000-0000-0000-0001-0000000000a1', '00000000-0000-0000-0005-000000000002', now());
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok($$select public.close_rider_shift('00000000-0000-0000-0005-000000000002')$$, 'P0001', 'delivery_in_progress', 'consegna in corso nel turno: delivery_in_progress');
reset role;
update public.orders set status = 'completato', delivered_at = now() where idempotency_key = '00000000-0000-0000-0009-000000000001';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok($$select public.close_rider_shift('00000000-0000-0000-0005-000000000002')$$, 'staff della sede: chiude il turno');
select is((select ended_at is not null from public.rider_shifts where id = '00000000-0000-0000-0005-000000000002'), true, 'turno chiuso');
reset role;
select is((select ended_at is null from public.rider_shifts where id = '00000000-0000-0000-0005-000000000003'), true, 'il turno dell''altra sede resta aperto');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok($$select public.close_rider_shift('00000000-0000-0000-0005-000000000003')$$, 'admin: chiude un turno di qualsiasi sede');
select is((select ended_at is not null from public.rider_shifts where id = '00000000-0000-0000-0005-000000000003'), true, 'turno di Lecce chiuso dall''admin');
reset role;

select * from finish();
rollback;
