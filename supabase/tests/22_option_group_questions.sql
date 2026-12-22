-- 0027: domande e ordine dei gruppi di opzioni (decisions §42). Prefisso UUID 0022.
begin;
create extension if not exists pgtap;
select plan(31);

insert into public.locations (id, name, opening_hours) values
  ('00000000-0000-0000-0022-0000000000a1', 'Sede', '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}');
insert into public.categories (id, name) values ('00000000-0000-0000-0022-0000000000c1', 'Special Burgers');
insert into public.products (id, category_id, name, base_price) values
  ('00000000-0000-0000-0022-0000000000b1', '00000000-0000-0000-0022-0000000000c1', 'Panino', 10.00);
insert into public.location_products (location_id, product_id) values
  ('00000000-0000-0000-0022-0000000000a1', '00000000-0000-0000-0022-0000000000b1');
insert into public.option_groups (id, product_id, name, min_select, max_select) values
  ('00000000-0000-0000-0022-0000000000f1', '00000000-0000-0000-0022-0000000000b1', 'Formato', 1, 1),
  ('00000000-0000-0000-0022-0000000000f2', '00000000-0000-0000-0022-0000000000b1', 'Salse', 0, 2);
insert into public.options (id, group_id, name, extra_price) values
  ('00000000-0000-0000-0022-0000000000e1', '00000000-0000-0000-0022-0000000000f1', 'Normale', 0),
  ('00000000-0000-0000-0022-0000000000e2', '00000000-0000-0000-0022-0000000000f1', 'Doppia carne', 4.00),
  ('00000000-0000-0000-0022-0000000000e3', '00000000-0000-0000-0022-0000000000f2', 'Burger', 0);
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0022-0000000001c1', 'c@x.it', '{}'),
  ('00000000-0000-0000-0022-0000000001ad', 'ad@x.it', '{}');
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0022-0000000001ad';

-- Colonne e valori di partenza (compatibilità: gruppi esistenti senza domanda, ordine 0)
select has_column('public', 'option_groups', 'question', 'option_groups.question esiste');
select col_is_null('public', 'option_groups', 'question', 'question è facoltativa');
select has_column('public', 'option_groups', 'sort_order', 'option_groups.sort_order esiste');
select col_not_null('public', 'option_groups', 'sort_order', 'sort_order non nullo');
select is((select question from public.option_groups where id = '00000000-0000-0000-0022-0000000000f1'), null,
  'un gruppo esistente non ha domanda (l''app usa il nome)');
select is((select sort_order from public.option_groups where id = '00000000-0000-0000-0022-0000000000f1'), 0, 'sort_order di default 0');

-- Vincolo di lunghezza 1..120
select lives_ok($$update public.option_groups set question = repeat('x', 120) where id = '00000000-0000-0000-0022-0000000000f2'$$, '120 caratteri ok');
select throws_ok($$update public.option_groups set question = repeat('x', 121) where id = '00000000-0000-0000-0022-0000000000f2'$$, '23514', null, '121 caratteri: respinta');
select throws_ok($$update public.option_groups set question = '' where id = '00000000-0000-0000-0022-0000000000f2'$$, '23514', null, 'stringa vuota: respinta (si usa null)');
update public.option_groups set question = 'Vuoi aggiungere salse?' where id = '00000000-0000-0000-0022-0000000000f2';

-- RLS invariata: lettura pubblica della domanda, scrittura solo admin
set local role anon;
select is((select question from public.option_groups where id = '00000000-0000-0000-0022-0000000000f2'), 'Vuoi aggiungere salse?', 'anon legge la domanda');
select throws_ok($$update public.option_groups set question = 'x' where id = '00000000-0000-0000-0022-0000000000f2'$$, '42501', null, 'anon non scrive');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0022-0000000001c1';
update public.option_groups set question = 'hack' where id = '00000000-0000-0000-0022-0000000000f2';
reset role;
select is((select question from public.option_groups where id = '00000000-0000-0000-0022-0000000000f2'), 'Vuoi aggiungere salse?',
  'un cliente non cambia la domanda (RLS: 0 righe)');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0022-0000000001ad';
