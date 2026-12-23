begin;
create extension if not exists pgtap;
select plan(110);

-- ===========================================================================
-- Zone e orario di consegna (0021): tabella delivery_zones (RLS, vincoli, una sola zona «fuori
-- zona» per sede), locations.delivery_hours, place_order con p_zone_id (tariffa e minimo dalla
-- zona, invalid_zone, below_minimum, delivery_closed; asporto senza zona e sull'orario di
-- apertura; sede senza zone = locations.delivery_fee come prima).
-- Fixture (superutente). Prefissi UUID: 0001 utenti, 0002 sedi, 0003 prodotti, 0004 opzioni,
-- 0005 gruppi, 0007 categorie, 000d zone, 0009 chiavi.
-- L1 «Lequile» con zone: z1 Lequile (3 €, min 10), z2 Lecce (3 €, min 20), z3 inattiva,
-- zff fuori zona (5 €, min 20). L2 «Altra» con z4. L3 «Senza zone» (delivery_fee 2 €).
-- pgTAP gira in una transazione: now() è fisso.
-- ===========================================================================
insert into public.locations (id, name, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes) values
  ('00000000-0000-0000-0002-000000000001', 'Lequile', '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true, true, 2.00, 30),
  ('00000000-0000-0000-0002-000000000002', 'Altra', '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true, true, 2.00, 30),
  ('00000000-0000-0000-0002-000000000003', 'Senza zone', '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true, true, 2.00, 30);
insert into public.categories (id, name) values ('00000000-0000-0000-0007-000000000001', 'Panini');
insert into public.products (id, category_id, name, base_price, available) values
  ('00000000-0000-0000-0003-000000000001', '00000000-0000-0000-0007-000000000001', 'Burger', 8.00, true);
insert into public.location_products (location_id, product_id, price_override, available) values
  ('00000000-0000-0000-0002-000000000001', '00000000-0000-0000-0003-000000000001', null, true),
  ('00000000-0000-0000-0002-000000000002', '00000000-0000-0000-0003-000000000001', null, true),
  ('00000000-0000-0000-0002-000000000003', '00000000-0000-0000-0003-000000000001', null, true);
insert into public.option_groups (id, product_id, name, min_select, max_select) values
  ('00000000-0000-0000-0005-000000000001', '00000000-0000-0000-0003-000000000001', 'Extra', 0, 2);
insert into public.options (id, group_id, name, extra_price, available) values
  ('00000000-0000-0000-0004-000000000001', '00000000-0000-0000-0005-000000000001', 'bacon', 1.50, true),
  ('00000000-0000-0000-0004-000000000002', '00000000-0000-0000-0005-000000000001', 'cheddar', 0.50, true);
insert into public.delivery_zones (id, location_id, name, fee, min_order, sort_order, active, is_fallback) values
  ('00000000-0000-0000-000d-000000000001', '00000000-0000-0000-0002-000000000001', 'Lequile', 3.00, 10.00, 1, true, false),
  ('00000000-0000-0000-000d-000000000002', '00000000-0000-0000-0002-000000000001', 'Lecce', 3.00, 20.00, 2, true, false),
  ('00000000-0000-0000-000d-000000000003', '00000000-0000-0000-0002-000000000001', 'Vecchia', 1.00, 0, 3, false, false),
  ('00000000-0000-0000-000d-0000000000ff', '00000000-0000-0000-0002-000000000001', 'Altro comune', 5.00, 20.00, 99, true, true),
  ('00000000-0000-0000-000d-000000000004', '00000000-0000-0000-0002-000000000002', 'Zona altra', 1.00, 0, 1, true, false);

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0001-0000000000c1', 'c1@x.it', '{"full_name":"C1"}'),
  ('00000000-0000-0000-0001-0000000000e1', 'e1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a1', 'a1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000ad', 'ad@x.it', '{}');
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000e1';
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000a1';
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0001-0000000000ad';

create schema test_h;
grant usage on schema test_h to authenticated, anon;
create function test_h.z(n text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-000d-' || lpad(n, 12, '0'))::uuid $$;
create function test_h.l(n int) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0002-' || lpad(n::text, 12, '0'))::uuid $$;
-- righe: n burger, con o senza bacon+cheddar (8.00 + 1.50 + 0.50 = 10.00 a panino)
create function test_h.items(n int, extra boolean default false) returns jsonb language sql immutable as $$
  select jsonb_build_array(jsonb_build_object('product_id', '00000000-0000-0000-0003-000000000001', 'quantity', n,
         'option_ids', case when extra then jsonb_build_array('00000000-0000-0000-0004-000000000001', '00000000-0000-0000-0004-000000000002')
                            else '[]'::jsonb end))
$$;
-- chiude un ordine (superutente) per non arrivare al limite di 3 ordini nuovi
create function test_h.close(p_id uuid) returns void language sql security definer as
$$ update public.orders set status = 'completato' where id = p_id $$;
create function test_h.saved(p_id uuid) returns text language sql stable security definer as
$$ select delivery_fee || '|' || subtotal || '|' || total from public.orders where id = p_id $$;
-- place_order come utente corrente: 'fee|subtotale|totale' salvati, oppure 'ERR:messaggio|detail'
create function test_h.place(p_loc uuid, p_type text, p_zone uuid, p_items jsonb, p_phone text default '333 1234567',
                             p_key uuid default gen_random_uuid(), p_requested timestamptz default null) returns text language plpgsql as $$
declare v_id uuid; v_msg text; v_detail text;
begin
  v_id := public.place_order(p_idempotency_key => p_key, p_location_id => p_loc, p_type => p_type::public.order_type,
    p_time_mode => case when p_requested is null then 'asap' else 'scheduled' end::public.time_mode, p_requested_time => p_requested,
    p_phone => p_phone, p_email => null, p_address => 'Via Roma 1', p_note => null, p_items => p_items, p_zone_id => p_zone);
  perform test_h.close(v_id);
  return test_h.saved(v_id);
exception when others then
  get stacked diagnostics v_msg = message_text, v_detail = pg_exception_detail;
  return 'ERR:' || v_msg || coalesce('|' || nullif(v_detail, ''), '');
end $$;
-- una fascia di un minuto all'ora locale (Europe/Rome) di p_at, nel suo giorno
create function test_h.slot_at(p_at timestamptz) returns jsonb language sql stable as $$
  select jsonb_build_object((array['mon','tue','wed','thu','fri','sat','sun'])[extract(isodow from p_at at time zone 'Europe/Rome')::int],
           jsonb_build_array(jsonb_build_array(to_char(p_at at time zone 'Europe/Rome', 'HH24:MI'),
             case when to_char(p_at at time zone 'Europe/Rome', 'HH24:MI') = '23:59' then '24:00'
                  else to_char((p_at at time zone 'Europe/Rome') + interval '1 minute', 'HH24:MI') end)))
$$;
create function test_h.nrows(p_sql text) returns int language plpgsql as $$
declare n int; begin execute p_sql; get diagnostics n = row_count; return n; end $$;
grant execute on all functions in schema test_h to authenticated, anon;

-- ===========================================================================
-- Catalogo, privilegi, vincoli
-- ===========================================================================
select ok((select relrowsecurity from pg_class where oid = 'public.delivery_zones'::regclass), 'delivery_zones: RLS attiva');
select is(has_table_privilege(r, 'public.delivery_zones', p), e, r || ' ' || p || ' su delivery_zones: ' || e::text)
  from (values ('anon', 'select', true), ('anon', 'insert', false), ('anon', 'update', false), ('anon', 'delete', false),
               ('authenticated', 'select', true), ('authenticated', 'insert', true), ('authenticated', 'update', true), ('authenticated', 'delete', true),
               ('authenticated', 'truncate', false), ('service_role', 'select', false), ('service_role', 'insert', false)) v(r, p, e);
select throws_ok($$insert into public.delivery_zones (location_id, name, fee, min_order, is_fallback) values ('00000000-0000-0000-0002-000000000001', 'Altro fuori zona', 6, 0, true)$$,
  '23505', null, 'una sola zona «fuori zona» per sede');
select lives_ok($$insert into public.delivery_zones (id, location_id, name, fee, min_order, is_fallback) values ('00000000-0000-0000-000d-0000000000fe', '00000000-0000-0000-0002-000000000002', 'Fuori zona altra', 6, 0, true)$$,
  'un''altra sede può avere la sua zona «fuori zona»');
select throws_ok($$insert into public.delivery_zones (location_id, name, fee, min_order) values ('00000000-0000-0000-0002-000000000001', 'lequile', 1, 0)$$,
  '23505', null, 'nome ripetuto nella stessa sede (maiuscole ignorate)');
select lives_ok($$insert into public.delivery_zones (id, location_id, name, fee, min_order) values ('00000000-0000-0000-000d-000000000005', '00000000-0000-0000-0002-000000000002', 'Lequile', 1, 0)$$,
  'stesso nome in un''altra sede');
select throws_ok(format('insert into public.delivery_zones (location_id, name, fee, min_order) values (%L, %L, %s, %s)', test_h.l(3), n, f, m), '23514', null, 'vincolo: ' || d)
  from (values ('', '1', '0', 'nome vuoto'), ('   ', '1', '0', 'nome di spazi'), (repeat('x', 61), '1', '0', 'nome oltre 60 caratteri'),
               ('Z', '-0.01', '0', 'tariffa negativa'), ('Z', '1', '-1', 'minimo negativo')) v(n, f, m, d);
select throws_ok(format('insert into public.delivery_zones (location_id, name, fee, min_order) values (%L, ''Z'', null, 0)', test_h.l(3)), '23502', null, 'tariffa obbligatoria');
select is((select column_default from information_schema.columns where table_schema = 'public' and table_name = 'delivery_zones' and column_name = 'min_order'), '0',
  'min_order di default 0');
-- delivery_hours
select is((select is_nullable || '|' || data_type from information_schema.columns where table_schema = 'public' and table_name = 'locations' and column_name = 'delivery_hours'),
  'YES|jsonb', 'locations.delivery_hours jsonb, null ammesso (= orario di apertura)');
select throws_ok(format('update public.locations set delivery_hours = %L where id = %L', h, test_h.l(3)), '23514', null, 'delivery_hours non valido: ' || d)
  from (values ('{"lun":[["19:30","23:15"]]}', 'giorno sconosciuto'), ('{"mon":[["23:15","19:30"]]}', 'inizio dopo la fine'),
               ('{"mon":[["19:30"]]}', 'fascia incompleta'), ('[]', 'non oggetto')) v(h, d);
select lives_ok(format('update public.locations set delivery_hours = %L where id = %L', '{"mon":[["19:30","23:15"]],"sun":[]}', test_h.l(3)),
  'delivery_hours valido (stesso formato di opening_hours)');
update public.locations set delivery_hours = null where id = test_h.l(3);
-- place_order: firma con p_zone_id in coda
select is((select pg_get_function_identity_arguments(oid) from pg_proc where pronamespace = 'public'::regnamespace and proname = 'place_order'),
  'p_idempotency_key uuid, p_location_id uuid, p_type order_type, p_time_mode time_mode, p_requested_time timestamp with time zone, p_phone text, p_email text, p_address text, p_note text, p_items jsonb, p_reward_id uuid, p_customer_name text, p_address_notes text, p_dest_lat double precision, p_dest_lng double precision, p_zone_id uuid',
  'place_order: una sola firma, p_zone_id in coda');
select is((select proacl::text || '|' || prosecdef || '|' || ('search_path=""' = any(proconfig)) || '|' || pronargdefaults
             from pg_proc where pronamespace = 'public'::regnamespace and proname = 'place_order'),
  '{postgres=X/postgres,authenticated=X/postgres}|true|true|6', 'place_order: EXECUTE solo ad authenticated, security definer, search_path vuoto, 6 default');

-- ===========================================================================
-- RLS: lettura pubblica delle zone attive, scrittura solo admin
-- ===========================================================================
set local role anon;
select is((select string_agg(name, ',' order by sort_order) from public.delivery_zones where location_id = test_h.l(1)), 'Lequile,Lecce,Altro comune',
  'anon: zone attive di Lequile in ordine (l''inattiva no)');
select throws_ok($$insert into public.delivery_zones (location_id, name, fee) values ('00000000-0000-0000-0002-000000000003', 'X', 1)$$, '42501', null, 'anon: INSERT negato');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is((select count(*)::int from public.delivery_zones), 6, 'cliente: le 6 zone attive di tutte le sedi');
select is((select count(*)::int from public.delivery_zones where not active), 0, 'cliente: nessuna zona inattiva');
select throws_ok($$insert into public.delivery_zones (location_id, name, fee) values ('00000000-0000-0000-0002-000000000003', 'X', 1)$$, '42501', null, 'cliente: INSERT -> RLS');
select is(test_h.nrows($q$update public.delivery_zones set fee = 0$q$), 0, 'cliente: UPDATE tocca 0 righe');
select is(test_h.nrows($q$delete from public.delivery_zones$q$), 0, 'cliente: DELETE tocca 0 righe');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is((select count(*)::int from public.delivery_zones), 6, 'staff: legge le zone attive');
select throws_ok($$insert into public.delivery_zones (location_id, name, fee) values ('00000000-0000-0000-0002-000000000001', 'X', 1)$$, '42501', null, 'staff della sede: INSERT -> RLS');
select is(test_h.nrows($q$update public.delivery_zones set fee = 0$q$), 0, 'staff: UPDATE tocca 0 righe');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is(test_h.nrows($q$delete from public.delivery_zones$q$), 0, 'rider: DELETE tocca 0 righe');
set local request.jwt.claim.sub = '';
select is((select count(*)::int from public.delivery_zones), 6, 'authenticated senza utente: zone attive');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is((select count(*)::int from public.delivery_zones), 7, 'admin: tutte le zone, anche l''inattiva');
select lives_ok($$insert into public.delivery_zones (id, location_id, name, fee, min_order) values ('00000000-0000-0000-000d-000000000006', '00000000-0000-0000-0002-000000000003', 'Prova', 1, 0)$$, 'admin: INSERT');
select is(test_h.nrows($q$update public.delivery_zones set fee = 1.5 where id = test_h.z('6')$q$), 1, 'admin: UPDATE');
select is(test_h.nrows($q$delete from public.delivery_zones where id in (test_h.z('6'), test_h.z('5'), test_h.z('fe'))$q$), 3, 'admin: DELETE');
select lives_ok(format('update public.locations set delivery_hours = %L where id = %L', '{"mon":[]}', test_h.l(2)), 'admin: imposta delivery_hours');
reset role;
update public.locations set delivery_hours = null where id = test_h.l(2);

-- ===========================================================================
-- place_order con le zone
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('1'), test_h.items(2)), '3.00|16.00|19.00', 'Lequile (min 10): 16 € di prodotti, consegna 3 €');
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('1'), test_h.items(1, true)), '3.00|10.00|13.00', 'Lequile: esattamente il minimo (10 €) ammesso');
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('1'), test_h.items(1)), 'ERR:below_minimum|{"subtotal": 8.00, "min_order": 10.00}',
  'Lequile: 8 € sotto il minimo -> below_minimum con minimo e totale prodotti nel DETAIL');
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('2'), test_h.items(2)), 'ERR:below_minimum|{"subtotal": 16.00, "min_order": 20.00}', 'Lecce (min 20): 16 € -> below_minimum');
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('2'), test_h.items(2, true)), '3.00|20.00|23.00', 'Lecce: 20 € ammessi, consegna 3 €');
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('ff'), test_h.items(3)), '5.00|24.00|29.00', 'fuori zona: consegna 5 €');
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('ff'), test_h.items(2)), 'ERR:below_minimum|{"subtotal": 16.00, "min_order": 20.00}', 'fuori zona: minimo 20 €');
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('3'), test_h.items(3)), 'ERR:invalid_zone', 'zona inattiva -> invalid_zone');
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('4'), test_h.items(3)), 'ERR:invalid_zone', 'zona di un''altra sede -> invalid_zone');
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('99'), test_h.items(3)), 'ERR:invalid_zone', 'zona inesistente -> invalid_zone');
select is(test_h.place(test_h.l(1), 'delivery', null, test_h.items(3)), 'ERR:invalid_zone', 'sede con zone e nessuna zona scelta -> invalid_zone');
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('99'), test_h.items(3), null), 'ERR:invalid_zone', 'invalid_zone prima di phone_required (controllo della sede)');
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('1'), '[]'::jsonb), 'ERR:empty_order', 'limiti del payload prima della zona');
-- asporto: nessuna tariffa, nessun minimo, zona ignorata
select is(test_h.place(test_h.l(1), 'pickup', test_h.z('1'), test_h.items(1)), '0.00|8.00|8.00', 'asporto con zona: nessuna tariffa e nessun minimo');
select is(test_h.place(test_h.l(1), 'pickup', null, test_h.items(1)), '0.00|8.00|8.00', 'asporto senza zona');
select is(test_h.place(test_h.l(1), 'pickup', test_h.z('4'), test_h.items(1)), '0.00|8.00|8.00', 'asporto: anche una zona di altra sede è ignorata');
select is(test_h.place(test_h.l(1), 'pickup', test_h.z('99'), test_h.items(1)), '0.00|8.00|8.00', 'asporto: zona inesistente ignorata');
-- sede senza zone: comportamento di prima
select is(test_h.place(test_h.l(3), 'delivery', null, test_h.items(1)), '2.00|8.00|10.00', 'sede senza zone: locations.delivery_fee, nessun minimo');
select is(test_h.place(test_h.l(3), 'delivery', test_h.z('1'), test_h.items(1)), 'ERR:invalid_zone', 'sede senza zone con una zona di un''altra sede -> invalid_zone');
-- solo zone inattive = sede con zone configurate (non torna alla tariffa unica)
reset role;
update public.delivery_zones set active = false where location_id = test_h.l(2);
set local role authenticated;
select is(test_h.place(test_h.l(2), 'delivery', null, test_h.items(1)), 'ERR:delivery_unavailable', 'sede con tutte le zone inattive: delivery_unavailable (non torna alla tariffa unica)');
select is(test_h.place(test_h.l(2), 'delivery', test_h.z('4'), test_h.items(1)), 'ERR:delivery_unavailable', 'tutte inattive, anche indicando una zona: delivery_unavailable');
select is(test_h.place(test_h.l(2), 'pickup', null, test_h.items(1)), '0.00|8.00|8.00', 'tutte inattive: l''asporto resta possibile');
reset role;
update public.delivery_zones set active = true where location_id = test_h.l(2);
set local role authenticated;
select is(test_h.place(test_h.l(2), 'delivery', test_h.z('4'), test_h.items(1)), '1.00|8.00|9.00', 'Altra: la propria zona, tariffa 1 €, minimo 0');
-- la tariffa è letta al momento dell'ordine
reset role;
update public.delivery_zones set fee = 3.50, min_order = 0 where id = test_h.z('1');
set local role authenticated;
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('1'), test_h.items(1)), '3.50|8.00|11.50', 'tariffa e minimo cambiati dall''admin: valgono subito');
reset role;
update public.delivery_zones set fee = 3.00, min_order = 10.00 where id = test_h.z('1');
set local role authenticated;
-- idempotenza: il retry restituisce l'ordine già creato anche se ora la zona non è valida
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('1'), test_h.items(2), p_key => '00000000-0000-0000-0009-000000000001'), '3.00|16.00|19.00', 'ordine con chiave fissa');
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('3'), test_h.items(9), p_key => '00000000-0000-0000-0009-000000000001'), '3.00|16.00|19.00',
  'retry con la stessa chiave: stesso ordine (idempotenza prima della zona)');
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('1'), test_h.items(1), p_key => '00000000-0000-0000-0009-000000000002'), 'ERR:below_minimum|{"subtotal": 8.00, "min_order": 10.00}', 'rifiutato sotto il minimo');
reset role;
select is((select count(*)::int from public.orders where idempotency_key = '00000000-0000-0000-0009-000000000002'), 0, 'below_minimum: nessun ordine creato');
-- premio: la riga premio non conta nel minimo (prezzo 0) e l'ordine segue le stesse regole
insert into public.rewards (id, name, points_cost, active) values ('00000000-0000-0000-000e-000000000001', 'Bibita', 10, true);
insert into public.loyalty_ledger (user_id, delta, reason) values ('00000000-0000-0000-0001-0000000000c1', 50, 'order_earn');
set local role authenticated;
select throws_ok(format($q$select public.place_order(p_idempotency_key => gen_random_uuid(), p_location_id => %L, p_type => 'delivery', p_time_mode => 'asap',
  p_requested_time => null, p_phone => '333', p_email => null, p_address => 'Via Roma 1', p_note => null, p_items => %L, p_reward_id => %L, p_zone_id => %L)$q$,
  test_h.l(1), test_h.items(1), '00000000-0000-0000-000e-000000000001', test_h.z('1')), 'P0001', 'below_minimum', 'con un premio: il minimo guarda solo i prodotti a pagamento');
