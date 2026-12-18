begin;
create extension if not exists pgtap;
select plan(223);

-- ===========================================================================
-- Fixture (superutente). Prefissi UUID: 0001 utenti, 0002 sedi, 0010 novità, 0011 token.
-- pgTAP gira in UNA transazione: now() è fisso. I conteggi sono sempre limitati alle righe
-- create dal test (id o titolo), così un seed non li altera.
-- ===========================================================================
insert into public.locations (id, name) values
  ('00000000-0000-0000-0002-000000000001', 'Lequile'),
  ('00000000-0000-0000-0002-000000000002', 'Lecce');
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0001-0000000000c1', 'c1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000c2', 'c2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000c3', 'c3@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000e1', 'e1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000ad', 'ad@x.it', '{}');
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000e1';
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0001-0000000000ad';

insert into public.news (id, title, body, location_id, published_at) values
  ('00000000-0000-0000-0010-000000000001', 'N1 pubblicata globale', 'corpo', null, now() - interval '1 day'),
  ('00000000-0000-0000-0010-000000000002', 'N2 pubblicata Lequile', 'corpo', '00000000-0000-0000-0002-000000000001', now() - interval '1 hour'),
  ('00000000-0000-0000-0010-000000000003', 'N3 futura globale', 'corpo', null, now() + interval '1 day'),
  ('00000000-0000-0000-0010-000000000004', 'N4 futura Lecce', 'corpo', '00000000-0000-0000-0002-000000000002', now() + interval '1 hour'),
  ('00000000-0000-0000-0010-000000000005', 'N5 pubblicata adesso', 'corpo', null, now()),
  ('00000000-0000-0000-0010-000000000006', 'N6 pubblicata Lecce', 'corpo', '00000000-0000-0000-0002-000000000002', now() - interval '2 days'),
  ('00000000-0000-0000-0010-000000000008', 'N8 bozza tra un secondo', 'corpo', null, now() + interval '1 second'),
  ('00000000-0000-0000-0010-000000000009', 'N9 bozza tra 29 minuti', 'corpo', null, now() + interval '29 minutes');
insert into public.push_tokens (id, user_id, token, platform, marketing_consent, app) values
  ('00000000-0000-0000-0011-000000000001', '00000000-0000-0000-0001-0000000000c1', 'tok-c1', 'ios', false, 'customer'),
  ('00000000-0000-0000-0011-000000000002', '00000000-0000-0000-0001-0000000000c2', 'tok-c2', 'android', true, 'customer'),
  ('00000000-0000-0000-0011-000000000003', '00000000-0000-0000-0001-0000000000e1', 'tok-e1', 'web', false, 'staff'),
  ('00000000-0000-0000-0011-000000000004', '00000000-0000-0000-0001-0000000000ad', 'tok-ad', 'web', false, 'staff'),
  ('00000000-0000-0000-0011-000000000005', '00000000-0000-0000-0001-0000000000c3', 'tok-c3', 'ios', false, 'customer');

-- ---------------------------------------------------------------------------
-- Helper (schema della transazione, annullato col rollback). Letture da superutente.
-- ---------------------------------------------------------------------------
create schema test_h;
grant usage on schema test_h to authenticated, anon;
-- titoli (ordinati) delle novità del test visibili al ruolo corrente
create function test_h.seen() returns text language sql stable as
$$ select coalesce(string_agg(left(title, 2), ',' order by title), '') from public.news where id::text like '00000000-0000-0000-0010-%' $$;
create function test_h.n_news(p_where text) returns bigint language plpgsql stable security definer as
$$ declare r bigint; begin execute 'select count(*) from public.news where id::text like ''00000000-0000-0000-0010-%'' and ' || p_where into r; return r; end $$;
create function test_h.n_tok(p_where text) returns bigint language plpgsql stable security definer as
$$ declare r bigint; begin execute 'select count(*) from public.push_tokens where ' || p_where into r; return r; end $$;
-- esegue un'istruzione di scrittura come ruolo corrente (RLS applicata) e restituisce le righe toccate
create function test_h.nrows(p_sql text) returns bigint language plpgsql as
$$ declare r bigint; begin execute p_sql; get diagnostics r = row_count; return r; end $$;
-- beneficiari di EXECUTE di una funzione, escluso il proprietario ('PUBLIC' per il grantee 0), ordinati
create function test_h.fn_grantees(p regprocedure) returns text language sql stable as
$$ select coalesce(string_agg(case when a.grantee = 0 then 'PUBLIC' else a.grantee::regrole::text end, ',' order by 1), '')
     from pg_proc f, aclexplode(f.proacl) a
    where f.oid = p and a.privilege_type = 'EXECUTE' and a.grantee <> f.proowner $$;
grant execute on all functions in schema test_h to authenticated, anon;