update public.option_groups set question = 'Altre salse?' where id = '00000000-0000-0000-0022-0000000000f2';
reset role;
select is((select question from public.option_groups where id = '00000000-0000-0000-0022-0000000000f2'), 'Altre salse?', 'l''admin cambia la domanda');

-- save_product: domanda e ordine
create schema t22;
grant usage on schema t22 to authenticated;
create function t22.payload(p_groups jsonb) returns jsonb language sql immutable as $$
  select jsonb_build_object('id', '00000000-0000-0000-0022-0000000000b1', 'category_id', '00000000-0000-0000-0022-0000000000c1',
    'name', 'Panino', 'base_price', 10, 'available', true, 'groups', p_groups, 'ingredients', '[]'::jsonb)
$$;
create function t22.q(p_name text) returns text language sql stable security definer as $$
  select question from public.option_groups where product_id = '00000000-0000-0000-0022-0000000000b1' and name = p_name $$;
create function t22.so(p_name text) returns int language sql stable security definer as $$
  select sort_order from public.option_groups where product_id = '00000000-0000-0000-0022-0000000000b1' and name = p_name $$;
grant execute on all functions in schema t22 to authenticated;
update public.option_groups set sort_order = 30 where id = '00000000-0000-0000-0022-0000000000f2';
update public.option_groups set sort_order = 10 where id = '00000000-0000-0000-0022-0000000000f1';

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0022-0000000001ad';
-- 1) chiave assente: domanda e ordine restano
select lives_ok($$select public.save_product(t22.payload('[
  {"id":"00000000-0000-0000-0022-0000000000f1","name":"Formato","min_select":1,"max_select":1,"options":[{"id":"00000000-0000-0000-0022-0000000000e1","name":"Normale","extra_price":0,"available":true},{"id":"00000000-0000-0000-0022-0000000000e2","name":"Doppia carne","extra_price":4,"available":true}]},
  {"id":"00000000-0000-0000-0022-0000000000f2","name":"Salse","min_select":0,"max_select":2,"options":[{"id":"00000000-0000-0000-0022-0000000000e3","name":"Burger","extra_price":0,"available":true}]}]'))$$,
  'save_product senza question: ok');
select is(t22.q('Salse'), 'Altre salse?', 'chiave assente: la domanda resta');
select is(t22.so('Salse'), 30, 'aggiornare non cambia sort_order');
-- 2) domanda impostata, ripulita (spazi) e svuotata
select public.save_product(t22.payload('[
  {"id":"00000000-0000-0000-0022-0000000000f1","name":"Formato","min_select":1,"max_select":1,"question":"  Hai fame esagerata? (doppia carne)  ","options":[{"id":"00000000-0000-0000-0022-0000000000e1","name":"Normale","extra_price":0,"available":true},{"id":"00000000-0000-0000-0022-0000000000e2","name":"Doppia carne","extra_price":4,"available":true}]},
  {"id":"00000000-0000-0000-0022-0000000000f2","name":"Salse","min_select":0,"max_select":2,"question":"   ","options":[{"id":"00000000-0000-0000-0022-0000000000e3","name":"Burger","extra_price":0,"available":true}]},
  {"name":"Nuovo","min_select":0,"max_select":1,"question":"Domanda nuova?","options":[{"name":"A","extra_price":1,"available":true}]}]'));
select is(t22.q('Formato'), 'Hai fame esagerata? (doppia carne)', 'domanda ripulita dagli spazi');
select is(t22.q('Salse'), null, 'domanda vuota -> null');
select is(t22.q('Nuovo'), 'Domanda nuova?', 'gruppo nuovo con domanda');
select is(t22.so('Nuovo'), 40, 'gruppo nuovo in coda: ultimo sort_order + 10');
select is(t22.so('Formato'), 10, 'sort_order esistente invariato');
-- 3) null esplicito toglie la domanda
select public.save_product(t22.payload('[
  {"id":"00000000-0000-0000-0022-0000000000f1","name":"Formato","min_select":1,"max_select":1,"question":null,"options":[{"id":"00000000-0000-0000-0022-0000000000e1","name":"Normale","extra_price":0,"available":true},{"id":"00000000-0000-0000-0022-0000000000e2","name":"Doppia carne","extra_price":4,"available":true}]}]'));
select is(t22.q('Formato'), null, 'question null esplicito: tolta');
-- 4) errori
select throws_ok($$select public.save_product(t22.payload(jsonb_build_array(jsonb_build_object('name','G','min_select',0,'max_select',1,'question',repeat('x',121),'options','[]'::jsonb))))$$,
  'P0001', 'invalid_payload', 'question oltre 120 caratteri: invalid_payload');