reset role;
select is((select coalesce(sum(delta), 0)::int from public.loyalty_ledger where user_id = '00000000-0000-0000-0001-0000000000c1'), 50, 'below_minimum con premio: nessun punto speso');

-- ===========================================================================
-- Orario di consegna (delivery_hours): solo per la consegna
-- ===========================================================================
create temp table t_req as select date_trunc('minute', now() + interval '3 hours') as req;
grant select on t_req to authenticated;
update public.locations set delivery_hours = test_h.slot_at((select req from t_req)) where id = test_h.l(1);
set local role authenticated;
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('1'), test_h.items(2)), 'ERR:delivery_closed', '«prima possibile» fuori dalla fascia di consegna -> delivery_closed');
select is(test_h.place(test_h.l(1), 'pickup', null, test_h.items(1)), '0.00|8.00|8.00', 'asporto «prima possibile»: vale l''orario di apertura');
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('1'), test_h.items(2), p_requested => (select req from t_req)), '3.00|16.00|19.00',
  'consegna programmata dentro la fascia: ammessa');
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('1'), test_h.items(2), p_requested => (select req from t_req) + interval '1 minute'), 'ERR:delivery_closed',
  'consegna programmata alla fine (esclusa) della fascia -> delivery_closed');
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('1'), test_h.items(2), p_requested => (select req from t_req) - interval '1 hour'), 'ERR:delivery_closed',
  'consegna programmata prima della fascia -> delivery_closed');