-- ===========================================================================
-- Catalogo e privilegi
-- ===========================================================================
select has_table('public', t, 'tabella ' || t) from unnest(array['news', 'push_tokens']) t;
select is((select count(*) from pg_class where oid in ('public.news'::regclass, 'public.push_tokens'::regclass) and relrowsecurity), 2::bigint, 'RLS abilitata su news e push_tokens');
select is(has_table_privilege(r, t, p), e, r || ' ' || p || ' su ' || t || ': ' || e::text)
  from (values
    ('anon','public.news','select',true),('anon','public.news','insert',false),('anon','public.news','update',false),('anon','public.news','delete',false),
    ('anon','public.news','truncate',false),('anon','public.news','references',false),('anon','public.news','trigger',false),
    ('authenticated','public.news','select',true),('authenticated','public.news','insert',true),('authenticated','public.news','update',true),('authenticated','public.news','delete',true),
    ('authenticated','public.news','truncate',false),('authenticated','public.news','references',false),('authenticated','public.news','trigger',false),
    ('anon','public.push_tokens','select',false),('anon','public.push_tokens','insert',false),('anon','public.push_tokens','update',false),('anon','public.push_tokens','delete',false),
    ('anon','public.push_tokens','truncate',false),('anon','public.push_tokens','references',false),('anon','public.push_tokens','trigger',false),
    ('authenticated','public.push_tokens','select',true),('authenticated','public.push_tokens','insert',false),('authenticated','public.push_tokens','delete',true),
    ('authenticated','public.push_tokens','update',false),('authenticated','public.push_tokens','truncate',false),('authenticated','public.push_tokens','references',false),('authenticated','public.push_tokens','trigger',false)
  ) v(r, t, p, e);
select is(has_any_column_privilege('anon', 'public.push_tokens', p), false, 'anon: nessun privilegio di colonna ' || p || ' su push_tokens')
  from unnest(array['select','insert','update','references']) p;
select is((select string_agg(c, ',' order by c) from unnest(array['id','user_id','token','platform','marketing_consent','created_at','app']) c
            where has_column_privilege('authenticated', 'public.push_tokens', c, 'update')), 'token', 'update di colonna limitato a token (0020: niente marketing_consent)');
select is((select string_agg(c, ',' order by c) from unnest(array['id','user_id','token','platform','marketing_consent','created_at','app']) c
            where has_column_privilege('authenticated', 'public.push_tokens', c, 'insert')), 'app,platform,token,user_id',
  'insert di colonna limitato a user_id, token, platform, app (0020: il consenso si concede solo con set_marketing_consent)');
select is((select count(*) from pg_policies where schemaname = 'public' and tablename = 'push_tokens'), 1::bigint, 'push_tokens: una sola policy');
select is((select roles::text || '|' || cmd from pg_policies where schemaname = 'public' and tablename = 'push_tokens'), '{authenticated}|ALL', 'push_tokens: policy for all to authenticated');
select ok((select with_check like '%can_register_push_app(app)%' and with_check like '%auth.uid()%' from pg_policies where schemaname = 'public' and tablename = 'push_tokens'),
  'push_tokens: il with check della policy usa can_register_push_app(app) oltre a user_id = auth.uid()');
select is((select prosecdef from pg_proc where oid = 'public.can_register_push_app(text)'::regprocedure), true, 'can_register_push_app security definer');
select ok((select 'search_path=""' = any(proconfig) from pg_proc where oid = 'public.can_register_push_app(text)'::regprocedure), 'can_register_push_app search_path vuoto');
select is(test_h.fn_grantees('public.can_register_push_app(text)'), 'authenticated', 'can_register_push_app: EXECUTE solo ad authenticated (oltre al proprietario)');
select is(has_function_privilege(r, 'public.can_register_push_app(text)', 'execute'), e, r || ' EXECUTE su can_register_push_app: ' || e::text)
  from (values ('anon', false), ('authenticated', true), ('service_role', false)) v(r, e);
select is((select prosecdef and 'search_path=""' = any(proconfig) from pg_proc where oid = f::regprocedure), true, f || ': security definer, search_path vuoto')
  from unnest(array['public.register_push_token(text,text,text,boolean)', 'public.unregister_push_token(text)', 'public.drop_push_tokens_on_role_change()']) f;
select is(test_h.fn_grantees(f::regprocedure), g, f || ': EXECUTE a [' || g || ']')
  from (values ('public.register_push_token(text,text,text,boolean)', 'authenticated'), ('public.unregister_push_token(text)', 'authenticated'),
               ('public.drop_push_tokens_on_role_change()', '')) v(f, g);
select is(has_function_privilege(r, f, 'execute'), false, r || ' senza EXECUTE su ' || f)
  from unnest(array['public.register_push_token(text,text,text,boolean)', 'public.unregister_push_token(text)']) f, unnest(array['anon', 'service_role']) r;
select is((select tgfoid = 'public.drop_push_tokens_on_role_change()'::regprocedure and (tgtype & 16) = 16 /* update */ and (tgtype & 2) = 0 /* after */ and (tgtype & 1) = 1 /* row */
                  and tgattr::text = (select attnum::text from pg_attribute where attrelid = 'public.profiles'::regclass and attname = 'role')
             from pg_trigger where tgrelid = 'public.profiles'::regclass and tgname = 'profiles_drop_push_tokens_on_role_change'), true,
  'profiles_drop_push_tokens_on_role_change: AFTER UPDATE OF role FOR EACH ROW');