select throws_ok($$select public.save_product(t22.payload('[{"name":"G","min_select":0,"max_select":1,"question":5,"options":[]}]'))$$,
  'P0001', 'invalid_payload', 'question non testo: invalid_payload');
select is((select count(*)::int from public.option_groups where product_id = '00000000-0000-0000-0022-0000000000b1'), 1,
  'tutto o niente: gli errori non lasciano modifiche (resta 1 gruppo dopo il punto 3)');
reset role;

-- La firma e i grant di save_product non cambiano; place_order non è stata toccata e applica min/max
select ok(has_function_privilege('authenticated', 'public.save_product(jsonb)', 'execute')
  and not has_function_privilege('anon', 'public.save_product(jsonb)', 'execute'), 'grant di save_product invariati');
select is((select count(*)::int from pg_proc where pronamespace = 'public'::regnamespace and proname = 'save_product'), 1, 'una sola save_product');
select ok((select pg_get_functiondef(oid) from pg_proc where pronamespace = 'public'::regnamespace and proname = 'place_order') !~* 'question|sort_order',
  'place_order non nomina question/sort_order');
insert into public.option_groups (id, product_id, name, min_select, max_select, question) values
  ('00000000-0000-0000-0022-0000000000f9', '00000000-0000-0000-0022-0000000000b1', 'Obbl', 1, 1, 'Domanda obbligatoria?');
insert into public.options (id, group_id, name, extra_price) values ('00000000-0000-0000-0022-0000000000e9', '00000000-0000-0000-0022-0000000000f9', 'Si', 1);
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0022-0000000001c1';
select throws_ok($$select public.place_order('00000000-0000-0000-0022-000000000091', '00000000-0000-0000-0022-0000000000a1', 'pickup', 'asap', null, '333 1234567', null, null, null,
  jsonb_build_array(jsonb_build_object('product_id','00000000-0000-0000-0022-0000000000b1','quantity',1,'option_ids', jsonb_build_array('00000000-0000-0000-0022-0000000000e1'))))$$,
  'P0001', 'option_limit', 'gruppo obbligatorio (con domanda) non scelto: il server risponde option_limit');
select lives_ok($$select public.place_order('00000000-0000-0000-0022-000000000092', '00000000-0000-0000-0022-0000000000a1', 'pickup', 'asap', null, '333 1234567', null, null, null,
  jsonb_build_array(jsonb_build_object('product_id','00000000-0000-0000-0022-0000000000b1','quantity',1,'option_ids', jsonb_build_array('00000000-0000-0000-0022-0000000000e1','00000000-0000-0000-0022-0000000000e9'))))$$,
  'scelta valida: ordine accettato');
reset role;
select is((select total from public.orders where idempotency_key = '00000000-0000-0000-0022-000000000092'), 11.00::numeric, 'prezzo invariato: 10,00 + 1,00');

select * from finish();
rollback;