select is(test_h.place(test_h.l(1), 'pickup', null, test_h.items(1), p_requested => (select req from t_req) - interval '1 hour'), '0.00|8.00|8.00',
  'asporto programmato fuori dalla fascia di consegna: ammesso');
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('1'), test_h.items(2), p_requested => now()), 'ERR:invalid_time',
  'orario troppo vicino: invalid_time prima di delivery_closed');
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('99'), test_h.items(2)), 'ERR:invalid_zone', 'zona non valida: invalid_zone prima di delivery_closed');
-- «prima possibile»: la fascia è l'orario di ARRIVO, si controlla adesso + min_lead_minutes (30)
reset role;
update public.locations set delivery_hours = test_h.slot_at(now() + interval '30 minutes') where id = test_h.l(1);
set local role authenticated;
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('1'), test_h.items(2)), '3.00|16.00|19.00', '«prima possibile»: adesso+30 dentro la fascia -> accettato');
reset role;
update public.locations set delivery_hours = test_h.slot_at(now()) where id = test_h.l(1);
set local role authenticated;
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('1'), test_h.items(2)), 'ERR:delivery_closed', '«prima possibile»: adesso dentro ma adesso+30 fuori -> delivery_closed');
reset role;
update public.locations set delivery_hours = jsonb_build_object(
  (array['mon','tue','wed','thu','fri','sat','sun'])[extract(isodow from (now() + interval '30 minutes') at time zone 'Europe/Rome')::int],
  jsonb_build_array(jsonb_build_array('00:00', to_char(date_trunc('minute', (now() + interval '30 minutes') at time zone 'Europe/Rome'), 'HH24:MI'))))
 where id = test_h.l(1)
   and to_char(date_trunc('minute', (now() + interval '30 minutes') at time zone 'Europe/Rome'), 'HH24:MI') <> '00:00';