select is((select string_agg(cmd || ':' || roles::text, ',' order by cmd) from pg_policies where schemaname = 'public' and tablename = 'news'),
  'ALL:{authenticated},SELECT:{anon,authenticated}', 'news: policy admin (all, authenticated) e lettura pubblica (select, anon+authenticated)');

-- ===========================================================================
-- Vincoli (superutente)
-- ===========================================================================
select lives_ok($$insert into public.news (title, body) values (repeat('t', 200), repeat('b', 5000))$$, 'news: titolo 200 e corpo 5000: ok');
select throws_ok($$insert into public.news (title, body) values (repeat('t', 201), 'b')$$, '23514', null, 'news: titolo di 201 caratteri -> 23514');
select throws_ok($$insert into public.news (title, body) values ('t', repeat('b', 5001))$$, '23514', null, 'news: corpo di 5001 caratteri -> 23514');
select lives_ok($$insert into public.news (title, body) values (repeat('è', 200), repeat('è', 5000))$$, 'news: 200 e 5000 caratteri multibyte (è): ok (conta i caratteri, non i byte)');
select throws_ok($$insert into public.news (title, body) values (repeat('è', 201), 'b')$$, '23514', null, 'news: titolo di 201 caratteri multibyte -> 23514');
select throws_ok($$insert into public.news (title, body) values ('t', repeat('è', 5001))$$, '23514', null, 'news: corpo di 5001 caratteri multibyte -> 23514');
select throws_ok($$insert into public.news (title, body) values ('', 'b')$$, '23514', null, 'news: titolo vuoto -> 23514');
select throws_ok($$insert into public.news (title, body) values ('   ', 'b')$$, '23514', null, 'news: titolo solo spazi -> 23514');
select throws_ok($$insert into public.news (title, body) values ('t', '')$$, '23514', null, 'news: corpo vuoto -> 23514');
select throws_ok($$insert into public.news (title, body) values ('t', '  ')$$, '23514', null, 'news: corpo solo spazi -> 23514');
select throws_ok($$insert into public.news (title, body) values (null, 'b')$$, '23502', null, 'news: titolo obbligatorio');
select throws_ok($$insert into public.news (title, body, location_id) values ('t', 'b', '00000000-0000-0000-0002-0000000000ff')$$, '23503', null, 'news: sede inesistente -> 23503');
select is((select (location_id is null) and (image_url is null) and published_at = now() and created_at = now() from public.news where title = repeat('t', 200)), true,
  'news: location_id e image_url nulli, published_at e created_at = now() di default');

select lives_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c3', repeat('k', 4096), 'ios', 'customer')$$, 'push_tokens: token di 4096 caratteri: ok');
select is((select marketing_consent from public.push_tokens where token = repeat('k', 4096)), false, 'push_tokens: marketing_consent di default false');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c3', repeat('k', 4097), 'ios', 'customer')$$, '23514', null, 'push_tokens: token di 4097 caratteri -> 23514');
select lives_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c3', repeat('è', 4096), 'ios', 'customer')$$, 'push_tokens: token di 4096 caratteri multibyte: ok');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c3', repeat('è', 4097), 'ios', 'customer')$$, '23514', null, 'push_tokens: token di 4097 caratteri multibyte -> 23514');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c3', '', 'ios', 'customer')$$, '23514', null, 'push_tokens: token vuoto -> 23514');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c3', 'x1', 'windows', 'customer')$$, '23514', null, 'push_tokens: platform non valida -> 23514');
select lives_ok($$insert into public.push_tokens (user_id, token, platform, app) select '00000000-0000-0000-0001-0000000000c3', 'plat-' || p, p, 'customer' from unnest(array['ios','android','web']) p$$, 'push_tokens: ios, android, web accettati');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c3', 'tok-c1', 'ios', 'customer')$$, '23505', null, 'push_tokens: token duplicato -> 23505');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values (null, 'x2', 'ios', 'customer')$$, '23502', null, 'push_tokens: user_id obbligatorio');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000ff', 'x3', 'ios', 'customer')$$, '23503', null, 'push_tokens: utente inesistente -> 23503');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c3', 'x4', 'ios', 'pos')$$, '23514', null, 'push_tokens: app non valida -> 23514');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c3', 'x5', 'ios', 'Staff')$$, '23514', null, 'push_tokens: app con maiuscola -> 23514');
select throws_ok($$insert into public.push_tokens (user_id, token, platform) values ('00000000-0000-0000-0001-0000000000c3', 'x6', 'ios')$$, '23502', null, 'push_tokens: app obbligatoria (nessun default)');
select lives_ok($$insert into public.push_tokens (user_id, token, platform, app) select '00000000-0000-0000-0001-0000000000c3', 'app-' || a, 'android', a from unnest(array['customer','staff','rider']) a$$, 'push_tokens: customer, staff, rider accettati dal CHECK');

