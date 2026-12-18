begin;
create extension if not exists pgtap;
create extension if not exists pgrowlocks; -- solo per verificare il blocco della riga del profilo
select plan(177);

-- ===========================================================================
-- Fixture (superutente). Prefissi UUID: 0001 utenti, 0002 sedi, 0003 prodotti,
-- 0004 opzioni, 0005 gruppi, 0007 categorie, 0008 premi, 0009 chiavi di idempotenza.
-- pgTAP gira in UNA transazione: now() è fisso. Gli ordini nascono solo da place_order.
-- ===========================================================================
insert into public.locations (id, name, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes) values
  ('00000000-0000-0000-0002-000000000001', 'Lequile', '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true, true, 2.00, 30);
insert into public.categories (id, name) values
  ('00000000-0000-0000-0007-000000000001', 'Panini'),
  ('00000000-0000-0000-0007-000000000002', 'Contorni');
insert into public.products (id, category_id, name, base_price) values
  ('00000000-0000-0000-0003-000000000001', '00000000-0000-0000-0007-000000000001', 'Bacon Burger', 8.00),
  ('00000000-0000-0000-0003-000000000002', '00000000-0000-0000-0007-000000000002', 'Patatine', 2.50),
  ('00000000-0000-0000-0003-000000000003', '00000000-0000-0000-0007-000000000001', 'Costoso', 999999.99),
  ('00000000-0000-0000-0003-000000000004', '00000000-0000-0000-0007-000000000001', 'Effimero', 5.00);
insert into public.location_products (location_id, product_id) values
  ('00000000-0000-0000-0002-000000000001', '00000000-0000-0000-0003-000000000001'),
  ('00000000-0000-0000-0002-000000000001', '00000000-0000-0000-0003-000000000002'),
  ('00000000-0000-0000-0002-000000000001', '00000000-0000-0000-0003-000000000003'),
  ('00000000-0000-0000-0002-000000000001', '00000000-0000-0000-0003-000000000004');
insert into public.option_groups (id, product_id, name, min_select, max_select) values
  ('00000000-0000-0000-0005-000000000001', '00000000-0000-0000-0003-000000000001', 'Extra', 0, 3);
insert into public.options (id, group_id, name, extra_price) values
  ('00000000-0000-0000-0004-000000000001', '00000000-0000-0000-0005-000000000001', 'bacon', 1.50),
  ('00000000-0000-0000-0004-000000000002', '00000000-0000-0000-0005-000000000001', 'uovo', 1.00);

-- c1 accrediti, c2 riscatti, c3 senza movimenti, c4 blocco del profilo, c5 cancellato, ad admin
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0001-0000000000c1', 'c1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000c2', 'c2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000c3', 'c3@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000c4', 'c4@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000c5', 'c5@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000ad', 'ad@x.it', '{}');
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0001-0000000000ad';

insert into public.rewards (id, name, points_cost, active) values
  ('00000000-0000-0000-0008-000000000001', 'Bibita in omaggio', 100, true),
  ('00000000-0000-0000-0008-000000000002', 'Premio inattivo', 50, false),
  ('00000000-0000-0000-0008-000000000003', 'Premio costoso', 1000, true),
  ('00000000-0000-0000-0008-000000000004', 'Caffè', 5, true);

-- ---------------------------------------------------------------------------
-- Helper di test (schema della transazione, annullato col rollback)
-- ---------------------------------------------------------------------------
create schema test_h;
grant usage on schema test_h to authenticated, anon;

create function test_h.k(n int) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0009-' || lpad(n::text, 12, '0'))::uuid $$;

create function test_h.line(p uuid, q int default 1, opts uuid[] default '{}') returns jsonb
language sql immutable as $$
  select jsonb_build_object('product_id', p, 'quantity', q, 'option_ids', to_jsonb(opts))
$$;

-- ordine n come utente corrente (role/sub impostati dal chiamante), asap a Lequile
create function test_h.po(n int, p_items jsonb, p_type text default 'pickup', p_reward uuid default null) returns uuid
language sql as $$
  select public.place_order(test_h.k(n), '00000000-0000-0000-0002-000000000001', p_type::public.order_type, 'asap',
    null, '333 1234567', null, 'Via Roma 1', null, p_items, p_reward)
$$;

-- letture da superutente (security definer): ignorano RLS e privilegi del ruolo corrente
create function test_h.oid(n int) returns uuid language sql stable security definer as
$$ select id from public.orders where idempotency_key = test_h.k(n) $$;
create function test_h.st(n int) returns text language sql stable security definer as
$$ select status::text from public.orders where idempotency_key = test_h.k(n) $$;
-- delta dell'unica riga (ordine n, motivo); null se assente
create function test_h.led(n int, p_reason text) returns int language sql stable security definer as
$$ select delta from public.loyalty_ledger where order_id = test_h.oid(n) and reason = p_reason $$;
create function test_h.nled(n int, p_reason text) returns bigint language sql stable security definer as
$$ select count(*) from public.loyalty_ledger where order_id = test_h.oid(n) and reason = p_reason $$;
create function test_h.nled_order(n int) returns bigint language sql stable security definer as
$$ select count(*) from public.loyalty_ledger where order_id = test_h.oid(n) $$;
create function test_h.nled_all() returns bigint language sql stable security definer as
$$ select count(*) from public.loyalty_ledger $$;
create function test_h.nled_user(p uuid) returns bigint language sql stable security definer as
$$ select count(*) from public.loyalty_ledger where user_id = p $$;
create function test_h.nled_not_user(p uuid) returns bigint language sql stable security definer as
$$ select count(*) from public.loyalty_ledger where user_id is distinct from p $$;
create function test_h.bal(p uuid) returns int language sql stable security definer as
$$ select coalesce(sum(delta), 0)::int from public.loyalty_ledger where user_id = p $$;
create function test_h.nrewards(p_only_active boolean) returns bigint language sql stable security definer as
$$ select count(*) from public.rewards where active or not p_only_active $$;
create function test_h.nrules() returns bigint language sql stable security definer as
$$ select count(*) from public.loyalty_rules $$;
-- etichetta di fixture: punti dati da superutente (nessun ordine)
create function test_h.give(p uuid, n int) returns void language sql security definer as
$$ insert into public.loyalty_ledger (user_id, order_id, delta, reason) values (p, null, n, 'order_earn') $$;
-- una sola regola attiva (le precedenti disattivate)
create function test_h.set_rule(p_mode text, p_ppu numeric, p_cats uuid[]) returns void language plpgsql security definer as $$
begin
  update public.loyalty_rules set active = false where active;
  insert into public.loyalty_rules (mode, points_per_unit, category_ids, active) values (p_mode, p_ppu, p_cats, true);
end $$;
create function test_h.no_rule() returns void language sql security definer as
$$ update public.loyalty_rules set active = false where active $$;
-- porta l'ordine allo stato p_to come admin (accept_order + set_order_status) e ripristina il sub
create function test_h.advance(p_order uuid, p_to text) returns void language plpgsql as $$
declare
  v_prev text := current_setting('request.jwt.claim.sub', true);
  v_type text;
  s text;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0001-0000000000ad', true);
  select o.type::text into v_type from public.orders o where o.id = p_order;
  perform public.accept_order(p_order, now() + interval '1 hour');
  if p_to <> 'accettato' then
    foreach s in array case when v_type = 'delivery'
                            then array['in_preparazione','pronto','in_consegna','completato']
                            else array['in_preparazione','pronto','completato'] end loop
      perform public.set_order_status(p_order, s::public.order_status);
      exit when s = p_to;
    end loop;
  end if;
  perform set_config('request.jwt.claim.sub', coalesce(v_prev, ''), true);
end $$;
-- sorgente di una funzione senza commenti
create function test_h.src(f text) returns text language sql stable as $$
  select regexp_replace(regexp_replace(prosrc, '/\*.*?\*/', '', 'g'), '--[^\n]*', '', 'g') from pg_proc where oid = f::regprocedure
$$;

grant execute on all functions in schema test_h to authenticated, anon;

-- ===========================================================================
-- Catalogo
-- ===========================================================================
select has_table('public', t, 'tabella ' || t) from unnest(array['loyalty_rules','rewards','loyalty_ledger']) t;
select is((select count(*) from pg_class where oid in ('public.loyalty_rules'::regclass, 'public.rewards'::regclass, 'public.loyalty_ledger'::regclass) and relrowsecurity),
  3::bigint, 'RLS abilitata su loyalty_rules, rewards, loyalty_ledger');

-- Le tre funzioni ridefinite: stessa firma (nessun overload nuovo), stessi attributi e grant di 0003/0004.
-- Valori attesi: quelli prodotti da 0003/0004 (letti dal catalogo prima di 0005) e, in modo relazionale,
-- uguali a quelli di funzioni sorelle che 0005 non tocca (cancel_order, queue_order_notification).
-- (0011 ha poi cambiato la firma di place_order: i riferimenti usano quella nuova a 15 parametri.)
select is((select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname = f), 1::bigint, f || ': una sola funzione (nessun overload)')
  from unnest(array['place_order', 'set_order_status', 'apply_order_cancel']) f;
select is((select pronargdefaults::int from pg_proc where oid = 'public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)'::regprocedure),
  6, 'place_order: p_reward_id, i 4 parametri aggiunti da 0011 (nome, note, coordinate) e p_zone_id (0021) con default');
select is((select prorettype::regtype::text from pg_proc where oid = 'public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)'::regprocedure),
  'uuid', 'place_order restituisce uuid');
select is((select proacl::text from pg_proc where oid = f::regprocedure), a, f || ': proacl come prima di 0005')
  from (values ('public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)', '{postgres=X/postgres,authenticated=X/postgres}'),
               ('public.set_order_status(uuid,public.order_status)', '{postgres=X/postgres,authenticated=X/postgres}'),
               ('public.apply_order_cancel(uuid)', '{postgres=X/postgres}')) v(f, a);
select is((select proacl from pg_proc where oid = f::regprocedure), (select proacl from pg_proc where oid = s::regprocedure), f || ': proacl uguale a ' || s)
  from (values ('public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)', 'public.cancel_order(uuid)'),
               ('public.set_order_status(uuid,public.order_status)', 'public.cancel_order(uuid)'),
               ('public.apply_order_cancel(uuid)', 'public.queue_order_notification(uuid,text)')) v(f, s);
select is((select prosecdef::text || '|' || proconfig::text || '|' || provolatile::text || '|' || proowner::regrole::text || '|' || proparallel::text || '|' || proisstrict::text || '|' || prolang::text
             from pg_proc where oid = f::regprocedure),
          (select prosecdef::text || '|' || proconfig::text || '|' || provolatile::text || '|' || proowner::regrole::text || '|' || proparallel::text || '|' || proisstrict::text || '|' || prolang::text
             from pg_proc where oid = 'public.cancel_order(uuid)'::regprocedure),
  f || ': prosecdef/proconfig/volatilità/owner/parallel/strict/linguaggio come cancel_order (0004)')
  from unnest(array['public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)',
    'public.set_order_status(uuid,public.order_status)', 'public.apply_order_cancel(uuid)']) f;
select is((select prosecdef::text || '|' || proconfig::text || '|' || provolatile::text from pg_proc where oid = 'public.cancel_order(uuid)'::regprocedure),
  'true|{"search_path=\"\""}|v', 'riferimento: cancel_order security definer, search_path vuoto, volatile');

-- funzioni nuove
select ok((select prosecdef and 'search_path=""' = any(proconfig) from pg_proc where oid = f::regprocedure), f || ': security definer e search_path vuoto')
  from unnest(array['public.accrue_order_points(uuid)', 'public.loyalty_balance(uuid)']) f;
select ok((select proacl is not null from pg_proc where oid = 'public.accrue_order_points(uuid)'::regprocedure)
      and not exists (select 1 from pg_proc p, aclexplode(p.proacl) a where p.oid = 'public.accrue_order_points(uuid)'::regprocedure and a.grantee = 0)
      and not has_function_privilege('anon', 'public.accrue_order_points(uuid)', 'execute')
      and not has_function_privilege('authenticated', 'public.accrue_order_points(uuid)', 'execute')
      and not has_function_privilege('service_role', 'public.accrue_order_points(uuid)', 'execute'),
  'accrue_order_points non eseguibile da public/anon/authenticated/service_role');
select ok((select proacl is not null from pg_proc where oid = 'public.loyalty_balance(uuid)'::regprocedure)
      and not exists (select 1 from pg_proc p, aclexplode(p.proacl) a where p.oid = 'public.loyalty_balance(uuid)'::regprocedure and a.grantee = 0)
      and not has_function_privilege('anon', 'public.loyalty_balance(uuid)', 'execute')
      and has_function_privilege('authenticated', 'public.loyalty_balance(uuid)', 'execute'),
  'loyalty_balance eseguibile solo da authenticated (non anon, non PUBLIC)');
select is((select prorettype::regtype::text from pg_proc where oid = 'public.loyalty_balance(uuid)'::regprocedure), 'integer', 'loyalty_balance restituisce int');

-- privilegi sulle tabelle
select ok(not has_table_privilege('anon', t, 'select,insert,update,delete,truncate,references,trigger'), 'anon senza privilegi su ' || t)
  from unnest(array['public.loyalty_rules', 'public.loyalty_ledger']) t;
select ok(has_table_privilege('anon', 'public.rewards', 'select')
      and not has_table_privilege('anon', 'public.rewards', 'insert,update,delete,truncate,references,trigger'), 'anon: solo SELECT su rewards');
select ok(has_table_privilege('authenticated', 'public.loyalty_ledger', 'select')
      and not has_table_privilege('authenticated', 'public.loyalty_ledger', 'insert,update,delete,truncate,references,trigger'),
  'authenticated: solo SELECT su loyalty_ledger');
select is((select count(*) from pg_policies where schemaname = 'public' and tablename = 'loyalty_ledger' and cmd <> 'SELECT'), 0::bigint,
  'nessuna policy di scrittura su loyalty_ledger');

-- place_order: il saldo si legge DOPO il blocco FOR UPDATE del profilo (sorgente senza commenti)
select ok((select regexp_instr(test_h.src(f), 'from\s+public\.profiles\s[^;]*for\s+update') > 0
              and regexp_instr(test_h.src(f), 'public\.loyalty_ledger') > regexp_instr(test_h.src(f), 'from\s+public\.profiles\s[^;]*for\s+update')),
  'place_order: blocco del profilo prima di ogni accesso a loyalty_ledger')
  from (values ('public.place_order(uuid,uuid,public.order_type,public.time_mode,timestamptz,text,text,text,text,jsonb,uuid,text,text,double precision,double precision,uuid)')) v(f);

-- ===========================================================================
-- Vincoli (superutente)
-- ===========================================================================
-- Indipendenza dal seed: nessuna regola preesistente (il seed ne aggiunge una attiva)
delete from public.loyalty_rules;
select is((select count(*) from public.loyalty_rules), 0::bigint, 'nessuna regola preesistente: il test parte da zero');
select lives_ok($$insert into public.loyalty_rules (mode, points_per_unit, active) values ('per_euro', 1000, false)$$, 'points_per_unit 1000: ok');
select throws_ok($$insert into public.loyalty_rules (mode, points_per_unit, active) values ('per_euro', 1000.01, false)$$, '23514', null, 'points_per_unit 1000,01 -> 23514');
select throws_ok($$insert into public.loyalty_rules (mode, points_per_unit, active) values ('per_euro', 1e9, false)$$, '23514', null, 'points_per_unit 1e9 -> 23514');
select throws_ok($$insert into public.loyalty_rules (mode, points_per_unit, active) values ('per_euro', 0, false)$$, '23514', null, 'points_per_unit 0 -> 23514');
select throws_ok($$insert into public.loyalty_rules (mode, points_per_unit, active) values ('per_euro', -1, false)$$, '23514', null, 'points_per_unit negativo -> 23514');
select throws_ok($$insert into public.loyalty_rules (mode, points_per_unit, active) values ('a_caso', 1, false)$$, '23514', null, 'mode sconosciuto -> 23514');
select throws_ok($$insert into public.loyalty_rules (mode, points_per_unit, category_ids, active) values ('per_item', 1, '{}', false)$$, '23514', null, 'category_ids vuoto -> 23514');
select lives_ok($$insert into public.loyalty_rules (mode, points_per_unit, category_ids, active) values ('per_item', 1, '{00000000-0000-0000-0007-000000000001}', false)$$, 'category_ids con una categoria: ok');
select lives_ok($$insert into public.loyalty_rules (mode, points_per_unit, active) values ('per_item', 2, false)$$, 'più regole inattive: ok');
select is((select active from public.loyalty_rules where points_per_unit = 2), false, 'active esplicito false salvato');
select lives_ok($$insert into public.loyalty_rules (mode, points_per_unit) values ('per_euro', 1)$$, 'prima regola attiva (active di default true): ok');
select throws_ok($$insert into public.loyalty_rules (mode, points_per_unit, active) values ('per_item', 3, true)$$, '23505', null, 'seconda regola attiva -> 23505');
select throws_ok($$update public.loyalty_rules set active = true where points_per_unit = 2$$, '23505', null, 'riattivare una seconda regola -> 23505');
select test_h.no_rule();

select lives_ok($$insert into public.rewards (name, points_cost, active) values ('Max', 1000000, false)$$, 'points_cost 1000000: ok');
select throws_ok($$insert into public.rewards (name, points_cost, active) values ('Troppo', 1000001, false)$$, '23514', null, 'points_cost 1000001 -> 23514');
select throws_ok($$insert into public.rewards (name, points_cost, active) values ('Zero', 0, false)$$, '23514', null, 'points_cost 0 -> 23514');
select throws_ok($$insert into public.rewards (name, points_cost, active) values ('', 10, false)$$, '23514', null, 'rewards.name vuoto -> 23514');
select throws_ok($$insert into public.rewards (name, points_cost, active) values ('   ', 10, false)$$, '23514', null, 'rewards.name solo spazi -> 23514');
select throws_ok($$insert into public.rewards (name, points_cost, active) values (repeat('x', 101), 10, false)$$, '23514', null, 'rewards.name di 101 caratteri -> 23514');
select lives_ok($$insert into public.rewards (name, points_cost, active) values (repeat('x', 100), 10, false)$$, 'rewards.name di 100 caratteri: ok');
select is((select active from public.rewards where id = '00000000-0000-0000-0008-000000000001'), true, 'rewards.active salvato');
select is((select column_default from information_schema.columns where table_schema = 'public' and table_name = 'rewards' and column_name = 'active'), 'true', 'rewards.active default true');
select throws_ok($$insert into public.loyalty_ledger (user_id, delta, reason) values ('00000000-0000-0000-0001-0000000000c3', 1, 'regalo')$$, '23514', null, 'reason sconosciuto -> 23514');
select throws_ok($$insert into public.loyalty_ledger (user_id, delta, reason) values ('00000000-0000-0000-0001-0000000000c3', 0, 'order_earn')$$, '23514', null, 'delta 0 -> 23514');
select throws_ok($$insert into public.loyalty_ledger (user_id, delta, reason) values (null, 1, 'order_earn')$$, '23502', null, 'user_id obbligatorio');

-- ===========================================================================
-- Accredito (cliente c1; l'admin porta gli ordini a completato)
-- ===========================================================================
select test_h.set_rule('per_euro', 1, null);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';

-- per_euro 1 punto/€: subtotale 10,50 (8,00 + 1,50 + 1,00), consegna 2,00, totale 12,50 -> 10 punti
select lives_ok($$select test_h.po(1, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001', 1,
  array['00000000-0000-0000-0004-000000000001','00000000-0000-0000-0004-000000000002']::uuid[])), 'delivery')$$, 'ordine 1 (delivery, 12,50)');