set local role authenticated;
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('1'), test_h.items(2)) in ('ERR:delivery_closed'), true,
  '«prima possibile»: fascia che finisce al minuto di adesso+30 (fine esclusa) -> delivery_closed');
set local role authenticated;
reset role;
-- funzione interna delivery_arrival_ok: confini con la fascia di Lequile, mezzanotte, cambio d'ora
select is((select proacl::text || '|' || ('search_path=""' = any(proconfig)) from pg_proc where oid = 'public.delivery_arrival_ok(jsonb,integer,timestamptz,timestamptz)'::regprocedure),
  '{postgres=X/postgres}|true', 'delivery_arrival_ok: interna (nessun EXECUTE), search_path vuoto');
select is(public.delivery_arrival_ok('{"wed":[["19:30","23:15"]]}', 30, null, (t || ' Europe/Rome')::timestamptz), e, 'Lequile, «prima possibile» alle ' || t || ': ' || d)
  from (values ('2026-12-16 22:44:00', true, 'arrivo 23:14 accettato'), ('2026-12-16 22:44:59', true, 'arrivo 23:14:59 accettato'),
               ('2026-12-16 22:45:00', false, 'arrivo 23:15 fuori'), ('2026-12-16 19:00:00', true, 'arrivo 19:30 accettato'),
               ('2026-12-16 18:59:59', false, 'arrivo 19:29:59 fuori')) v(t, e, d);