-- ===========================================================================
-- news: lettura
-- ===========================================================================
set local role anon;
set local request.jwt.claim.sub = '';
select is(test_h.seen(), 'N1,N2,N5,N6', 'anon: solo novità con published_at <= now() (anche con e senza sede, e pubblicata esattamente adesso)');
select is((select count(*) from public.news where id in ('00000000-0000-0000-0010-000000000003', '00000000-0000-0000-0010-000000000004', '00000000-0000-0000-0010-000000000008', '00000000-0000-0000-0010-000000000009')), 0::bigint, 'anon: le novità future (anche tra 1 secondo e 29 minuti) non sono visibili');
select is((select count(*) from public.news where id = '00000000-0000-0000-0010-000000000001' and location_id is null), 1::bigint, 'anon: legge una novità senza sede');
select is((select count(*) from public.news where id = '00000000-0000-0000-0010-000000000002' and location_id is not null), 1::bigint, 'anon: legge una novità di una sede');

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is(test_h.seen(), 'N1,N2,N5,N6', 'cliente: solo novità pubblicate');
select is((select count(*) from public.news where id in ('00000000-0000-0000-0010-000000000003', '00000000-0000-0000-0010-000000000004', '00000000-0000-0000-0010-000000000008', '00000000-0000-0000-0010-000000000009')), 0::bigint, 'cliente: le novità future (anche tra 1 secondo e 29 minuti) non sono visibili');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is(test_h.seen(), 'N1,N2,N5,N6', 'staff: solo novità pubblicate (nessun accesso alle bozze)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is(test_h.seen(), 'N1,N2,N3,N4,N5,N6,N8,N9', 'admin: vede anche le novità future');
reset role;
select is(test_h.n_news('true'), 8::bigint, 'le otto novità del test esistono');

-- ===========================================================================
-- news: scrittura (solo admin)
-- ===========================================================================
set local role anon;
set local request.jwt.claim.sub = '';
select throws_ok($$insert into public.news (title, body) values ('Anon', 'x')$$, '42501', 'permission denied for table news', 'anon: INSERT -> permission denied (nessun privilegio)');
select throws_ok($$update public.news set title = 'Anon'$$, '42501', 'permission denied for table news', 'anon: UPDATE -> permission denied');
select throws_ok($$delete from public.news$$, '42501', 'permission denied for table news', 'anon: DELETE -> permission denied');

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok($$insert into public.news (title, body) values ('Cliente', 'x')$$, '42501', 'new row violates row-level security policy for table "news"', 'cliente: INSERT -> violazione della policy RLS');
select is(test_h.nrows($q$update public.news set title = 'Hack'$q$), 0::bigint, 'cliente: UPDATE tocca 0 righe');
select is(test_h.nrows($q$delete from public.news$q$), 0::bigint, 'cliente: DELETE tocca 0 righe');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok($$insert into public.news (title, body) values ('Staff', 'x')$$, '42501', 'new row violates row-level security policy for table "news"', 'staff: INSERT -> violazione della policy RLS');
select is(test_h.nrows($q$update public.news set title = 'Hack'$q$), 0::bigint, 'staff: UPDATE tocca 0 righe');
select is(test_h.nrows($q$delete from public.news$q$), 0::bigint, 'staff: DELETE tocca 0 righe');
reset role;
select is(test_h.n_news('title like ''N_ %'''), 8::bigint, 'novità del test intatte dopo i tentativi di cliente e staff');
select is(test_h.n_news('title in (''Hack'', ''Cliente'', ''Staff'', ''Anon'')'), 0::bigint, 'nessuna scrittura non autorizzata applicata');

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok($$insert into public.news (id, title, body, published_at) values ('00000000-0000-0000-0010-000000000007', 'N7 admin', 'x', now() + interval '2 days')$$, 'admin: INSERT (anche programmata)');
select is(test_h.nrows($q$update public.news set title = 'N7 admin modificata' where id = '00000000-0000-0000-0010-000000000007'$q$), 1::bigint, 'admin: UPDATE tocca 1 riga');
select is((select title from public.news where id = '00000000-0000-0000-0010-000000000007'), 'N7 admin modificata', 'admin: UPDATE applicato');
select is(test_h.nrows($q$delete from public.news where id = '00000000-0000-0000-0010-000000000007'$q$), 1::bigint, 'admin: DELETE tocca 1 riga');
reset role;
select is(test_h.n_news('id = ''00000000-0000-0000-0010-000000000007'''), 0::bigint, 'admin: la novità è stata cancellata');

-- ===========================================================================
-- push_tokens
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is((select string_agg(token, ',' order by token) from public.push_tokens), 'tok-c1', 'cliente: legge solo i propri token');
select is((select count(*) from public.push_tokens where user_id = '00000000-0000-0000-0001-0000000000c2'), 0::bigint, 'cliente: non legge i token altrui (count 0)');
reset role;
select ok(test_h.n_tok('user_id = ''00000000-0000-0000-0001-0000000000c2''') = 1, 'il token di c2 esiste (letto da superutente)');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';

select throws_ok($$insert into public.push_tokens (user_id, token, platform, marketing_consent, app) values ('00000000-0000-0000-0001-0000000000c1', 'tok-c1-b', 'web', true, 'customer')$$,
  '42501', 'permission denied for table push_tokens', 'cliente: INSERT con marketing_consent -> 42501 (0020)');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, marketing_consent, app) values ('00000000-0000-0000-0001-0000000000c1', 'tok-c1-b', 'web', false, 'customer')$$,
  '42501', 'permission denied for table push_tokens', 'cliente: INSERT con marketing_consent anche false -> 42501 (colonna non concessa)');