select is((select subtotal || '/' || total from public.orders where id = test_h.oid(1)), '10.50/12.50', 'ordine 1: subtotale 10,50, totale 12,50');
select test_h.advance(test_h.oid(1), 'in_consegna');
select is(test_h.nled_order(1), 0::bigint, 'nessun accredito prima di completato');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok(format('select public.set_order_status(%L, ''completato'')', test_h.oid(1)), 'ordine 1 completato');
select is(test_h.led(1, 'order_earn'), 10, 'per_euro: floor(10,50 × 1) = 10 (arrotondamento per difetto, consegna esclusa)');
select is((select user_id from public.loyalty_ledger where order_id = test_h.oid(1)), '00000000-0000-0000-0001-0000000000c1'::uuid, 'accredito al cliente dell''ordine');

-- completato ripetuto, annullo di completato: un solo accredito, registro invariato
select throws_ok(format('select public.set_order_status(%L, ''completato'')', test_h.oid(1)), 'P0001', 'invalid_transition', 'completato due volte -> invalid_transition');
select throws_ok(format('select public.cancel_order(%L)', test_h.oid(1)), 'P0001', 'invalid_transition', 'cancel_order su completato -> invalid_transition');
select throws_ok(format('select public.set_order_status(%L, ''annullato'')', test_h.oid(1)), 'P0001', 'invalid_transition', 'set_order_status annullato su completato -> invalid_transition');
reset role;
select lives_ok(format('select public.accrue_order_points(%L)', test_h.oid(1)), 'accrue_order_points ripetuto (superutente): nessun errore');
select is(test_h.nled_order(1)::text || '/' || test_h.led(1, 'order_earn'), '1/10', 'un solo accredito, invariato; nessuno storno su completato');
select is(test_h.st(1), 'completato', 'ordine 1 resta completato');