select is(public.delivery_arrival_ok('{"wed":[["19:30","23:15"]]}', 30, (r || ' Europe/Rome')::timestamptz, '2026-12-16 12:00 Europe/Rome'), e, 'programmato alle ' || r || ': ' || e::text)
  from (values ('2026-12-16 23:14', true), ('2026-12-16 23:15', false), ('2026-12-16 19:30', true), ('2026-12-16 19:29', false)) v(r, e);
select is(public.delivery_arrival_ok(null, 30, null, now()), true, 'delivery_hours null: sempre vero (vale l''orario di apertura)');
select is(public.delivery_arrival_ok('{"wed":[["23:00","24:00"]],"thu":[["00:00","00:30"]]}', 30, null, '2026-12-16 23:50 Europe/Rome'), true,
  'mezzanotte: mercoledì 23:50 + 30 = giovedì 00:20, fascia di giovedì');
select is(public.delivery_arrival_ok('{"wed":[["23:00","24:00"]]}', 30, null, '2026-12-16 23:50 Europe/Rome'), false,
  'mezzanotte: l''arrivo cade giovedì, la fascia di mercoledì non basta');
select is(public.delivery_arrival_ok('{"sun":[["03:00","03:30"]]}', 30, null, '2027-03-28 00:45+00'), true,
  'ora legale (28/03/2027): 01:45 CET + 30 min = 03:15 CEST');