select lives_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c1', 'tok-c1-b', 'web', 'customer')$$, 'cliente: inserisce un proprio token');
select is((select count(*) from public.push_tokens), 2::bigint, 'cliente: ora vede 2 token (i propri)');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c2', 'tok-forged', 'ios', 'customer')$$, '42501',
  'new row violates row-level security policy for table "push_tokens"', 'cliente: INSERT con user_id altrui -> violazione RLS');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c1', 'tok-c2', 'ios', 'customer')$$, '23505', null, 'cliente: token già registrato -> 23505');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c1', 'tok-bad', 'symbian', 'customer')$$, '23514', null, 'cliente: platform non valida -> 23514');

select throws_ok($q$update public.push_tokens set token = 'tok-c1-new', marketing_consent = true where id = '00000000-0000-0000-0011-000000000001'$q$, '42501',
  'permission denied for table push_tokens', 'cliente: UPDATE di marketing_consent -> 42501 (0020)');
select throws_ok($q$update public.push_tokens set marketing_consent = false where id = '00000000-0000-0000-0011-000000000001'$q$, '42501',
  'permission denied for table push_tokens', 'cliente: UPDATE di marketing_consent anche a false -> 42501 (il ritiro passa dalle RPC)');
select is(test_h.nrows($q$update public.push_tokens set token = 'tok-c1-new' where id = '00000000-0000-0000-0011-000000000001'$q$), 1::bigint, 'cliente: aggiorna il token della propria riga');
select is((select token || '|' || marketing_consent from public.push_tokens where id = '00000000-0000-0000-0011-000000000001'), 'tok-c1-new|false', 'cliente: token cambiato, consenso invariato');
-- user_id impostato al PROPRIO id: la policy lo lascerebbe passare, lo nega solo il grant di colonna
select throws_ok($$update public.push_tokens set user_id = '00000000-0000-0000-0001-0000000000c1' where id = '00000000-0000-0000-0011-000000000001'$$, '42501', 'permission denied for table push_tokens', 'cliente: UPDATE di user_id (anche al proprio id) -> 42501 dal grant di colonna');
select throws_ok($$update public.push_tokens set platform = 'web' where id = '00000000-0000-0000-0011-000000000001'$$, '42501', 'permission denied for table push_tokens', 'cliente: UPDATE di platform -> 42501');
select throws_ok($$update public.push_tokens set user_id = '00000000-0000-0000-0001-0000000000c2' where id = '00000000-0000-0000-0011-000000000001'$$, '42501', 'permission denied for table push_tokens', 'cliente: passare un token a un altro utente -> 42501');
select is(test_h.nrows($q$update public.push_tokens set token = 'tok-rubato' where id = '00000000-0000-0000-0011-000000000002'$q$), 0::bigint, 'cliente: UPDATE della riga altrui tocca 0 righe');
select is(test_h.nrows($q$delete from public.push_tokens where id = '00000000-0000-0000-0011-000000000002'$q$), 0::bigint, 'cliente: DELETE della riga altrui tocca 0 righe');
reset role;
select is((select token || '|' || marketing_consent || '|' || user_id from public.push_tokens where id = '00000000-0000-0000-0011-000000000002'),
  'tok-c2|true|00000000-0000-0000-0001-0000000000c2', 'la riga di c2 è intatta (superutente)');
select is((select user_id::text || '|' || platform from public.push_tokens where id = '00000000-0000-0000-0011-000000000001'), '00000000-0000-0000-0001-0000000000c1|ios', 'la riga di c1 conserva user_id e platform');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is(test_h.nrows($q$delete from public.push_tokens where token = 'tok-c1-b'$q$), 1::bigint, 'cliente: cancella un proprio token');
select is((select count(*) from public.push_tokens), 1::bigint, 'cliente: resta 1 token');

-- upsert su token altrui: né aggiornamento né cambio di user_id
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c1', 'tok-c2', 'ios', 'customer') on conflict (token) do update set token = excluded.token$$, '42501',
  'new row violates row-level security policy (USING expression) for table "push_tokens"', 'cliente: upsert su token altrui (do update) -> violazione RLS');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c1', 'tok-c2', 'ios', 'customer') on conflict (token) do update set user_id = '00000000-0000-0000-0001-0000000000c1'$$, '42501',
  'permission denied for table push_tokens', 'cliente: upsert che riassegna user_id -> permission denied');
reset role;
select is((select token || '|' || marketing_consent || '|' || user_id from public.push_tokens where id = '00000000-0000-0000-0011-000000000002'),
  'tok-c2|true|00000000-0000-0000-0001-0000000000c2', 'la riga di c2 è intatta dopo gli upsert');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';

-- staff: stesso isolamento
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is((select string_agg(token, ',') from public.push_tokens), 'tok-e1', 'staff: legge solo il proprio token');