-- per_item 5 punti, category_ids = [Panini]: 2 panini + 1 contorno -> 10
select test_h.set_rule('per_item', 5, '{00000000-0000-0000-0007-000000000001}');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select test_h.po(2, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001', 2), test_h.line('00000000-0000-0000-0003-000000000002', 1)));
select test_h.advance(test_h.oid(2), 'completato');
select is(test_h.led(2, 'order_earn'), 10, 'per_item 5, solo Panini: 2 panini + 1 contorno -> 10');

-- per_item 5, category_ids null: tutte le righe -> 15
select test_h.set_rule('per_item', 5, null);
select test_h.po(3, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001', 2), test_h.line('00000000-0000-0000-0003-000000000002', 1)));
select test_h.advance(test_h.oid(3), 'completato');
select is(test_h.led(3, 'order_earn'), 15, 'per_item 5, tutte le categorie -> 15');

-- prodotto cancellato dopo l'ordine: la riga conta solo con category_ids null
select test_h.set_rule('per_item', 1, '{00000000-0000-0000-0007-000000000001,00000000-0000-0000-0007-000000000002}');
select test_h.po(4, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000004', 1), test_h.line('00000000-0000-0000-0003-000000000002', 1)));
select test_h.po(5, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000004', 1), test_h.line('00000000-0000-0000-0003-000000000002', 1)));
reset role;
delete from public.products where id = '00000000-0000-0000-0003-000000000004';
select is((select count(*) from public.order_items where order_id in (test_h.oid(4), test_h.oid(5)) and product_id is null and product_name = 'Effimero'), 2::bigint,
  'righe del prodotto cancellato conservate con product_id null');
select test_h.advance(test_h.oid(4), 'completato');
select is(test_h.led(4, 'order_earn'), 1, 'prodotto cancellato non conta con category_ids impostato (Panini+Contorni) -> 1');
select test_h.set_rule('per_item', 1, null);
select test_h.advance(test_h.oid(5), 'completato');
select is(test_h.led(5, 'order_earn'), 2, 'prodotto cancellato conta con category_ids null -> 2');

-- le righe premio non generano punti (per_item 1, tutte le categorie: 1 panino + premio -> 1)
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select lives_ok($$select test_h.po(6, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001', 1)), p_reward => '00000000-0000-0000-0008-000000000004')$$,
  'ordine 6 con premio Caffè');
select test_h.advance(test_h.oid(6), 'completato');
select is(test_h.led(6, 'order_earn'), 1, 'riga premio esclusa dall''accredito');

-- nessuna regola attiva -> nessun movimento
select test_h.no_rule();
select test_h.po(7, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002', 1)));
select test_h.advance(test_h.oid(7), 'completato');
select is(test_h.nled_order(7), 0::bigint, 'nessuna regola attiva -> nessuna riga');

-- regola cambiata tra ordine e completamento: vale quella attiva al completamento
select test_h.set_rule('per_euro', 1, null);
select test_h.po(8, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002', 2)));
select test_h.set_rule('per_item', 3, null);
select test_h.advance(test_h.oid(8), 'completato');
select is(test_h.led(8, 'order_earn'), 6, 'regola al completamento (per_item 3 × 2 = 6, non per_euro 5)');

-- limite: 999999,99 € con 1000 punti/€ -> esattamente 1000000, senza errori
select test_h.set_rule('per_euro', 1000, null);
select lives_ok($$select test_h.po(9, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000003', 1)))$$, 'ordine 9 da 999999,99');
select lives_ok(format('select test_h.advance(%L, ''completato'')', test_h.oid(9)), 'ordine 9 completato senza errori');
select is(test_h.led(9, 'order_earn'), 1000000, 'accredito limitato a 1000000');
-- caso normale invariato dal limite: 2,50 × 1000 = 2500
select test_h.po(10, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002', 1)));
select test_h.advance(test_h.oid(10), 'completato');
select is(test_h.led(10, 'order_earn'), 2500, 'per_euro 1000: 2,50 -> 2500 (limite non interviene)');

-- punti arrotondati a 0 -> nessuna riga, nessun errore (2,50 × 0,1 = 0,25)
select test_h.set_rule('per_euro', 0.1, null);
select test_h.po(11, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002', 1)));
select lives_ok(format('select test_h.advance(%L, ''completato'')', test_h.oid(11)), 'ordine 11 completato con 0 punti');
select is(test_h.nled_order(11), 0::bigint, 'punti 0 -> nessuna riga');

-- ordine senza cliente (utente cancellato): completato senza accredito
select test_h.set_rule('per_euro', 1, null);
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c5';
select test_h.po(12, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002', 4)));
reset role;
delete from auth.users where id = '00000000-0000-0000-0001-0000000000c5';
select is((select user_id from public.orders where id = test_h.oid(12)), null, 'ordine 12 senza cliente');
select lives_ok(format('select test_h.advance(%L, ''completato'')', test_h.oid(12)), 'ordine senza cliente completato');
select is(test_h.nled_order(12), 0::bigint, 'ordine senza cliente -> nessun accredito');

-- per_euro con aggiunta E quantità 2: (8,00 + 1,50) × 2 = 19,00 (non 8,00 × 2 + 1,50), consegna 2,00 esclusa -> 19
select test_h.set_rule('per_euro', 1, null);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select lives_ok($$select test_h.po(13, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000001', 2,
  array['00000000-0000-0000-0004-000000000001']::uuid[])), 'delivery')$$, 'ordine 13 (delivery, 2 × panino con bacon)');
select is((select subtotal || '/' || total from public.orders where id = test_h.oid(13)), '19.00/21.00', 'ordine 13: subtotale 19,00, totale 21,00');
select test_h.advance(test_h.oid(13), 'completato');
select is(test_h.led(13, 'order_earn'), 19, 'per_euro: (8 + 1,5) × 2 = 19 punti, consegna esclusa');
reset role;

-- ===========================================================================
-- Riscatto (cliente c2; 120 punti di fixture)
-- ===========================================================================
select test_h.give('00000000-0000-0000-0001-0000000000c2', 120);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select is(public.loyalty_balance('00000000-0000-0000-0001-0000000000c2'), 120, 'c2: saldo 120');

select throws_ok($$select test_h.po(20, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_reward => '00000000-0000-0000-0008-000000000003')$$,
  'P0001', 'insufficient_points', 'premio da 1000 con 120 punti -> insufficient_points');
select throws_ok($$select test_h.po(21, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_reward => '00000000-0000-0000-0008-0000000000ff')$$,
  'P0001', 'invalid_reward', 'premio inesistente -> invalid_reward');
select throws_ok($$select test_h.po(22, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_reward => '00000000-0000-0000-0008-000000000002')$$,
  'P0001', 'invalid_reward', 'premio inattivo -> invalid_reward');
select throws_ok($$select test_h.po(23, '[]'::jsonb, p_reward => '00000000-0000-0000-0008-000000000001')$$,
  'P0001', 'empty_order', 'solo premio senza righe normali -> empty_order');
select is((select count(*) from public.orders where user_id = '00000000-0000-0000-0001-0000000000c2'), 0::bigint, 'nessun ordine creato dai tentativi falliti');
select is(test_h.bal('00000000-0000-0000-0001-0000000000c2'), 120, 'saldo invariato dopo i tentativi falliti');

select lives_ok($$select test_h.po(24, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_reward => '00000000-0000-0000-0008-000000000001')$$,
  'riscatto Bibita (100) con 120 punti');
select is(public.loyalty_balance('00000000-0000-0000-0001-0000000000c2'), 20, 'saldo ridotto di points_cost (120 -> 20)');
select is((select delta::text || '|' || reason || '|' || user_id::text from public.loyalty_ledger where order_id = test_h.oid(24)),
  '-100|reward_redeem|00000000-0000-0000-0001-0000000000c2', 'movimento -100 reward_redeem del cliente');
select is((select coalesce(product_id::text, 'null') || '|' || product_name || '|' || quantity || '|' || unit_price || '|' || is_reward || '|' || addons::text || '|' || removed_ingredients::text || '|' || position
  from public.order_items where order_id = test_h.oid(24) and is_reward),
  'null|Bibita in omaggio|1|0.00|true|[]|[]|2', 'riga premio: senza prodotto, nome premio, quantità 1, prezzo 0, nessuna aggiunta, posizione 2');
select is((select count(*) from public.order_items where order_id = test_h.oid(24)), 2::bigint, 'ordine 24: una riga normale + una riga premio');
select is((select subtotal || '/' || delivery_fee || '/' || total from public.orders where id = test_h.oid(24)), '2.50/0.00/2.50', 'totali non toccati dalla riga premio');

-- retry con la stessa chiave: stesso ordine, nessun secondo riscatto
select is(test_h.po(24, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_reward => '00000000-0000-0000-0008-000000000001'),
  test_h.oid(24), 'retry con la stessa chiave -> stesso ordine');
select is(test_h.nled(24, 'reward_redeem')::text || '/' || test_h.bal('00000000-0000-0000-0001-0000000000c2'), '1/20', 'retry: un solo riscatto, saldo 20');
select is((select count(*) from public.order_items where order_id = test_h.oid(24)), 2::bigint, 'retry: nessuna riga premio in più');

select throws_ok($$select test_h.po(25, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_reward => '00000000-0000-0000-0008-000000000001')$$,
  'P0001', 'insufficient_points', 'saldo 20 dopo il riscatto: secondo riscatto da 100 -> insufficient_points');
reset role;
select test_h.give('00000000-0000-0000-0001-0000000000c2', 80);
set local role authenticated;
select lives_ok($$select test_h.po(26, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_reward => '00000000-0000-0000-0008-000000000001')$$,
  'saldo uguale al costo (100): riscatto riuscito');
select is(test_h.bal('00000000-0000-0000-0001-0000000000c2'), 0, 'saldo 0 dopo il riscatto');

-- storno: cancel_order del cliente (ordine nuovo)
select lives_ok(format('select public.cancel_order(%L)', test_h.oid(24)), 'cliente annulla l''ordine 24 con premio');
select is(test_h.led(24, 'reward_refund'), 100, 'storno +100 (reward_refund)');
select is(test_h.bal('00000000-0000-0000-0001-0000000000c2'), 100, 'saldo ripristinato a 100');
select throws_ok(format('select public.cancel_order(%L)', test_h.oid(24)), 'P0001', 'forbidden', 'secondo annullo del cliente (ordine non più nuovo) -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok(format('select public.cancel_order(%L)', test_h.oid(24)), 'P0001', 'invalid_transition', 'secondo annullo dell''admin -> invalid_transition');
select throws_ok(format('select public.set_order_status(%L, ''annullato'')', test_h.oid(24)), 'P0001', 'invalid_transition', 'set_order_status annullato su annullato -> invalid_transition');
select is(test_h.nled(24, 'reward_refund')::text || '/' || test_h.bal('00000000-0000-0000-0001-0000000000c2'), '1/100', 'annullo ripetuto: un solo storno');

-- annullo di un ordine SENZA premio: nessuna riga reward_refund, saldo invariato
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select lives_ok($$select test_h.po(14, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')))$$, 'ordine 14 senza premio');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok(format('select public.cancel_order(%L)', test_h.oid(14)), 'admin annulla l''ordine 14 senza premio');
select is(test_h.st(14), 'annullato', 'ordine 14 annullato');
select is(test_h.nled_order(14)::text || '/' || test_h.bal('00000000-0000-0000-0001-0000000000c2'), '0/100', 'ordine senza premio annullato: nessuna riga di storno, saldo invariato');

-- storno: set_order_status(…, 'annullato') dello staff/admin su ordine accettato
select test_h.advance(test_h.oid(26), 'accettato');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok(format('select public.set_order_status(%L, ''annullato'')', test_h.oid(26)), 'admin annulla l''ordine 26 (accettato) con set_order_status');
select is(test_h.led(26, 'reward_refund'), 100, 'set_order_status annullato: storno +100');
select is(test_h.bal('00000000-0000-0000-0001-0000000000c2'), 200, 'saldo 200');

-- storno con l'importo originale anche se il costo del premio cambia dopo
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c2';
select lives_ok($$select test_h.po(27, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_reward => '00000000-0000-0000-0008-000000000001')$$,
  'ordine 27 con premio da 100');
reset role;
update public.rewards set points_cost = 300 where id = '00000000-0000-0000-0008-000000000001';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok(format('select public.cancel_order(%L)', test_h.oid(27)), 'admin annulla l''ordine 27');
select is(test_h.led(27, 'reward_refund'), 100, 'storno = importo riscattato (100), non il costo attuale (300)');
select is(test_h.bal('00000000-0000-0000-0001-0000000000c2'), 200, 'saldo 200 dopo riscatto e storno');
-- lo storno è idempotente anche a livello di registro (ordine riportato ad accettato da superutente)
reset role;
update public.orders set status = 'accettato' where id = test_h.oid(27);
set local role authenticated;
select lives_ok(format('select public.cancel_order(%L)', test_h.oid(27)), 'secondo annullo dopo ripristino forzato dello stato: nessun errore');
select is(test_h.nled(27, 'reward_refund')::text || '/' || test_h.bal('00000000-0000-0000-0001-0000000000c2'), '1/200', 'un solo storno anche dopo un secondo annullo');
reset role;
select throws_ok(format('insert into public.loyalty_ledger (user_id, order_id, delta, reason) values (%L, %L, 1, ''reward_refund'')',
  '00000000-0000-0000-0001-0000000000c2', test_h.oid(27)), '23505', null, 'unique (order_id, reason)');
select lives_ok(format('insert into public.loyalty_ledger (user_id, order_id, delta, reason) values (%L, null, 1, ''order_earn''), (%L, null, 1, ''order_earn'')',
  '00000000-0000-0000-0001-0000000000c3', '00000000-0000-0000-0001-0000000000c3'), 'righe senza ordine: nessun vincolo di unicità');

-- ===========================================================================
-- Blocco FOR UPDATE del profilo durante un riscatto (pgTAP è a sessione singola:
-- la doppia spesa concorrente non si prova qui, si verifica che il blocco sia preso)
-- ===========================================================================
select test_h.give('00000000-0000-0000-0001-0000000000c4', 100);
select is((select count(*) from pgrowlocks('public.profiles') r join public.profiles p on p.ctid = r.locked_row
  where p.id = '00000000-0000-0000-0001-0000000000c4'), 0::bigint, 'c4: profilo non bloccato prima del riscatto');
update public.rewards set points_cost = 100 where id = '00000000-0000-0000-0008-000000000001';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c4';
select lives_ok($$select test_h.po(30, jsonb_build_array(test_h.line('00000000-0000-0000-0003-000000000002')), p_reward => '00000000-0000-0000-0008-000000000001')$$,
  'c4: riscatto');
reset role;
select is((select r.modes from pgrowlocks('public.profiles') r join public.profiles p on p.ctid = r.locked_row
  where p.id = '00000000-0000-0000-0001-0000000000c4'), array['For Update']::text[], 'riscatto: riga del profilo del chiamante bloccata FOR UPDATE');

-- ===========================================================================
-- RLS e privilegi
-- ===========================================================================
-- istantanea (superutente) dei conteggi, per verificare che i negati non cambino nulla
create table test_h.snap as select
  (select count(*) from public.loyalty_rules) as n_rules,
  (select count(*) from public.rewards) as n_rewards,
  (select count(*) from public.loyalty_ledger) as n_ledger;
-- cliente c1
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is((select count(*) from public.loyalty_ledger), test_h.nled_user('00000000-0000-0000-0001-0000000000c1'), 'cliente: vede tutte le proprie righe');
select ok(test_h.nled_user('00000000-0000-0000-0001-0000000000c1') > 0 and test_h.nled_not_user('00000000-0000-0000-0001-0000000000c1') > 0,
  'esistono righe del cliente e di altri utenti');
select is((select count(*) from public.loyalty_ledger where user_id <> '00000000-0000-0000-0001-0000000000c1'), 0::bigint, 'cliente: non vede le righe altrui');
select throws_ok($$insert into public.loyalty_ledger (user_id, delta, reason) values ('00000000-0000-0000-0001-0000000000c1', 1000, 'order_earn')$$, '42501', null, 'cliente: INSERT sul registro -> 42501');
select throws_ok($$update public.loyalty_ledger set delta = 1000$$, '42501', null, 'cliente: UPDATE sul registro -> 42501');
select throws_ok($$delete from public.loyalty_ledger$$, '42501', null, 'cliente: DELETE sul registro -> 42501');

select is((select count(*) from public.loyalty_rules), 0::bigint, 'cliente: nessuna regola visibile');
select ok(test_h.nrules() > 0, 'le regole esistono');
select throws_ok($$insert into public.loyalty_rules (mode, points_per_unit, active) values ('per_euro', 5, false)$$, '42501', null, 'cliente: INSERT su loyalty_rules -> 42501');
select lives_ok($$update public.loyalty_rules set points_per_unit = 999$$, 'cliente: UPDATE su loyalty_rules non solleva (0 righe)');
select lives_ok($$delete from public.loyalty_rules$$, 'cliente: DELETE su loyalty_rules non solleva (0 righe)');

select is((select count(*) from public.rewards), test_h.nrewards(true), 'cliente: vede solo i premi attivi');
select is((select count(*) from public.rewards where id = '00000000-0000-0000-0008-000000000002'), 0::bigint, 'cliente: il premio inattivo non è visibile');
select throws_ok($$insert into public.rewards (name, points_cost) values ('Gratis', 1)$$, '42501', null, 'cliente: INSERT su rewards -> 42501');
select lives_ok($$update public.rewards set points_cost = 1$$, 'cliente: UPDATE su rewards non solleva (0 righe)');
select lives_ok($$delete from public.rewards$$, 'cliente: DELETE su rewards non solleva (0 righe)');

select is(public.loyalty_balance('00000000-0000-0000-0001-0000000000c1'), test_h.bal('00000000-0000-0000-0001-0000000000c1'), 'loyalty_balance: proprio saldo');
select throws_ok($$select public.loyalty_balance('00000000-0000-0000-0001-0000000000c2')$$, 'P0001', 'forbidden', 'loyalty_balance di un altro utente -> forbidden');
select throws_ok($$select public.loyalty_balance(null)$$, 'P0001', 'forbidden', 'loyalty_balance(null) -> forbidden');
select throws_ok(format('select public.accrue_order_points(%L)', test_h.oid(3)), '42501', null, 'cliente: accrue_order_points -> 42501');
reset role;
select is(test_h.nrules()::text || '/' || (select count(*) from public.loyalty_rules where points_per_unit = 999),
  (select n_rules || '/0' from test_h.snap), 'regole invariate dopo UPDATE/DELETE del cliente');
select is((select count(*) from public.rewards)::text || '/' || (select count(*) from public.rewards where points_cost = 1),
  (select n_rewards || '/0' from test_h.snap), 'premi invariati dopo UPDATE/DELETE del cliente');
select is(test_h.nled(3, 'order_earn'), 1::bigint, 'nessun accredito dalla chiamata negata');

-- senza sub
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok($$select public.loyalty_balance('00000000-0000-0000-0001-0000000000c1')$$, 'P0001', 'not_authenticated', 'loyalty_balance senza sub -> not_authenticated');

-- admin
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is((select count(*) from public.loyalty_ledger), test_h.nled_all(), 'admin: vede tutto il registro');
select throws_ok($$insert into public.loyalty_ledger (user_id, delta, reason) values ('00000000-0000-0000-0001-0000000000c1', 5, 'order_earn')$$, '42501', null, 'admin: INSERT diretto sul registro -> 42501');
select throws_ok($$update public.loyalty_ledger set delta = 5$$, '42501', null, 'admin: UPDATE diretto sul registro -> 42501');
select throws_ok($$delete from public.loyalty_ledger$$, '42501', null, 'admin: DELETE diretto sul registro -> 42501');
reset role;
select is((select count(*) from public.loyalty_ledger), (select n_ledger from test_h.snap), 'registro invariato dopo i tentativi dell''admin');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is((select count(*) from public.rewards), test_h.nrewards(false), 'admin: vede tutti i premi, anche inattivi');
select is((select count(*) from public.loyalty_rules), test_h.nrules(), 'admin: vede tutte le regole');
select is(public.loyalty_balance('00000000-0000-0000-0001-0000000000c2'), 200, 'admin: loyalty_balance di un altro utente');
select lives_ok($$insert into public.loyalty_rules (mode, points_per_unit, active) values ('per_item', 7, false)$$, 'admin: inserisce una regola');
select lives_ok($$update public.rewards set points_cost = 150 where id = '00000000-0000-0000-0008-000000000002'$$, 'admin: aggiorna un premio inattivo');
select is((select points_cost from public.rewards where id = '00000000-0000-0000-0008-000000000002'), 150, 'admin: aggiornamento del premio inattivo applicato');
select lives_ok($$insert into public.rewards (name, points_cost, active) values ('Nuovo', 10, false)$$, 'admin: inserisce un premio');
select throws_ok(format('select public.accrue_order_points(%L)', test_h.oid(3)), '42501', null, 'admin: accrue_order_points -> 42501');

-- anon
set local role anon;
set local request.jwt.claim.sub = '';
select is((select count(*) from public.rewards), test_h.nrewards(true), 'anon: legge solo i premi attivi');
select is((select count(*) from public.rewards where id = '00000000-0000-0000-0008-000000000002'), 0::bigint, 'anon: il premio inattivo non è visibile');
select throws_ok($$select count(*) from public.loyalty_rules$$, '42501', null, 'anon: loyalty_rules -> 42501');
select throws_ok($$select count(*) from public.loyalty_ledger$$, '42501', null, 'anon: loyalty_ledger -> 42501');
select throws_ok($$insert into public.rewards (name, points_cost) values ('Anon', 1)$$, '42501', null, 'anon: INSERT su rewards -> 42501');
select throws_ok($$select public.loyalty_balance('00000000-0000-0000-0001-0000000000c1')$$, '42501', null, 'anon: loyalty_balance -> 42501');
select throws_ok(format('select public.accrue_order_points(%L)', test_h.oid(3)), '42501', null, 'anon: accrue_order_points -> 42501');
reset role;

select * from finish();
rollback;