select is(public.delivery_arrival_ok('{"sun":[["02:00","02:30"]]}', 30, null, '2027-03-28 00:45+00'), false,
  'ora legale: 02:15 non esiste, nessun arrivo nella fascia 02:00–02:30');
select is(public.delivery_arrival_ok('{"sun":[["02:00","02:30"]]}', 30, null, '2026-10-25 00:45+00'), true,
  'ora solare (25/10/2026): 02:45 CEST + 30 min = 02:15 CET');
select is(public.delivery_arrival_ok('{"wed":[["19:30","23:15"]]}', 0, null, '2026-12-16 23:14 Europe/Rome'), true, 'min_lead 0: arrivo = adesso');

-- fascia vuota = nessuna consegna; null = orario di apertura
reset role;
update public.locations set delivery_hours = '{}' where id = test_h.l(1);
set local role authenticated;
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('1'), test_h.items(2), p_requested => (select req from t_req)), 'ERR:delivery_closed', 'delivery_hours {} = nessuna consegna');
reset role;
update public.locations set delivery_hours = '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}' where id = test_h.l(1);
set local role authenticated;
select is(test_h.place(test_h.l(1), 'delivery', test_h.z('1'), test_h.items(2)), '3.00|16.00|19.00', 'fascia di consegna che copre adesso: ammessa');
reset role;
-- anticipo 0: a sede chiusa l'orario deve stare almeno min_lead_minutes dopo l'apertura (0032) e qui la fascia dura un minuto
update public.locations set delivery_hours = null, min_lead_minutes = 0, opening_hours = test_h.slot_at((select req from t_req)) where id = test_h.l(3);
set local role authenticated;
select is(test_h.place(test_h.l(3), 'delivery', null, test_h.items(1)), 'ERR:location_closed', 'delivery_hours null: vale l''orario di apertura (sede chiusa adesso)');
select is(test_h.place(test_h.l(3), 'delivery', null, test_h.items(1), p_requested => (select req from t_req)), '2.00|8.00|10.00', 'delivery_hours null: consegna nell''orario di apertura');
reset role;

select * from finish();
rollback;