-- admin: nessun accesso speciale ai token altrui
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is((select string_agg(token, ',') from public.push_tokens), 'tok-ad', 'admin: legge solo il proprio token');
select is((select count(*) from public.push_tokens where user_id <> '00000000-0000-0000-0001-0000000000ad'), 0::bigint, 'admin: i token altrui non sono leggibili (count 0)');
select is(test_h.nrows($q$update public.push_tokens set token = 'tok-rubato' where id = '00000000-0000-0000-0011-000000000001'$q$), 0::bigint, 'admin: UPDATE del token altrui tocca 0 righe');
select is(test_h.nrows($q$delete from public.push_tokens where id = '00000000-0000-0000-0011-000000000001'$q$), 0::bigint, 'admin: DELETE del token altrui tocca 0 righe');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c1', 'tok-admin-forged', 'ios', 'customer')$$, '42501',
  'new row violates row-level security policy for table "push_tokens"', 'admin: INSERT per un altro utente -> violazione RLS');

-- tipo di app: chi può registrare quale token (can_register_push_app nel with check)
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is(public.can_register_push_app(a), e, 'cliente: can_register_push_app(' || coalesce(a, 'null') || ') = ' || e::text)
  from (values ('customer', true), ('staff', false), ('rider', false), ('pos', false), (null, false)) v(a, e);
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c1', 'tok-c1-staff', 'android', 'staff')$$, '42501',
  'new row violates row-level security policy for table "push_tokens"', 'cliente: token app=staff -> violazione RLS (riceverebbe i nuovi ordini)');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c1', 'tok-c1-rider', 'android', 'rider')$$, '42501',
  'new row violates row-level security policy for table "push_tokens"', 'cliente: token app=rider -> violazione RLS');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c1', 'tok-c1-up', 'ios', 'staff') on conflict (token) do nothing$$, '42501',
  'new row violates row-level security policy for table "push_tokens"', 'cliente: token app=staff anche con on conflict do nothing -> violazione RLS');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is(public.can_register_push_app(a), e, 'staff: can_register_push_app(' || a || ') = ' || e::text)
  from (values ('customer', true), ('staff', true), ('rider', false)) v(a, e);
select lives_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000e1', 'tok-e1-staff', 'android', 'staff')$$, 'staff: registra un token app=staff');
select lives_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000e1', 'tok-e1-cust', 'android', 'customer')$$, 'staff: registra anche un token app=customer (usa l''app cliente)');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000e1', 'tok-e1-rider', 'android', 'rider')$$, '42501',
  'new row violates row-level security policy for table "push_tokens"', 'staff: token app=rider -> violazione RLS');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is(public.can_register_push_app(a), e, 'admin: can_register_push_app(' || a || ') = ' || e::text)
  from (values ('customer', true), ('staff', true), ('rider', false)) v(a, e);
select lives_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000ad', 'tok-ad-staff', 'android', 'staff')$$, 'admin: registra un token app=staff');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000ad', 'tok-ad-rider', 'android', 'rider')$$, '42501',
  'new row violates row-level security policy for table "push_tokens"', 'admin: token app=rider -> violazione RLS');
-- app immutabile: per l'admin 'customer' e 'staff' sono entrambi ammessi dal with check, quindi solo il grant di colonna può negare
select throws_ok($$update public.push_tokens set app = 'customer' where id = '00000000-0000-0000-0011-000000000004'$$, '42501', 'permission denied for table push_tokens', 'admin: UPDATE di app verso un altro tipo ammesso -> 42501 dal grant di colonna');
select throws_ok($$update public.push_tokens set app = 'staff' where id = '00000000-0000-0000-0011-000000000004'$$, '42501', 'permission denied for table push_tokens', 'admin: UPDATE di app allo stesso valore -> 42501 dal grant di colonna');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok($$update public.push_tokens set app = 'staff' where id = '00000000-0000-0000-0011-000000000001'$$, '42501', 'permission denied for table push_tokens', 'cliente: UPDATE di app verso staff -> 42501');
reset role;
select is((select app from public.push_tokens where id = '00000000-0000-0000-0011-000000000004'), 'staff', 'il token dell''admin conserva app=staff');
select is((select string_agg(token || ':' || app, ',' order by token) from public.push_tokens where token like 'tok-%-%' and token not like 'tok-c1-new'),
  'tok-ad-staff:staff,tok-e1-cust:customer,tok-e1-staff:staff', 'solo i token ammessi sono stati registrati (con il loro app)');
set local role authenticated;

-- register_push_token / unregister_push_token (tablet condivisi: il token è del dispositivo)
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select lives_ok($$select public.register_push_token('tok-shared', 'android', 'customer')$$, 'c1 registra tok-shared via RPC');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select lives_ok($$select public.register_push_token('tok-shared', 'ios', 'customer')$$, 'c2 registra lo stesso token (stesso dispositivo, altro utente)');
reset role;
select is((select string_agg(right(user_id::text, 2) || '|' || platform || '|' || app || '|' || marketing_consent, ',') from public.push_tokens where token = 'tok-shared'),
  'c2|ios|customer|false', 'la proprietà del token passa a c2 (una sola riga, platform/app aggiornati, consenso false)');
