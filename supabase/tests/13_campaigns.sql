begin;
create extension if not exists pgtap;
select plan(384);

-- ===========================================================================
-- Promozioni e avvisi ai clienti (0015): campaigns, consent_log, anteprima, invio con limite
-- morbido di una promozione al giorno, segmenti, consenso, lotti, invio programmato, bucket
-- promo-images, validazione di immagine e collegamento diretto.
-- Fixture (superutente). Prefissi UUID: 0001 utenti, 0002 sedi, 0003 prodotti, 0007 categorie,
-- 0009 chiavi di idempotenza.
-- Clienti: c1 (token con consenso), c2 (token senza consenso, ordine a Lecce), c3 (due token: uno
-- senza e uno con consenso), c4 (nessun token: usato per il registro dei consensi), c5 (token con
-- consenso, ordine a Lecce). e1 staff Lequile (solo token staff), r1 rider (solo token rider),
-- ad admin (nessun token).
-- Destinatari attesi (calcolati a mano):
--   promozione, "tutti"            -> c1, c3, c5 (solo chi ha almeno un token cliente con consenso)
--   avviso, "tutti"                -> c1, c2, c3, c5 (ogni utente con un token dell'app clienti)
--   avviso, "consenso"             -> c1, c3, c5
--   avviso, "tutti" + Lecce        -> c2, c5 (hanno ordinato a Lecce)
--   promozione, "tutti" + Lecce    -> c5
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
  ('00000000-0000-0000-0001-0000000000c1', 'c1@x.it', '{"full_name":"Mario Rossi","phone":"3331112222"}'),
  ('00000000-0000-0000-0001-0000000000c2', 'c2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000c3', 'c3@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000c4', 'c4@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000c5', 'c5@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000e1', 'e1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a1', 'r1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000ad', 'ad@x.it', '{}');
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000e1';
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000a1';
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0001-0000000000ad';
insert into public.push_tokens (user_id, token, platform, app, marketing_consent) values
  ('00000000-0000-0000-0001-0000000000c1', 'tok-c1', 'android', 'customer', true),
  ('00000000-0000-0000-0001-0000000000c2', 'tok-c2', 'ios', 'customer', false),
  ('00000000-0000-0000-0001-0000000000c3', 'tok-c3a', 'android', 'customer', false),
  ('00000000-0000-0000-0001-0000000000c3', 'tok-c3b', 'ios', 'customer', true),
  ('00000000-0000-0000-0001-0000000000c5', 'tok-c5', 'android', 'customer', true),
  ('00000000-0000-0000-0001-0000000000e1', 'tok-e1', 'android', 'staff', true),
  ('00000000-0000-0000-0001-0000000000a1', 'tok-r1', 'android', 'rider', true);

-- ---------------------------------------------------------------------------
-- Helper di test (schema della transazione, annullato col rollback)
-- ---------------------------------------------------------------------------
create schema test_h;
grant usage on schema test_h to authenticated, anon;
create function test_h.cid(p_title text) returns uuid language sql stable security definer as
$$ select id from public.campaigns where title = p_title $$;
-- campagna come 'stato|destinatari|saltati|limite superato|forzata'
create function test_h.camp(p_title text) returns text language sql stable security definer as $$
  select status || '|' || recipients_count || '|' || skipped_recent || '|' || limit_overridden || '|' || force_send
    from public.campaigns where title = p_title
$$;
-- destinatari accodati di una campagna (ultime 2 cifre dell'utente, ordinati)
create function test_h.rcp(p_title text) returns text language sql stable security definer as $$
  select coalesce(string_agg(right(q.user_id::text, 2), ',' order by q.user_id), '')
    from public.notifications_outbox q where q.payload ->> 'campaign_id' = test_h.cid(p_title)::text
$$;
create function test_h.nq() returns bigint language sql stable security definer as
$$ select count(*) from public.notifications_outbox where kind like 'campaign_%' $$;
create function test_h.nrows(p_sql text) returns bigint language plpgsql as $$
declare n bigint;
begin
  execute p_sql;
  get diagnostics n = row_count;
  return n;
end $$;
-- messaggio e DETAIL dell'errore di p_sql ('no error' se non fallisce)
create function test_h.err(p_sql text) returns text language plpgsql as $$
declare m text; d text;
begin
  execute p_sql;
  return 'no error';
exception when others then
  get stacked diagnostics m = message_text, d = pg_exception_detail;
  return m || '|' || coalesce(d, '');
end $$;
-- FIXTURE: le righe di una campagna risalgono a p_hours ore fa
create function test_h.age(p_title text, p_hours numeric) returns void language sql security definer as $$
  update public.notifications_outbox set created_at = now() - make_interval(secs => p_hours * 3600)
   where payload ->> 'campaign_id' = test_h.cid(p_title)::text
$$;
create function test_h.consents(p_user text) returns text language sql stable security definer as $$
  select coalesce(string_agg(kind || ':' || granted || ':' || coalesce(policy_version, '-') || ':' || coalesce(t.token, '-'), ',' order by l.created_at, l.id), '')
    from public.consent_log l left join public.push_tokens t on t.id = l.token_id
   where right(l.user_id::text, 2) = p_user
$$;
create function test_h.ncons(p_user text default null) returns bigint language sql stable security definer as
$$ select count(*) from public.consent_log where p_user is null or right(user_id::text, 2) = p_user $$;
grant execute on all functions in schema test_h to authenticated, anon;

-- ordini a Lecce per il segmento con sede (c2 e c5)
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select lives_ok($$select public.place_order(p_idempotency_key => '00000000-0000-0000-0009-000000000002', p_location_id => '00000000-0000-0000-0002-000000000002',
  p_type => 'pickup', p_time_mode => 'asap', p_requested_time => null, p_phone => '333 1234567', p_email => null, p_address => null, p_note => null,
  p_items => '[{"product_id":"00000000-0000-0000-0003-000000000001","quantity":1}]'::jsonb)$$, 'c2 ordina a Lecce');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c5';
select lives_ok($$select public.place_order(p_idempotency_key => '00000000-0000-0000-0009-000000000005', p_location_id => '00000000-0000-0000-0002-000000000002',
  p_type => 'pickup', p_time_mode => 'asap', p_requested_time => null, p_phone => '333 1234567', p_email => null, p_address => null, p_note => null,
  p_items => '[{"product_id":"00000000-0000-0000-0003-000000000001","quantity":1}]'::jsonb)$$, 'c5 ordina a Lecce');
reset role;

-- ===========================================================================
-- Catalogo
-- ===========================================================================
select has_table('public', 'campaigns', 'tabella campaigns');
select columns_are('public', 'campaigns',
  array['id', 'kind', 'title', 'body', 'image_url', 'deep_link', 'segment', 'scheduled_at', 'status', 'created_by', 'created_at',
        'send_started_at', 'sent_at', 'recipients_count', 'skipped_recent', 'limit_overridden', 'force_send', 'cursor_user_id'],
  'campaigns: colonne esatte');
select col_type_is('public', 'campaigns', c, t, 'campaigns.' || c || ' è ' || t)
  from (values ('id', 'uuid'), ('kind', 'text'), ('title', 'text'), ('body', 'text'), ('image_url', 'text'), ('deep_link', 'text'),
               ('segment', 'jsonb'), ('scheduled_at', 'timestamp with time zone'), ('status', 'text'), ('created_by', 'uuid'),
               ('recipients_count', 'integer'), ('skipped_recent', 'integer'), ('limit_overridden', 'boolean'), ('force_send', 'boolean'),
               ('cursor_user_id', 'uuid')) v(c, t);
select col_not_null('public', 'campaigns', c, 'campaigns.' || c || ' not null')
  from unnest(array['kind', 'title', 'body', 'segment', 'status', 'created_at', 'recipients_count', 'skipped_recent', 'limit_overridden', 'force_send']) c;
select fk_ok('public', 'campaigns', 'created_by', 'auth', 'users', 'id', 'campaigns.created_by -> auth.users');
select is((select confdeltype::text from pg_constraint where conrelid = 'public.campaigns'::regclass and contype = 'f'), 'n', 'campaigns.created_by: on delete set null');
select has_table('public', 'consent_log', 'tabella consent_log');
select columns_are('public', 'consent_log', array['id', 'user_id', 'kind', 'granted', 'policy_version', 'token_id', 'created_at'], 'consent_log: colonne esatte');
select col_not_null('public', 'consent_log', c, 'consent_log.' || c || ' not null') from unnest(array['user_id', 'kind', 'granted', 'created_at']) c;
select fk_ok('public', 'consent_log', 'user_id', 'auth', 'users', 'id', 'consent_log.user_id -> auth.users');
select is((select relrowsecurity from pg_class where oid = ('public.' || t)::regclass), true, 'RLS abilitata su ' || t)
  from unnest(array['campaigns', 'consent_log']) t;

-- privilegi: authenticated legge, scrive per colonna e cancella campaigns (le policy limitano all'admin
-- in bozza); consent_log solo lettura; anon e service_role nulla
select ok(has_table_privilege('authenticated', 'public.campaigns', 'select,delete')
      and not has_table_privilege('authenticated', 'public.campaigns', 'insert')
      and not has_table_privilege('authenticated', 'public.campaigns', 'update')
      and not has_table_privilege('authenticated', 'public.campaigns', 'truncate,references,trigger'),
  'authenticated: SELECT e DELETE su campaigns, nessun INSERT/UPDATE di tabella');
select is(has_column_privilege('authenticated', 'public.campaigns', c, p),
          c in ('kind', 'title', 'body', 'image_url', 'deep_link', 'segment', 'scheduled_at'),
          'authenticated ' || p || ' di colonna ' || c || ': ' || (c in ('kind', 'title', 'body', 'image_url', 'deep_link', 'segment', 'scheduled_at'))::text)
  from unnest(array['id', 'kind', 'title', 'body', 'image_url', 'deep_link', 'segment', 'scheduled_at', 'status', 'created_by', 'created_at',
                    'send_started_at', 'sent_at', 'recipients_count', 'skipped_recent', 'limit_overridden', 'force_send', 'cursor_user_id']) c,
       unnest(array['insert', 'update']) p;
select ok(has_table_privilege('authenticated', 'public.consent_log', 'select')
      and not has_table_privilege('authenticated', 'public.consent_log', 'insert,update,delete,truncate,references,trigger')
      and not has_any_column_privilege('authenticated', 'public.consent_log', 'insert,update'),
  'authenticated: solo SELECT su consent_log');
select ok(not has_table_privilege(r, 'public.' || t, 'select,insert,update,delete,truncate,references,trigger')
      and not has_any_column_privilege(r, 'public.' || t, 'select,insert,update,references'),
  r || ': nessun privilegio su ' || t)
  from unnest(array['anon', 'service_role']) r, unnest(array['campaigns', 'consent_log']) t;
select is((select array_agg(policyname::text || ':' || cmd || ':' || array_to_string(roles, ',') order by policyname) from pg_policies where schemaname = 'public' and tablename = 'campaigns'),
  array['campaigns_admin_delete:DELETE:authenticated', 'campaigns_admin_insert:INSERT:authenticated', 'campaigns_admin_select:SELECT:authenticated',
        'campaigns_admin_update:UPDATE:authenticated'], 'campaigns: policy admin (select, insert, update, delete), solo authenticated');
select is((select array_agg(policyname::text || ':' || cmd order by policyname) from pg_policies where schemaname = 'public' and tablename = 'consent_log'),
  array['consent_log_select:SELECT'], 'consent_log: una sola policy, di lettura');

-- funzioni
select ok((select prosecdef and 'search_path=""' = any(proconfig) from pg_proc where oid = f::regprocedure), f || ': security definer e search_path vuoto')
  from unnest(array['public.preview_campaign(uuid)', 'public.send_campaign(uuid,boolean)', 'public.cancel_campaign(uuid)',
                    'public.enqueue_campaign_batch(uuid,integer)', 'public.run_campaign_batches(integer)', 'public.campaign_recipients(text,jsonb)',
                    'public.campaigns_validate()', 'public.log_marketing_consent()', 'public.setup_promo_images_storage()']) f;
select ok((select 'search_path=""' = any(proconfig) from pg_proc where oid = f::regprocedure), f || ': search_path vuoto')
  from unnest(array['public.campaign_image_url_ok(text)', 'public.campaign_deep_link_ok(text)', 'public.campaign_segment_ok(jsonb)']) f;
select is((select proacl::text from pg_proc where oid = f::regprocedure), '{postgres=X/postgres,authenticated=X/postgres}', f || ': EXECUTE solo a authenticated')
  from unnest(array['public.preview_campaign(uuid)', 'public.send_campaign(uuid,boolean)', 'public.cancel_campaign(uuid)']) f;
select is((select proacl::text from pg_proc where oid = f::regprocedure), '{postgres=X/postgres}', f || ': interna, nessun client la esegue')
  from unnest(array['public.enqueue_campaign_batch(uuid,integer)', 'public.run_campaign_batches(integer)', 'public.campaign_recipients(text,jsonb)',
                    'public.campaign_audience(public.campaigns)', 'public.campaigns_validate()', 'public.log_marketing_consent()', 'public.setup_promo_images_storage()',
                    'public.campaign_image_url_ok(text)', 'public.campaign_deep_link_ok(text)', 'public.campaign_segment_ok(jsonb)']) f;
select is((select pronargdefaults::int from pg_proc where oid = 'public.send_campaign(uuid,boolean)'::regprocedure), 1, 'send_campaign: p_force con default');
select is((select pg_get_function_identity_arguments('public.send_campaign(uuid,boolean)'::regprocedure)), 'p_campaign_id uuid, p_force boolean', 'send_campaign: firma');
select is((select prorettype::regtype::text from pg_proc where oid = f::regprocedure), 'jsonb', f || ' restituisce jsonb')
  from unnest(array['public.preview_campaign(uuid)', 'public.send_campaign(uuid,boolean)']) f;
select ok((select prosrc ~* 'from\s+public\.campaigns\s+c\s+where\s+c\.id\s*=\s*p_campaign_id\s+for\s+update' from pg_proc where oid = f::regprocedure),
  f || ': blocca la riga della campagna (FOR UPDATE)')
  from unnest(array['public.send_campaign(uuid,boolean)', 'public.cancel_campaign(uuid)', 'public.enqueue_campaign_batch(uuid,integer)']) f;
select ok((select prosrc ~* 'if\s+cmp\.kind\s*=\s*''promotion''\s+then\s+(--[^\n]*\n\s*)*perform\s+pg_advisory_xact_lock\(hashtext\(''campaign_promotion_enqueue''\)\)' from pg_proc where oid = f::regprocedure),
  f || ': promozioni serializzate con il lock consultivo di transazione (I1)')
  from unnest(array['public.send_campaign(uuid,boolean)', 'public.enqueue_campaign_batch(uuid,integer)']) f;
select ok((select prosrc ~* 'for\s+update\s+skip\s+locked' from pg_proc where oid = 'public.run_campaign_batches(integer)'::regprocedure),
  'run_campaign_batches: FOR UPDATE SKIP LOCKED (due cron non elaborano la stessa campagna)');
select is((select string_agg(tgname || ':' || (pg_get_triggerdef(t.oid) ~ v.e and t.tgfoid = v.f::regprocedure)::text, ',' order by tgname) from pg_trigger t
            join (values ('campaigns_validate', 'BEFORE INSERT OR UPDATE ON public.campaigns FOR EACH ROW EXECUTE', 'public.campaigns_validate()'),
                         ('push_tokens_consent_log', 'AFTER INSERT OR UPDATE OF marketing_consent, user_id ON public.push_tokens FOR EACH ROW EXECUTE', 'public.log_marketing_consent()')) v(n, e, f)
              on v.n = t.tgname where not tgisinternal and tgrelid in ('public.campaigns'::regclass, 'public.push_tokens'::regclass)),
  'campaigns_validate:true,push_tokens_consent_log:true', 'trigger campaigns_validate (before, per riga) e push_tokens_consent_log (after insert/update del consenso)');
-- ===========================================================================
-- Validazione: immagine, collegamento diretto, segmento, testo
-- ===========================================================================
-- M1: l'URL del bucket è obbligatorio (senza, nessuna immagine è accettata)
set local app.settings.promo_images_base_url = '';
select is(public.campaign_image_url_ok('https://abc.supabase.co/storage/v1/object/public/promo-images/a.png'), false, 'immagine: impostazione vuota = immagini respinte');
reset app.settings.promo_images_base_url;
select is(public.campaign_image_url_ok('https://abc.supabase.co/storage/v1/object/public/promo-images/a.png'), false, 'immagine: impostazione assente = immagini respinte');
select is(public.campaign_image_url_ok('https://evil.example/storage/v1/object/public/promo-images/a.png'), false, 'immagine: senza impostazione un host qualunque è respinto');
set local app.settings.promo_images_base_url = 'http://abc.supabase.co/storage/v1/object/public/promo-images/';
select is(public.campaign_image_url_ok('http://abc.supabase.co/storage/v1/object/public/promo-images/a.png'), false, 'immagine: base non https = immagini respinte');
set local app.settings.promo_images_base_url = 'https://abc.supabase.co/storage/v1/object/public/promo-images/';
select is(public.campaign_image_url_ok(u), e, 'immagine (bucket configurato) ' || coalesce(u, 'NULL') || ' -> ' || e)
  from (values
    ('https://abc.supabase.co/storage/v1/object/public/promo-images/2026/burger_1.jpg', true),
    ('https://abc.supabase.co:443/storage/v1/object/public/promo-images/a.png', false),
    ('https://evil.example/storage/v1/object/public/promo-images/a.png', false),
    ('http://abc.supabase.co/storage/v1/object/public/promo-images/a.png', false),
    ('https://evil.example/a.png', false),
    ('https://abc.supabase.co/storage/v1/object/public/altro-bucket/a.png', false),
    ('https://abc.supabase.co/storage/v1/object/public/promo-images/', false),
    ('https://abc.supabase.co/storage/v1/object/public/promo-images/../segreto.png', false),
    ('https://abc.supabase.co/storage/v1/object/public/promo-images/a..png', false),
    ('https://abc.supabase.co/storage/v1/object/public/promo-images/a.png?x=1', false),
    ('https://abc.supabase.co/storage/v1/object/public/promo-images/a.png#x', false),
    ('https://abc.supabase.co/storage/v1/object/public/promo-images//a.png', false),
    ('https://abc.supabase.co/storage/v1/object/public/promo-images/a//b.png', false),
    ('https://user@abc.supabase.co/storage/v1/object/public/promo-images/a.png', false),
    ('javascript:alert(1)', false),
    ('', false),
    (null, false)) v(u, e);
select is(public.campaign_image_url_ok('https://abc.supabase.co/storage/v1/object/public/promo-images/' || repeat('a', 2000) || '.png'), false,
  'immagine: URL oltre 2048 caratteri respinto');
set local app.settings.promo_images_base_url = ' https://abc.supabase.co/storage/v1/object/public/promo-images/ ';
select is(public.campaign_image_url_ok(u), e, 'immagine (bucket configurato) ' || u || ' -> ' || e)
  from (values
    ('https://abc.supabase.co/storage/v1/object/public/promo-images/burger.jpg', true),
    ('https://abc.supabase.co/storage/v1/object/public/promo-images/2026/12/burger.jpg', true),
    ('https://altro.supabase.co/storage/v1/object/public/promo-images/burger.jpg', false),
    ('https://abc.supabase.co/storage/v1/object/public/promo-images/../x.jpg', false),
    ('https://abc.supabase.co/storage/v1/object/public/promo-images/', false),
    ('https://abc.supabase.co/storage/v1/object/public/promo-imagesX/burger.jpg', false)) v(u, e);
set local app.settings.promo_images_base_url = 'https://abc.supabase.co/storage/v1/object/public/promo-images';
select is(public.campaign_image_url_ok('https://abc.supabase.co/storage/v1/object/public/promo-images/b.jpg'), true, 'immagine: base configurata anche senza barra finale');
select is(public.campaign_image_url_ok('https://abc.supabase.co/storage/v1/object/public/promo-imagesb.jpg'), false, 'immagine: senza barra finale la base non si allunga');
set local app.settings.promo_images_base_url = 'https://abc.supabase.co/storage/v1/object/public/promo-images/';

select is(public.campaign_deep_link_ok(u), e, 'collegamento ' || coalesce(u, 'NULL') || ' -> ' || e)
  from (values
    ('hamburgeria://promo/0b0e3c7a-1d2e-4f50-8a9b-0c1d2e3f4a5b', true),
    ('hamburgeria://news/0b0e3c7a-1d2e-4f50-8a9b-0c1d2e3f4a5b', true),
    ('hamburgeria://product/0b0e3c7a-1d2e-4f50-8a9b-0c1d2e3f4a5b', true),
    ('hamburgeria://menu', true),
    ('hamburgeria://menu?location=0b0e3c7a-1d2e-4f50-8a9b-0c1d2e3f4a5b', true),
    ('hamburgeria://promo/abc', false),
    ('hamburgeria://promo/0b0e3c7a-1d2e-4f50-8a9b-0c1d2e3f4a5b/x', false),
    ('hamburgeria://promo/0B0E3C7A-1D2E-4F50-8A9B-0C1D2E3F4A5B', false),
    ('hamburgeria://orders/0b0e3c7a-1d2e-4f50-8a9b-0c1d2e3f4a5b', false),
    ('hamburgeria://menu?location=x', false),
    ('hamburgeria://menu?location=0b0e3c7a-1d2e-4f50-8a9b-0c1d2e3f4a5b&x=1', false),
    ('hamburgeria://menu/', false),
    ('HAMBURGERIA://menu', false),
    ('https://evil.example/menu', false),
    ('hamburgeria://menu' || chr(10), false),
    ('', false),
    (null, false)) v(u, e);

select is(public.campaign_segment_ok(s), e, 'segmento ' || coalesce(s::text, 'NULL') || ' -> ' || e)
  from (values
    ('{"type":"all"}'::jsonb, true),
    ('{"type":"consented"}', true),
    ('{"type":"all","location_id":"00000000-0000-0000-0002-000000000002"}', true),
    ('{"type":"consented","location_id":"00000000-0000-0000-0002-000000000001"}', true),
    ('{}', false),
    ('{"type":"vip"}', false),
    ('{"type":1}', false),
    ('{"type":"all","extra":1}', false),
    ('{"type":"all","location_id":"x"}', false),
    ('{"type":"all","location_id":null}', false),
    ('{"type":"all","location_id":5}', false),
    ('[]', false),
    ('"all"', false),
    (null, false)) v(s, e);

-- inserimento da admin: errori di dominio dal trigger, vincoli di testo e tipo
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok($$insert into public.campaigns (kind, title, body, image_url) values ('promotion', 'x', 'y', 'https://evil.example/a.png')$$,
  'P0001', 'invalid_image_url', 'admin: immagine fuori dal bucket -> invalid_image_url');
select throws_ok($$insert into public.campaigns (kind, title, body, deep_link) values ('promotion', 'x', 'y', 'https://evil.example')$$,
  'P0001', 'invalid_deep_link', 'admin: collegamento fuori elenco -> invalid_deep_link');
select throws_ok($$insert into public.campaigns (kind, title, body, segment) values ('promotion', 'x', 'y', '{"type":"vip"}')$$,
  'P0001', 'invalid_segment', 'admin: segmento sconosciuto -> invalid_segment');
select throws_ok($$insert into public.campaigns (kind, title, body, segment) values ('promotion', 'x', 'y', null)$$,
  'P0001', 'invalid_segment', 'admin: segmento nullo -> invalid_segment');
select throws_ok(format('insert into public.campaigns (kind, title, body) values (%L, %L, %L)', v.k, v.t, v.b), '23514', null, 'vincolo: ' || v.d)
  from (values ('promo', 'x', 'y', 'tipo fuori elenco'), ('promotion', '  ', 'y', 'titolo vuoto'), ('promotion', repeat('t', 81), 'y', 'titolo oltre 80'),
               ('promotion', 't' || repeat(' ', 80), 'y', 'titolo oltre 80 caratteri grezzi (spazi)'),
               ('info', 'x', '', 'testo vuoto'), ('info', 'x', repeat('b', 501), 'testo oltre 500'),
               ('info', 'x', 'b' || repeat(' ', 500), 'testo oltre 500 caratteri grezzi (spazi)')) v(k, t, b, d);
select throws_ok($$insert into public.campaigns (kind, title, body, status) values ('promotion', 'x', 'y', 'sent')$$,
  '42501', 'permission denied for table campaigns', 'admin: lo stato non si scrive direttamente');
select throws_ok($$insert into public.campaigns (kind, title, body, recipients_count) values ('promotion', 'x', 'y', 0)$$,
  '42501', 'permission denied for table campaigns', 'admin: i conteggi non si scrivono direttamente');
select lives_ok($$insert into public.campaigns (kind, title, body, image_url, deep_link) values
  ('promotion', 'Promo 1', 'Doppio burger a 9 euro', 'https://abc.supabase.co/storage/v1/object/public/promo-images/doppio.jpg',
   'hamburgeria://product/0b0e3c7a-1d2e-4f50-8a9b-0c1d2e3f4a5b')$$, 'admin crea la bozza Promo 1 (immagine e collegamento validi)');
select is((select status || '|' || segment::text || '|' || (created_by = auth.uid())::text || '|' || recipients_count || '|' || limit_overridden from public.campaigns where title = 'Promo 1'),
  'draft|{"type": "all"}|true|0|false', 'bozza: stato draft, segmento predefinito "tutti", autore = admin, contatori a zero');
select throws_ok($$update public.campaigns set deep_link = 'hamburgeria://admin' where title = 'Promo 1'$$, 'P0001', 'invalid_deep_link', 'admin: modifica con collegamento non valido respinta');
select is(test_h.nrows($$update public.campaigns set body = 'Doppio burger a 9 euro!' where title = 'Promo 1'$$), 1::bigint, 'admin modifica una bozza');

-- ===========================================================================
-- Autorizzazioni sulla tabella e sulle RPC
-- ===========================================================================
reset role;
set local role anon;
select throws_ok($$select * from public.campaigns$$, '42501', 'permission denied for table campaigns', 'anon: SELECT campaigns negata');
select throws_ok($$select * from public.consent_log$$, '42501', 'permission denied for table consent_log', 'anon: SELECT consent_log negata');
select throws_ok(format('select public.%s', f), '42501', 'permission denied for function ' || split_part(f, '(', 1), 'anon: ' || f || ' negata')
  from unnest(array['preview_campaign(null)', 'send_campaign(null)', 'cancel_campaign(null)']) f;
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok(format('select public.%s(%L)', f, test_h.cid('Promo 1')), 'P0001', 'not_authenticated', 'senza sessione: ' || f || ' -> not_authenticated')
  from unnest(array['preview_campaign', 'send_campaign', 'cancel_campaign']) f;
select is((select count(*) from public.campaigns), 0::bigint, 'senza sessione: nessuna campagna leggibile');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok(format('select public.%s(%L)', f, test_h.cid('Promo 1')), 'P0001', 'forbidden', 'cliente c1: ' || f || ' -> forbidden')
  from unnest(array['preview_campaign', 'send_campaign', 'cancel_campaign']) f;
select is((select count(*) from public.campaigns), 0::bigint, 'cliente c1: non legge le campagne');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok(format('select public.%s(%L)', f, test_h.cid('Promo 1')), 'P0001', 'forbidden', 'staff e1: ' || f || ' -> forbidden')
  from unnest(array['preview_campaign', 'send_campaign', 'cancel_campaign']) f;
select is((select count(*) from public.campaigns), 0::bigint, 'staff e1: non legge le campagne');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok(format('select public.%s(%L)', f, test_h.cid('Promo 1')), 'P0001', 'forbidden', 'rider r1: ' || f || ' -> forbidden')
  from unnest(array['preview_campaign', 'send_campaign', 'cancel_campaign']) f;
select is((select count(*) from public.campaigns), 0::bigint, 'rider r1: non legge le campagne');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok($$insert into public.campaigns (kind, title, body) values ('info', 'Staff', 'x')$$, '42501', null, 'staff: non crea campagne (RLS)');
select is(test_h.nrows($$update public.campaigns set title = 'preso' where true$$), 0::bigint, 'staff: non modifica campagne');
select is(test_h.nrows($$delete from public.campaigns where true$$), 0::bigint, 'staff: non cancella campagne');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok($$insert into public.campaigns (kind, title, body) values ('info', 'Cliente', 'x')$$, '42501', null, 'cliente: non crea campagne (RLS)');
select is(test_h.nrows($$delete from public.campaigns where true$$), 0::bigint, 'cliente: non cancella campagne');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok($$insert into public.campaigns (kind, title, body) values ('info', 'Rider', 'x')$$, '42501', null, 'rider: non crea campagne (RLS)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok(format('select public.%s(%L)', f, '00000000-0000-0000-0000-00000000dead'), 'P0001', 'campaign_not_found', 'admin: ' || f || ' su id inesistente -> campaign_not_found')
  from unnest(array['preview_campaign', 'send_campaign', 'cancel_campaign']) f;
select throws_ok($$select public.send_campaign(null)$$, 'P0001', 'campaign_not_found', 'admin: send_campaign(null) -> campaign_not_found');
reset role;
select is((select status from public.campaigns where title = 'Promo 1'), 'draft', 'dopo i tentativi negati la bozza è intatta');
select is(test_h.nq(), 0::bigint, 'nessuna riga accodata dai tentativi negati');

-- ===========================================================================
-- Anteprima: destinatari per tipo e segmento
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok($$insert into public.campaigns (kind, title, body, segment) values
  ('info', 'Info tutti', 'Chiusi lunedì', '{"type":"all"}'),
  ('info', 'Info consenso', 'Nuovo menu', '{"type":"consented"}'),
  ('info', 'Info Lecce', 'Lecce chiude prima', '{"type":"all","location_id":"00000000-0000-0000-0002-000000000002"}'),
  ('promotion', 'Promo Lecce', 'Solo a Lecce', '{"type":"all","location_id":"00000000-0000-0000-0002-000000000002"}'),
  ('promotion', 'Promo consenso', 'Promo esplicita', '{"type":"consented"}'),
  ('info', 'Info Lequile', 'Nessuno ha ordinato qui', '{"type":"all","location_id":"00000000-0000-0000-0002-000000000001"}')$$,
  'admin crea le bozze dei segmenti');
select is(public.preview_campaign(test_h.cid(t)), jsonb_build_object('recipients', n, 'already_received_24h', 0), 'anteprima ' || t || ': ' || n || ' destinatari')
  from (values ('Promo 1', 3), ('Info tutti', 4), ('Info consenso', 3), ('Info Lecce', 2), ('Promo Lecce', 1), ('Promo consenso', 3), ('Info Lequile', 0)) v(t, n);
reset role;
select is(test_h.nq(), 0::bigint, 'l''anteprima non accoda nulla');

-- ===========================================================================
-- Invio immediato di una promozione: righe, payload senza dati personali, stato
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is(public.send_campaign(test_h.cid('Promo 1')),
  jsonb_build_object('status', 'sent', 'recipients', 3, 'already_received_24h', 0, 'enqueued', 3, 'limit_overridden', false),
  'Promo 1 inviata: 3 destinatari, 3 righe, stato sent');
reset role;
select is(test_h.rcp('Promo 1'), 'c1,c3,c5', 'Promo 1: righe a c1, c3, c5 (consenso), mai a c2/c4/staff/rider');
select is(test_h.camp('Promo 1'), 'sent|3|0|false|false', 'Promo 1: sent, 3 destinatari, nessuno saltato, limite non superato');
select ok((select sent_at = now() and send_started_at = now() and cursor_user_id = '00000000-0000-0000-0001-0000000000c5' from public.campaigns where title = 'Promo 1'),
  'Promo 1: sent_at e send_started_at impostati, cursore sull''ultimo destinatario');
select is((select count(distinct app || '|' || kind || '|' || payload::text) from public.notifications_outbox where payload ->> 'campaign_id' = test_h.cid('Promo 1')::text), 1::bigint,
  'Promo 1: tutte le righe identiche (app, tipo, payload)');
select is((select app || '|' || kind from public.notifications_outbox where payload ->> 'campaign_id' = test_h.cid('Promo 1')::text limit 1), 'customer|campaign_promotion',
  'Promo 1: app customer, tipo campaign_promotion');
select is((select payload from public.notifications_outbox where payload ->> 'campaign_id' = test_h.cid('Promo 1')::text limit 1),
  jsonb_build_object('campaign_id', test_h.cid('Promo 1'), 'title', 'Promo 1', 'body', 'Doppio burger a 9 euro!',
                     'image_url', 'https://abc.supabase.co/storage/v1/object/public/promo-images/doppio.jpg',
                     'deep_link', 'hamburgeria://product/0b0e3c7a-1d2e-4f50-8a9b-0c1d2e3f4a5b'),
  'Promo 1: payload esatto {campaign_id, title, body, image_url, deep_link}');
select is((select count(*) from public.notifications_outbox q where q.kind like 'campaign_%'
             and q.payload::text ~* '(c[0-9]@x\.it|Mario|Rossi|3331112222|00000000-0000-0000-0001-)'), 0::bigint,
  'nessun dato personale (email, nome, telefono, id utente) nei payload delle campagne');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok(format('select public.send_campaign(%L)', test_h.cid('Promo 1')), 'P0001', 'invalid_status', 'una campagna inviata non si reinvia');
select is(test_h.nrows($$update public.campaigns set title = 'Promo 1 bis' where title = 'Promo 1'$$), 0::bigint, 'una campagna inviata non si modifica');
select is(test_h.nrows($$delete from public.campaigns where title = 'Promo 1'$$), 0::bigint, 'una campagna inviata non si cancella');
select throws_ok($$update public.campaigns set status = 'draft' where title = 'Promo 1'$$, '42501', 'permission denied for table campaigns', 'lo stato non si riporta a draft');
select is(public.preview_campaign(test_h.cid('Promo 1')), '{"recipients": 3, "already_received_24h": 0}'::jsonb,
  'anteprima di una campagna inviata: le sue stesse righe non contano come "già raggiunti"');

-- ===========================================================================
-- Limite morbido: una promozione al giorno per cliente
-- ===========================================================================
select lives_ok($$insert into public.campaigns (kind, title, body) values ('promotion', 'Promo 2', 'Patatine gratis')$$, 'admin crea Promo 2');
select is(public.preview_campaign(test_h.cid(t)), jsonb_build_object('recipients', n, 'already_received_24h', a), 'anteprima ' || t || ': ' || n || ' destinatari, ' || a || ' già raggiunti')
  from (values ('Promo 2', 3, 3), ('Info tutti', 4, 3), ('Promo Lecce', 1, 1)) v(t, n, a);
select is(test_h.err(format('select public.send_campaign(%L)', test_h.cid('Promo 2'))),
  'frequency_limit_exceeded|{"recipients": 3, "already_received_24h": 3}', 'Promo 2 senza force -> frequency_limit_exceeded con i conteggi nel DETAIL');
select is(test_h.err(format('select public.send_campaign(%L, false)', test_h.cid('Promo 2'))),
  'frequency_limit_exceeded|{"recipients": 3, "already_received_24h": 3}', 'Promo 2 con force=false -> frequency_limit_exceeded');
select is(test_h.err(format('select public.send_campaign(%L, null)', test_h.cid('Promo 2'))),
  'frequency_limit_exceeded|{"recipients": 3, "already_received_24h": 3}', 'Promo 2 con force=null -> come false');
reset role;
select is(test_h.camp('Promo 2') || '|' || test_h.rcp('Promo 2'), 'draft|0|0|false|false|', 'limite superato: la bozza resta draft, nessuna riga');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is(public.send_campaign(test_h.cid('Promo 2'), true),
  jsonb_build_object('status', 'sent', 'recipients', 3, 'already_received_24h', 3, 'enqueued', 3, 'limit_overridden', true),
  'Promo 2 con force: inviata a tutti e 3, limit_overridden');
reset role;
select is(test_h.camp('Promo 2') || '|' || test_h.rcp('Promo 2'), 'sent|3|0|true|true|c1,c3,c5', 'Promo 2: limite superato registrato, righe a c1, c3, c5');

-- avvisi informativi: nessun limite (contano solo le promozioni), ma l'anteprima mostra i già raggiunti
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is(public.send_campaign(test_h.cid('Info tutti')),
  jsonb_build_object('status', 'sent', 'recipients', 4, 'already_received_24h', 3, 'enqueued', 4, 'limit_overridden', false),
  'Info tutti: inviato senza force a 4 clienti (il limite vale solo per le promozioni)');
reset role;
select is(test_h.rcp('Info tutti') || '|' || (select string_agg(distinct kind, ',') from public.notifications_outbox where payload ->> 'campaign_id' = test_h.cid('Info tutti')::text),
  'c1,c2,c3,c5|campaign_info', 'Info tutti: righe campaign_info a c1, c2, c3, c5');
select is((select payload from public.notifications_outbox where payload ->> 'campaign_id' = test_h.cid('Info tutti')::text limit 1),
  jsonb_build_object('campaign_id', test_h.cid('Info tutti'), 'title', 'Info tutti', 'body', 'Chiusi lunedì', 'image_url', null, 'deep_link', null),
  'Info tutti: payload con immagine e collegamento nulli');
-- un avviso non conta come promozione ricevuta: c2 ha solo un avviso -> Promo Lecce (c5) resta limitata da Promo 1/2
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is(public.preview_campaign(test_h.cid('Info Lecce')), '{"recipients": 2, "already_received_24h": 1}'::jsonb,
  'anteprima Info Lecce: c2 ha ricevuto solo un avviso (non conta), c5 una promozione');
reset role;

-- finestra di 24 ore: le promozioni più vecchie non contano (24 h esatte escluse)
select test_h.age('Promo 1', 25), test_h.age('Promo 2', 24);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is(public.preview_campaign(test_h.cid('Promo consenso')), '{"recipients": 3, "already_received_24h": 0}'::jsonb,
  'promozioni di 24 e 25 ore fa: nessun cliente "già raggiunto"');
reset role;
select test_h.age('Promo 2', 23.99);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is(public.preview_campaign(test_h.cid('Promo consenso')), '{"recipients": 3, "already_received_24h": 3}'::jsonb,
  'promozione di 23 h 59 min fa: tutti e 3 già raggiunti');
reset role;
select test_h.age('Promo 2', 30);

-- segmento "consenso" con sede, promozione Lecce
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is(public.send_campaign(test_h.cid('Promo Lecce')),
  jsonb_build_object('status', 'sent', 'recipients', 1, 'already_received_24h', 0, 'enqueued', 1, 'limit_overridden', false), 'Promo Lecce: solo c5');
select is(public.send_campaign(test_h.cid('Info Lequile')),
  jsonb_build_object('status', 'sent', 'recipients', 0, 'already_received_24h', 0, 'enqueued', 0, 'limit_overridden', false),
  'Info Lequile: nessun destinatario -> inviata vuota (nessun errore)');
reset role;
select is(test_h.rcp('Promo Lecce') || '|' || test_h.camp('Info Lequile'), 'c5|sent|0|0|false|false', 'Promo Lecce a c5; Info Lequile sent con 0 destinatari');
-- soglia: basta UN cliente già raggiunto; force senza già raggiunti non registra il superamento
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
insert into public.campaigns (kind, title, body, segment) values
  ('promotion', 'Promo Lecce 2', 'Ancora Lecce', '{"type":"all","location_id":"00000000-0000-0000-0002-000000000002"}'),
  ('promotion', 'Promo vuota', 'Nessuno', '{"type":"all","location_id":"00000000-0000-0000-0002-000000000001"}');
select is(test_h.err(format('select public.send_campaign(%L)', test_h.cid('Promo Lecce 2'))),
  'frequency_limit_exceeded|{"recipients": 1, "already_received_24h": 1}', 'Promo Lecce 2: un solo cliente già raggiunto basta per il limite');
select is(public.send_campaign(test_h.cid('Promo vuota'), true),
  jsonb_build_object('status', 'sent', 'recipients', 0, 'already_received_24h', 0, 'enqueued', 0, 'limit_overridden', false),
  'Promo vuota con force ma nessun già raggiunto: limit_overridden false');
reset role;
select is(test_h.camp('Promo vuota'), 'sent|0|0|false|true', 'Promo vuota: force memorizzato, limit_overridden false sulla riga');

-- il consenso è per dispositivo: la promozione va solo a chi ha almeno un token con consenso
update public.push_tokens set marketing_consent = false where token = 'tok-c3b';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is(public.preview_campaign(test_h.cid('Promo consenso')), '{"recipients": 2, "already_received_24h": 1}'::jsonb,
  'consenso ritirato da c3: la promozione va a c1 e c5 (c5 già raggiunto da Promo Lecce)');
reset role;
update public.push_tokens set marketing_consent = true where token = 'tok-c3b';

-- ===========================================================================
-- Lotti: enqueue_campaign_batch con un lotto piccolo, cursore, nessun duplicato
-- ===========================================================================
insert into public.campaigns (kind, title, body, status, send_started_at) values ('info', 'Lotti', 'A lotti', 'sending', now());
select is(public.enqueue_campaign_batch(test_h.cid('Lotti'), 2), 2, 'lotto 1 (2): due righe');
select is(test_h.rcp('Lotti') || '|' || test_h.camp('Lotti'), 'c1,c2|sending|2|0|false|false', 'lotto 1: c1, c2; ancora sending');
select is(public.enqueue_campaign_batch(test_h.cid('Lotti'), 2), 2, 'lotto 2 (2): due righe');
select is(test_h.rcp('Lotti') || '|' || test_h.camp('Lotti'), 'c1,c2,c3,c5|sending|4|0|false|false', 'lotto 2: c3, c5; lotto pieno, ancora sending');
select is(public.enqueue_campaign_batch(test_h.cid('Lotti'), 2), 0, 'lotto 3: nessun altro destinatario');
select is(test_h.camp('Lotti'), 'sent|4|0|false|false', 'lotto vuoto: campagna sent');
select is(public.enqueue_campaign_batch(test_h.cid('Lotti'), 2), 0, 'campagna già inviata: nessuna riga');
select is((select count(*) from public.notifications_outbox where payload ->> 'campaign_id' = test_h.cid('Lotti')::text), 4::bigint, 'nessun duplicato fra i lotti');
-- un nuovo cliente con id inferiore al cursore arrivato durante l'invio non riceve (il cursore avanza per id)
insert into public.campaigns (kind, title, body, status, send_started_at) values ('info', 'Lotti 2', 'A lotti', 'sending', now());
select is(public.enqueue_campaign_batch(test_h.cid('Lotti 2'), 3), 3, 'Lotti 2: primo lotto da 3 (pieno, resta sending)');
select is(public.enqueue_campaign_batch(test_h.cid('Lotti 2'), 3), 1, 'Lotti 2: secondo lotto con 1 riga (non pieno)');
select is(test_h.camp('Lotti 2'), 'sent|4|0|false|false', 'Lotti 2: lotto non pieno -> sent subito');
select is(public.enqueue_campaign_batch('00000000-0000-0000-0000-00000000dead', 2), 0, 'campagna inesistente: 0, nessun errore');
select is(public.enqueue_campaign_batch(test_h.cid('Lotti'), 0) + public.enqueue_campaign_batch(test_h.cid('Lotti'), null), 0, 'lotto 0 o null su campagna inviata: 0');
insert into public.campaigns (kind, title, body, status, send_started_at) values ('info', 'Lotti 3', 'A lotti', 'sending', now());
select is(public.enqueue_campaign_batch(test_h.cid('Lotti 3'), 0), 1, 'lotto 0 -> almeno 1 riga');
select is(public.enqueue_campaign_batch(test_h.cid('Lotti 3'), 100000), 3, 'lotto enorme -> limitato a 1000, qui le 3 restanti');
select is(test_h.camp('Lotti 3'), 'sent|4|0|false|false', 'Lotti 3: sent');
select is((select public.enqueue_campaign_batch(test_h.cid('Lotti 3'), null)), 0, 'lotto null -> predefinito, nulla da fare');

-- invio con più destinatari del lotto predefinito (500): send_campaign accoda solo il primo lotto, il
-- resto lo accoda run_campaign_batches (cron). 600 clienti finti con consenso.
insert into auth.users (id, email) select ('00000000-0000-0000-0005-' || lpad(g::text, 12, '0'))::uuid, 'm' || g || '@x.it' from generate_series(1, 600) g;
insert into public.push_tokens (user_id, token, platform, app, marketing_consent)
select ('00000000-0000-0000-0005-' || lpad(g::text, 12, '0'))::uuid, 'tok-m' || g, 'android', 'customer', true from generate_series(1, 600) g;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok($$insert into public.campaigns (kind, title, body, segment) values ('info', 'Grande', 'A tutti', '{"type":"consented"}')$$, 'admin crea Grande');
select is(public.send_campaign(test_h.cid('Grande')),
  jsonb_build_object('status', 'sending', 'recipients', 603, 'already_received_24h', 1, 'enqueued', 500, 'limit_overridden', false),
  'Grande: 603 destinatari (c5 già raggiunto da Promo Lecce: l''avviso non è limitato), primo lotto di 500, stato sending');
reset role;
select is(public.run_campaign_batches(), 103, 'run_campaign_batches: accoda le 103 righe restanti');
select is(test_h.camp('Grande') || '|' || (select count(distinct user_id) from public.notifications_outbox where payload ->> 'campaign_id' = test_h.cid('Grande')::text),
  'sent|603|0|false|false|603', 'Grande: sent, 603 righe a 603 clienti diversi');
select is(public.run_campaign_batches(), 0, 'run_campaign_batches senza campagne in corso: 0');

-- ===========================================================================
-- Invio programmato e annullamento
-- ===========================================================================
delete from public.push_tokens where token like 'tok-m%';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok($$insert into public.campaigns (kind, title, body, scheduled_at) values
  ('promotion', 'Programmata', 'Domani sconto', now() + interval '1 day'),
  ('promotion', 'Programmata forzata', 'Domani sconto', now() + interval '1 day'),
  ('promotion', 'Da annullare', 'Mai', now() + interval '1 day'),
  ('info', 'Passata', 'Orario nel passato = subito', now() - interval '1 hour')$$, 'admin crea campagne programmate');
select is(public.send_campaign(test_h.cid('Programmata')),
  jsonb_build_object('status', 'scheduled', 'scheduled_at', now() + interval '1 day'), 'Programmata: stato scheduled, nessun controllo del limite adesso');
select is(public.send_campaign(test_h.cid('Programmata forzata'), true),
  jsonb_build_object('status', 'scheduled', 'scheduled_at', now() + interval '1 day'), 'Programmata forzata: scheduled');
select is(public.send_campaign(test_h.cid('Da annullare')), jsonb_build_object('status', 'scheduled', 'scheduled_at', now() + interval '1 day'), 'Da annullare: scheduled');
select is(public.send_campaign(test_h.cid('Passata')) ->> 'status', 'sent', 'orario già passato: invio immediato');
select is(test_h.nrows($$update public.campaigns set title = 'x' where title = 'Programmata'$$), 0::bigint, 'una campagna programmata non si modifica (va annullata)');
select throws_ok(format('select public.send_campaign(%L)', test_h.cid('Programmata')), 'P0001', 'invalid_status', 'una programmata non si reinvia');
select lives_ok(format('select public.cancel_campaign(%L)', test_h.cid('Da annullare')), 'admin annulla una programmata');
select throws_ok(format('select public.cancel_campaign(%L)', test_h.cid('Da annullare')), 'P0001', 'invalid_status', 'annullata due volte -> invalid_status');
select throws_ok(format('select public.cancel_campaign(%L)', test_h.cid('Passata')), 'P0001', 'invalid_status', 'una inviata non si annulla');
reset role;
select is(test_h.camp('Programmata') || '|' || test_h.camp('Programmata forzata') || '|' || test_h.camp('Da annullare'),
  'scheduled|0|0|false|false|scheduled|0|0|false|true|cancelled|0|0|false|false', 'stati: scheduled (non forzata), scheduled (forzata), cancelled');
select is(public.run_campaign_batches(), 0, 'prima dell''orario il cron non invia nulla');
-- c1 e c3 hanno appena ricevuto una promozione; c5 no (Promo Lecce invecchiata qui sotto)
select test_h.age('Promo Lecce', 30);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok($$insert into public.campaigns (kind, title, body, segment) values ('promotion', 'Recente', 'Per c1 e c3', '{"type":"all"}')$$, 'bozza Recente');
reset role;
update public.push_tokens set marketing_consent = false where token = 'tok-c5';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is(public.send_campaign(test_h.cid('Recente')) ->> 'enqueued', '2', 'Recente: c1 e c3 raggiunti adesso');
reset role;
update public.push_tokens set marketing_consent = true where token = 'tok-c5';
-- la non forzata è più vecchia: il cron avvia le programmate in ordine di orario
update public.campaigns set scheduled_at = now() - interval '2 minutes' where title in ('Programmata', 'Da annullare');
update public.campaigns set scheduled_at = now() - interval '1 minute' where title = 'Programmata forzata';
select is(public.run_campaign_batches(), 4, 'all''orario: Programmata salta c1 e c3 (raggiunti da meno di 24 h) e invia a c5; la forzata invia a tutti e 3');
select is(test_h.rcp('Programmata') || '|' || test_h.camp('Programmata'), 'c5|sent|1|2|false|false', 'Programmata (non forzata): solo c5, 2 saltati, limite non superato');
select is(test_h.rcp('Programmata forzata') || '|' || test_h.camp('Programmata forzata'), 'c1,c3,c5|sent|3|0|true|true', 'Programmata forzata: c1, c3, c5 e limit_overridden');
select is(test_h.rcp('Da annullare') || '|' || test_h.camp('Da annullare'), '|cancelled|0|0|false|false', 'annullata: nessuna riga');
select ok((select send_started_at = now() and sent_at = now() from public.campaigns where title = 'Programmata'), 'programmata: avvio e fine registrati');
-- una campagna in invio si può annullare: i lotti successivi non partono
insert into public.campaigns (kind, title, body, status, send_started_at) values ('info', 'Interrotta', 'x', 'sending', now());
select is(public.enqueue_campaign_batch(test_h.cid('Interrotta'), 1), 1, 'Interrotta: primo lotto da 1');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok(format('select public.cancel_campaign(%L)', test_h.cid('Interrotta')), 'admin annulla una campagna in invio');
select lives_ok($$insert into public.campaigns (kind, title, body) values ('info', 'Bozza annullata', 'x')$$, 'bozza da annullare');
select lives_ok(format('select public.cancel_campaign(%L)', test_h.cid('Bozza annullata')), 'admin annulla una bozza');
reset role;
select is(public.run_campaign_batches() || '|' || test_h.camp('Interrotta') || '|' || test_h.rcp('Interrotta'), '0|cancelled|1|0|false|false|c1',
  'annullata durante l''invio: nessun altro lotto (le righe già accodate restano)');
select is(public.enqueue_campaign_batch(test_h.cid('Interrotta'), 5), 0, 'annullata: enqueue_campaign_batch non accoda');

-- immagine ricontrollata all'invio (l'impostazione può essere cambiata dopo la bozza)
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok($$insert into public.campaigns (kind, title, body, image_url) values ('info', 'Immagine', 'x', 'https://abc.supabase.co/storage/v1/object/public/promo-images/i.png')$$,
  'bozza con immagine valida');
set local app.settings.promo_images_base_url = 'https://nuovo.supabase.co/storage/v1/object/public/promo-images/';
select throws_ok(format('select public.send_campaign(%L)', test_h.cid('Immagine')), 'P0001', 'invalid_image_url', 'immagine non più del bucket configurato -> invalid_image_url all''invio');
set local app.settings.promo_images_base_url = 'https://abc.supabase.co/storage/v1/object/public/promo-images/';
reset role;
select is(test_h.camp('Immagine'), 'draft|0|0|false|false', 'invio respinto: resta bozza');

-- M5: anche la programmata ricontrolla l'immagine all'orario d'invio -> annullata, nessuna riga
insert into public.campaigns (kind, title, body, image_url, status, scheduled_at) values
  ('info', 'Programmata immagine', 'x', 'https://abc.supabase.co/storage/v1/object/public/promo-images/p.png', 'scheduled', now() - interval '1 minute');
set local app.settings.promo_images_base_url = 'https://nuovo.supabase.co/storage/v1/object/public/promo-images/';
select is(public.run_campaign_batches(), 0, 'programmata con immagine non più valida: nessuna riga');
set local app.settings.promo_images_base_url = 'https://abc.supabase.co/storage/v1/object/public/promo-images/';
select is(test_h.camp('Programmata immagine') || '|' || test_h.rcp('Programmata immagine'), 'cancelled|0|0|false|false|', 'programmata con immagine non valida: annullata');

-- M4: un errore su una campagna non blocca le altre nel job (la campagna in errore resta com'era)
insert into public.campaigns (kind, title, body, status, scheduled_at) values ('info', 'Guasta', 'x', 'scheduled', now() - interval '3 minutes');
insert into public.campaigns (kind, title, body, status, send_started_at) values
  ('info', 'Guasta 2', 'x', 'sending', now() - interval '2 minutes'), ('info', 'Sana', 'x', 'sending', now() - interval '1 minute');
create function test_h.boom() returns trigger language plpgsql as $$
begin
  if new.payload ->> 'campaign_id' in (test_h.cid('Guasta')::text, test_h.cid('Guasta 2')::text) then
    raise exception 'guasto simulato';
  end if;
  return new;
end $$;
create trigger test_boom before insert on public.notifications_outbox for each row execute function test_h.boom();
select is(public.run_campaign_batches(), 4, 'job: Guasta e Guasta 2 falliscono, Sana accoda le sue 4 righe');
select is(test_h.camp('Guasta') || '/' || test_h.camp('Guasta 2') || '/' || test_h.camp('Sana'),
  'scheduled|0|0|false|false/sending|0|0|false|false/sent|4|0|false|false', 'le campagne in errore restano com''erano (ritentate al giro dopo), Sana inviata');
drop trigger test_boom on public.notifications_outbox;
update public.campaigns set status = 'cancelled' where title in ('Guasta', 'Guasta 2');

-- ===========================================================================
-- Registro dei consensi (consent_log)
-- ===========================================================================
select is(test_h.consents('c1') || '/' || test_h.consents('c2') || '/' || test_h.consents('e1'), 'marketing:true:-:tok-c1//',
  'fixture: un token cliente inserito con consenso è registrato; senza consenso, o di un''altra app (staff), no');
delete from public.consent_log;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c4';
-- dal 0020 il consenso si CONCEDE solo con set_marketing_consent (versione pubblicata); il ritiro
-- resta possibile anche da register_push_token
select lives_ok($$select public.register_push_token('tok-c4', 'android', 'customer')$$, 'c4 registra un token (senza consenso)');
select is(test_h.consents('c4'), '', 'token senza consenso: nessuna riga');
select throws_ok($$select public.register_push_token('tok-c4', 'android', 'customer', true)$$, 'P0001', 'invalid_request', 'register_push_token con consenso true -> invalid_request');
select throws_ok($$select public.set_marketing_consent('tok-c4', true, 'informativa-2026-12')$$, 'P0001', 'invalid_policy_version',
  'nessuna versione pubblicata: concessione rifiutata');
set local app.settings.marketing_policy_version = 'informativa-2026-12';
select lives_ok($$select public.set_marketing_consent('tok-c4', true, 'informativa-2026-12')$$, 'c4 concede il consenso con la versione pubblicata');
select lives_ok($$select public.register_push_token('tok-c4', 'android', 'customer', null)$$, 'c4 rinnova il token senza indicare il consenso');
select is(test_h.consents('c4'), 'marketing:true:informativa-2026-12:tok-c4', 'concessione registrata una volta; il rinnovo non scrive');
select lives_ok($$select public.register_push_token('tok-c4', 'android', 'customer', false)$$, 'c4 ritira il consenso da register_push_token');
select is(test_h.consents('c4'), 'marketing:true:informativa-2026-12:tok-c4,marketing:false:informativa-2026-12:tok-c4', 'ritiro registrato con la versione dell''informativa');
select throws_ok($$update public.push_tokens set marketing_consent = true where token = 'tok-c4'$$, '42501', 'permission denied for table push_tokens', 'c4: consenso dalla tabella negato');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app, marketing_consent) values (auth.uid(), 'tok-c4b', 'ios', 'customer', true)$$, '42501',
  'permission denied for table push_tokens', 'c4: INSERT con consenso dalla tabella negato');
select lives_ok($$select public.set_marketing_consent('tok-c4', true, 'informativa-2026-12')$$, 'c4 riconcede il consenso');
select is(test_h.nrows($$insert into public.push_tokens (user_id, token, platform, app) values (auth.uid(), 'tok-c4b', 'ios', 'customer')$$), 1::bigint,
  'c4 inserisce un secondo token (senza consenso) dalla tabella');
select lives_ok($$select public.set_marketing_consent('tok-c4b', true, 'informativa-2026-12')$$, 'c4 concede il consenso sul secondo token');
select is(test_h.nrows($$update public.push_tokens set token = 'tok-c4c' where token = 'tok-c4b'$$), 1::bigint, 'c4 aggiorna solo il token (consenso invariato)');
select is(test_h.consents('c4'), 'marketing:true:informativa-2026-12:tok-c4,marketing:false:informativa-2026-12:tok-c4,marketing:true:informativa-2026-12:tok-c4,marketing:true:informativa-2026-12:tok-c4c',
  'concessioni registrate su entrambi i token; il cambio del solo token non scrive');
-- un altro utente prende il dispositivo: chi riceve il token senza indicare il consenso non lo eredita
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select lives_ok($$select public.register_push_token('tok-c4', 'android', 'customer', null)$$, 'c2 prende il dispositivo di c4 senza consenso');
select is(test_h.consents('c2'), '', 'nuovo proprietario senza consenso: nessuna riga');
select lives_ok($$select public.register_push_token('tok-c4c', 'ios', 'customer')$$, 'c2 prende l''altro dispositivo');
select is(test_h.consents('c2'), '', 'nuovo proprietario: il consenso di c4 non passa a c2');
select lives_ok($$select public.set_marketing_consent('tok-c4c', true, 'informativa-2026-12')$$, 'c2 concede il consenso sul dispositivo preso');
select is(test_h.consents('c2'), 'marketing:true:informativa-2026-12:tok-c4c', 'nuovo proprietario con consenso: concessione registrata per c2');
select is(test_h.ncons('c4'), 4::bigint, 'le righe di c4 restano (lo spostamento del dispositivo non è un ritiro)');
select lives_ok($$select public.unregister_push_token('tok-c4c')$$, 'c2 esce (token cancellato)');
select is(test_h.ncons(), 5::bigint, 'la cancellazione del token non scrive nel registro');
-- RLS: ognuno legge le proprie righe; l'admin tutte; nessuna scrittura
select is((select count(*) from public.consent_log), 1::bigint, 'c2 legge solo la propria riga');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c4';
select is((select count(*) from public.consent_log), 4::bigint, 'c4 legge le proprie 4 righe');
select throws_ok($$insert into public.consent_log (user_id, granted) values (auth.uid(), true)$$, '42501', 'permission denied for table consent_log', 'c4: INSERT nel registro negato');
select throws_ok($$update public.consent_log set granted = false$$, '42501', 'permission denied for table consent_log', 'c4: UPDATE del registro negato');
select throws_ok($$delete from public.consent_log$$, '42501', 'permission denied for table consent_log', 'c4: DELETE del registro negato');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is((select count(*) from public.consent_log), 0::bigint, 'staff: non legge il registro');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is((select count(*) from public.consent_log), 5::bigint, 'admin: legge tutto il registro');
reset role;
select lives_ok($$delete from auth.users where id = '00000000-0000-0000-0001-0000000000c4'$$, 'cancellazione dell''account di c4 senza errori');
select is((select count(*) from public.consent_log), 1::bigint, 'le righe di c4 se ne vanno con l''account');

-- ===========================================================================
-- Bucket promo-images (schema storage finto: in locale non esiste)
-- ===========================================================================
select is(public.setup_promo_images_storage(), 'storage non disponibile: nessun bucket', 'senza schema storage: nessun errore');
create schema storage;
create table storage.buckets (id text primary key, name text not null, public boolean default false, file_size_limit bigint, allowed_mime_types text[]);
create table storage.objects (id uuid primary key default gen_random_uuid(), bucket_id text, name text);
alter table storage.objects enable row level security;
grant usage on schema storage to authenticated, anon;
grant select, insert, update, delete on storage.objects to authenticated, anon;
insert into storage.buckets (id, name, public) values ('promo-images', 'promo-images', false);
select is(public.setup_promo_images_storage(), 'bucket promo-images pronto', 'con schema storage: bucket preparato');
select is(public.setup_promo_images_storage(), 'bucket promo-images pronto', 'rieseguita: idempotente');
select is((select id || '|' || name || '|' || public || '|' || file_size_limit || '|' || array_to_string(allowed_mime_types, ',') from storage.buckets),
  'promo-images|promo-images|true|2097152|image/jpeg,image/png,image/webp', 'bucket pubblico, 2 MB, solo jpeg/png/webp');
select is((select array_agg(policyname::text || ':' || cmd order by policyname) from pg_policies where schemaname = 'storage' and tablename = 'objects'),
  array['promo_images_admin_delete:DELETE', 'promo_images_admin_insert:INSERT', 'promo_images_admin_select:SELECT', 'promo_images_admin_update:UPDATE'],
  'storage.objects: quattro policy admin per promo-images');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok($$insert into storage.objects (bucket_id, name) values ('promo-images', 'a.png')$$, 'admin carica un''immagine');
select throws_ok($$insert into storage.objects (bucket_id, name) values ('altro', 'a.png')$$, '42501', null, 'admin: altri bucket non coperti dalle policy');
select is((select count(*) from storage.objects), 1::bigint, 'admin elenca le immagini');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok($$insert into storage.objects (bucket_id, name) values ('promo-images', 'b.png')$$, '42501', null, 'staff: non carica immagini');
select is(test_h.nrows($$delete from storage.objects$$), 0::bigint, 'staff: non cancella immagini');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok($$insert into storage.objects (bucket_id, name) values ('promo-images', 'c.png')$$, '42501', null, 'cliente: non carica immagini');
select is(test_h.nrows($$update storage.objects set name = 'x.png'$$), 0::bigint, 'cliente: non modifica immagini');
select is((select count(*) from storage.objects), 0::bigint, 'cliente: non elenca le immagini (si leggono solo dall''URL pubblico)');
reset role;
set local role anon;
select throws_ok($$insert into storage.objects (bucket_id, name) values ('promo-images', 'd.png')$$, '42501', null, 'anon: non carica immagini');
reset role;
-- bucket senza colonne dei limiti (versioni vecchie di storage): nessun errore
drop schema storage cascade;
create schema storage;
create table storage.buckets (id text primary key, name text not null, public boolean default false);
create table storage.objects (id uuid primary key default gen_random_uuid(), bucket_id text, name text);
select is(public.setup_promo_images_storage(), 'bucket promo-images pronto', 'storage senza colonne dei limiti: bucket creato');
select is((select id || '|' || public from storage.buckets), 'promo-images|true', 'bucket creato pubblico');
drop schema storage cascade;

-- tetto del lotto: 1000 anche se si chiede di più (1000 clienti in più: oltre 1000 destinatari)
insert into auth.users (id, email) select ('00000000-0000-0000-0006-' || lpad(g::text, 12, '0'))::uuid, 'n' || g || '@x.it' from generate_series(1, 1000) g;
insert into public.push_tokens (user_id, token, platform, app, marketing_consent)
select ('00000000-0000-0000-0006-' || lpad(g::text, 12, '0'))::uuid, 'tok-n' || g, 'android', 'customer', false from generate_series(1, 1000) g;
insert into public.campaigns (kind, title, body, status, send_started_at) values ('info', 'Lotti 4', 'A lotti', 'sending', now());
select is(public.enqueue_campaign_batch(test_h.cid('Lotti 4'), 100000), 1000, 'lotto oltre 1000 richiesto: accodati 1000');


-- M14: promozione forzata con oltre 500 destinatari e il solo già raggiunto dopo il primo lotto:
-- limit_overridden registrato subito (risultato e riga), non solo dal lotto che lo incontra
update public.push_tokens set marketing_consent = true where token like 'tok-n%';
update public.notifications_outbox set created_at = now() - interval '2 days' where kind = 'campaign_promotion';
insert into public.notifications_outbox (user_id, app, kind, payload)
  values ('00000000-0000-0000-0006-000000000900', 'customer', 'campaign_promotion', '{"campaign_id":"00000000-0000-0000-0000-00000000beef"}');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
insert into public.campaigns (kind, title, body, segment) values ('promotion', 'Forzata grande', 'A tutti', '{"type":"consented"}');
select is(public.send_campaign(test_h.cid('Forzata grande'), true) - 'recipients',
  jsonb_build_object('status', 'sending', 'already_received_24h', 1, 'enqueued', 500, 'limit_overridden', true),
  'Forzata grande: già raggiunto solo dopo il primo lotto, limit_overridden true già nel risultato');
reset role;
select is(test_h.camp('Forzata grande'), 'sending|500|0|true|true', 'Forzata grande: limit_overridden sulla riga dal primo lotto');

select * from finish();
rollback;