update public.push_tokens set marketing_consent = true where token = 'tok-shared'; -- FIXTURE: consenso concesso con set_marketing_consent (0020)
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select lives_ok($$select public.register_push_token('tok-shared', 'ios', 'customer')$$, 'c2 riregistra il proprio token senza consenso (NULL)');
select is((select marketing_consent from public.push_tokens where token = 'tok-shared'), true, 'stesso proprietario e consenso NULL: il consenso true resta');
select lives_ok($$select public.register_push_token('tok-shared', 'ios', 'customer', false)$$, 'c2 riregistra con consenso false esplicito');
select is((select marketing_consent from public.push_tokens where token = 'tok-shared'), false, 'consenso false esplicito: revocato');
select throws_ok($$select public.register_push_token('tok-shared', 'ios', 'customer', true)$$, 'P0001', 'invalid_request', 'consenso true esplicito -> invalid_request (0020: si concede solo con set_marketing_consent)');
select is((select marketing_consent from public.push_tokens where token = 'tok-shared'), false, 'consenso true rifiutato: resta false');
reset role;
update public.push_tokens set marketing_consent = true where token = 'tok-shared'; -- FIXTURE: consenso concesso con set_marketing_consent (0020)
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok($$select public.register_push_token('tok-e1', 'android', 'staff')$$, 'P0001', 'forbidden', 'cliente: register_push_token app=staff -> forbidden');
select throws_ok($$select public.register_push_token('tok-c1-rider', 'android', 'rider')$$, 'P0001', 'forbidden', 'cliente: register_push_token app=rider -> forbidden');
select throws_ok($$select public.register_push_token('tok-shared', 'android', 'staff')$$, 'P0001', 'forbidden', 'cliente: non può prendersi un token esistente come staff');
select throws_ok($$select public.register_push_token('tok-e1', 'android', 'customer')$$, 'P0001', 'forbidden', 'cliente: il token staff di un tablet registrato come customer -> forbidden (l''app di un token non cambia)');
select throws_ok($$select public.register_push_token('tok-ad', 'web', 'customer', false)$$, 'P0001', 'forbidden', 'cliente: anche il token staff dell''admin come customer -> forbidden');
select throws_ok($$select public.register_push_token('   ', 'android', 'customer')$$, 'P0001', 'invalid_request', 'register_push_token: token di soli spazi -> invalid_request');
select throws_ok(format('select public.register_push_token(%L, %L, %L)', E' \t ', 'android', 'customer'), 'P0001', 'invalid_request', 'register_push_token: token di soli spazi e tab -> invalid_request');
select lives_ok($$select public.register_push_token(' tok-spazi ', 'android', 'customer')$$, 'register_push_token: token con spazi attorno accettato');
select throws_ok(format('select public.register_push_token(%L, %L, %L)', t, p, a), 'P0001', 'invalid_request', 'register_push_token: ' || d || ' -> invalid_request')
  from (values ('', 'android', 'customer', 'token vuoto'), (repeat('k', 4097), 'android', 'customer', 'token di 4097 caratteri'), (null, 'android', 'customer', 'token null'),
               ('tok-v1', 'symbian', 'customer', 'platform non valida'), ('tok-v2', null, 'customer', 'platform null'),
               ('tok-v3', 'android', 'pos', 'app non valida'), ('tok-v4', 'android', null, 'app null')) v(t, p, a, d);
select lives_ok(format('select public.register_push_token(%L, %L, %L)', repeat('q', 4096), 'web', 'customer'), 'register_push_token: token di 4096 caratteri ok');
select lives_ok(format('select public.unregister_push_token(%L)', repeat('q', 4096)), 'unregister_push_token del proprio token di 4096 caratteri');
reset role;
select is((select right(user_id::text, 2) || '|' || app from public.push_tokens where token = 'tok-e1'), 'e1|staff', 'dopo i forbidden il token staff di e1 è invariato (user_id e app)');
select is((select right(user_id::text, 2) || '|' || app || '|' || marketing_consent from public.push_tokens where token = 'tok-ad'), 'ad|staff|false', 'dopo il forbidden il token staff dell''admin è invariato');
select is((select count(*) from public.push_tokens where token = ' tok-spazi ' and user_id = '00000000-0000-0000-0001-0000000000c1'), 1::bigint, 'il token è salvato così com''è (nessun trim)');
delete from public.push_tokens where token = ' tok-spazi ';
select is((select right(user_id::text, 2) || '|' || app from public.push_tokens where token = 'tok-shared'), 'c2|customer', 'dopo i forbidden tok-shared è invariato');
select is((select count(*) from public.push_tokens where token like 'tok-v%' or token = 'tok-c1-rider' or token = repeat('q', 4096)), 0::bigint, 'nessun token non valido registrato; quello di 4096 caratteri cancellato dal proprietario');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok($$select public.register_push_token('tok-shared', 'android', 'staff')$$, 'P0001', 'forbidden', 'staff: un token dell''app cliente registrato come staff -> forbidden (l''app non cambia)');
reset role;
select is((select right(user_id::text, 2) || '|' || app || '|' || marketing_consent from public.push_tokens where token = 'tok-shared'), 'c2|customer|true', 'dopo il forbidden tok-shared è invariato');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok($$select public.register_push_token('tok-shared', 'android', 'customer')$$, 'e1 usa l''app cliente sullo stesso dispositivo: prende tok-shared come customer');
reset role;
select is((select right(user_id::text, 2) || '|' || app || '|' || marketing_consent from public.push_tokens where token = 'tok-shared'), 'e1|customer|false',
  'tok-shared ora è di e1 (customer); il nuovo proprietario non eredita il consenso (NULL -> false)');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select lives_ok($$select public.unregister_push_token('tok-shared')$$, 'c2: unregister di un token ora di un altro: nessun errore');
select lives_ok($$select public.unregister_push_token('tok-c2')$$, 'c2: unregister del proprio token');
select lives_ok($$select public.unregister_push_token('tok-inesistente')$$, 'c2: unregister di un token inesistente: nessun errore');
reset role;
select is((select string_agg(token || ':' || right(user_id::text, 2), ',' order by token) from public.push_tokens where token in ('tok-shared', 'tok-c2', 'tok-c1-new')),
  'tok-c1-new:c1,tok-shared:e1', 'unregister: cancellata solo la riga di c2; tok-shared (di e1) e il token di c1 intatti');
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok($$select public.register_push_token('tok-nouid', 'android', 'customer')$$, 'P0001', 'not_authenticated', 'register_push_token senza utente -> not_authenticated');
select throws_ok($$select public.unregister_push_token('tok-shared')$$, 'P0001', 'not_authenticated', 'unregister_push_token senza utente -> not_authenticated');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';

-- anon
set local role anon;
set local request.jwt.claim.sub = '';
select throws_ok($$select public.can_register_push_app('customer')$$, '42501', 'permission denied for function can_register_push_app', 'anon: EXECUTE su can_register_push_app -> 42501');
select throws_ok($$select public.register_push_token('tok-anon2', 'android', 'customer')$$, '42501', 'permission denied for function register_push_token', 'anon: register_push_token -> 42501');
select throws_ok($$select public.unregister_push_token('tok-c1-new')$$, '42501', 'permission denied for function unregister_push_token', 'anon: unregister_push_token -> 42501');
select throws_ok($$select count(*) from public.push_tokens$$, '42501', 'permission denied for table push_tokens', 'anon: SELECT su push_tokens -> 42501');
select throws_ok($$insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c1', 'tok-anon', 'ios', 'customer')$$, '42501', 'permission denied for table push_tokens', 'anon: INSERT su push_tokens -> 42501');
reset role;
select is(test_h.n_tok('token in (''tok-forged'', ''tok-admin-forged'', ''tok-anon'', ''tok-bad'')'), 0::bigint, 'nessun token non autorizzato inserito');

-- cambio di ruolo: chi non è più staff/admin perde i token staff (e rider), tiene i customer
insert into public.push_tokens (user_id, token, platform, app) values ('00000000-0000-0000-0001-0000000000c3', 'tok-c3-rider', 'android', 'rider');
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000ad';
select is((select string_agg(token, ',' order by token) from public.push_tokens where user_id = '00000000-0000-0000-0001-0000000000ad'), 'tok-ad,tok-ad-staff', 'admin -> staff: i token staff restano');
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0001-0000000000ad';
select is((select string_agg(token, ',' order by token) from public.push_tokens where user_id = '00000000-0000-0000-0001-0000000000ad'), 'tok-ad,tok-ad-staff', 'staff -> admin: i token staff restano');
update public.profiles set role = 'customer' where id = '00000000-0000-0000-0001-0000000000e1';
select is((select string_agg(token || ':' || app, ',' order by token) from public.push_tokens where user_id = '00000000-0000-0000-0001-0000000000e1'), 'tok-e1-cust:customer,tok-shared:customer',
  'staff -> customer: cancellati i token staff, restano quelli customer');
update public.profiles set full_name = 'X' where id = '00000000-0000-0000-0001-0000000000c3';
select is(test_h.n_tok('token = ''tok-c3-rider'''), 1::bigint, 'update di altre colonne del profilo: il trigger non scatta');
update public.profiles set role = 'customer' where id = '00000000-0000-0000-0001-0000000000c3';
select is((select string_agg(token || ':' || app, ',' order by token) from public.push_tokens where user_id = '00000000-0000-0000-0001-0000000000c3' and token like 'tok-c3%'), 'tok-c3:customer',
  'ruolo diverso da rider: i token rider vengono cancellati, quelli customer restano');

-- cascata
delete from public.locations where id = '00000000-0000-0000-0002-000000000002';
select is(test_h.n_news('id in (''00000000-0000-0000-0010-000000000004'', ''00000000-0000-0000-0010-000000000006'')'), 0::bigint, 'cancellando una sede si cancellano le sue novità');
select is(test_h.n_news('id in (''00000000-0000-0000-0010-000000000001'', ''00000000-0000-0000-0010-000000000002'', ''00000000-0000-0000-0010-000000000003'', ''00000000-0000-0000-0010-000000000005'')'), 4::bigint, 'le novità senza sede o di altre sedi restano');
delete from auth.users where id = '00000000-0000-0000-0001-0000000000c3';
select is(test_h.n_tok('user_id = ''00000000-0000-0000-0001-0000000000c3'''), 0::bigint, 'cancellando l''utente si cancellano i suoi token');
select is(test_h.n_tok('user_id = ''00000000-0000-0000-0001-0000000000c1'''), 1::bigint, 'i token degli altri utenti restano');

select * from finish();
rollback;
