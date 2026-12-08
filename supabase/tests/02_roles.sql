begin;
create extension if not exists pgtap;
select plan(62);

-- Fixture (superutente). UUID: a=admin, b=staff, c=customer, d=customer 2, e=customer con location stray, f=senza metadata
insert into public.locations (id, name) values ('00000000-0000-0000-0000-0000000000a1', 'Lequile');
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-00000000000a', 'admin@x.it', '{"full_name":"Admin","phone":"111"}'),
  ('00000000-0000-0000-0000-00000000000b', 'staff@x.it', '{"full_name":"Staff"}'),
  ('00000000-0000-0000-0000-00000000000c', 'cust@x.it',  '{"full_name":"Cliente","phone":"333","role":"admin"}'),
  ('00000000-0000-0000-0000-00000000000d', 'cust2@x.it', '{"full_name":"Cliente2"}'),
  ('00000000-0000-0000-0000-00000000000e', 'cust3@x.it', '{}'),
  ('00000000-0000-0000-0000-00000000000f', 'nometa@x.it', null);

-- trigger handle_new_user
select is((select count(*) from public.profiles), 6::bigint, 'ogni utente auth ha un profilo');
select is((select role from public.profiles where id = '00000000-0000-0000-0000-00000000000c'), 'customer'::public.user_role,
  'ruolo sempre customer, anche con role nei metadati');
select is((select role from public.profiles where id = '00000000-0000-0000-0000-00000000000f'), 'customer'::public.user_role,
  'profilo creato senza metadati (null)');
select is((select role from public.profiles where id = '00000000-0000-0000-0000-00000000000e'), 'customer'::public.user_role,
  'profilo creato con metadati vuoti');
select is((select email from public.profiles where id = '00000000-0000-0000-0000-00000000000c'), 'cust@x.it', 'email copiata');
select is((select full_name from public.profiles where id = '00000000-0000-0000-0000-00000000000c'), 'Cliente', 'full_name copiato');
select is((select phone from public.profiles where id = '00000000-0000-0000-0000-00000000000c'), '333', 'phone copiato');
select is((select full_name from public.profiles where id = '00000000-0000-0000-0000-00000000000f'), null, 'full_name null senza metadati');
select is((select count(*) from public.profiles where location_id is not null), 0::bigint, 'nessun profilo nasce con una sede');

-- promozioni (service role / superutente)
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0000-00000000000a';
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0000-0000000000a1' where id = '00000000-0000-0000-0000-00000000000b';
update public.profiles set location_id = '00000000-0000-0000-0000-0000000000a1' where id = '00000000-0000-0000-0000-00000000000e'; -- cliente con sede "stray"

select throws_ok($$update public.profiles set role = 'staff' where id = '00000000-0000-0000-0000-00000000000d'$$, '23514', null,
  'staff senza location_id rifiutato (CHECK)');
select throws_ok($$update public.profiles set location_id = null where id = '00000000-0000-0000-0000-00000000000b'$$, '23514', null,
  'togliere la sede a uno staff rifiutato (CHECK)');
select lives_ok($$update public.profiles set role = 'admin', location_id = null where id = '00000000-0000-0000-0000-00000000000d'; update public.profiles set role = 'customer' where id = '00000000-0000-0000-0000-00000000000d'$$,
  'ruolo cambiabile da superutente');

-- catalogo funzioni
select is((select prosecdef from pg_proc where oid = 'public.is_admin()'::regprocedure), true, 'is_admin security definer');
select is((select prosecdef from pg_proc where oid = 'public.staff_location()'::regprocedure), true, 'staff_location security definer');
select ok((select 'search_path=""' = any(proconfig) from pg_proc where oid = 'public.is_admin()'::regprocedure), 'is_admin search_path vuoto');
select ok((select 'search_path=""' = any(proconfig) from pg_proc where oid = 'public.staff_location()'::regprocedure), 'staff_location search_path vuoto');
select ok((select 'search_path=""' = any(proconfig) from pg_proc where oid = 'public.handle_new_user()'::regprocedure), 'handle_new_user search_path vuoto');
select is((select prosecdef from pg_proc where oid = 'public.handle_new_user()'::regprocedure), true, 'handle_new_user security definer');
select is((select provolatile from pg_proc where oid = 'public.is_admin()'::regprocedure), 's', 'is_admin stable');
select is((select provolatile from pg_proc where oid = 'public.staff_location()'::regprocedure), 's', 'staff_location stable');
select ok(not has_function_privilege('anon', 'public.is_admin()', 'execute'), 'anon senza EXECUTE su is_admin');
select ok(not has_function_privilege('anon', 'public.staff_location()', 'execute'), 'anon senza EXECUTE su staff_location');
select ok(has_function_privilege('authenticated', 'public.is_admin()', 'execute'), 'authenticated con EXECUTE su is_admin');
select ok(has_function_privilege('authenticated', 'public.staff_location()', 'execute'), 'authenticated con EXECUTE su staff_location');
select ok(not has_function_privilege('anon', 'public.handle_new_user()', 'execute')
      and not has_function_privilege('authenticated', 'public.handle_new_user()', 'execute'), 'handle_new_user non eseguibile dai client');
select is((select relrowsecurity from pg_class where oid = 'public.profiles'::regclass), true, 'RLS abilitata su profiles');

-- funzioni senza sub: NULL-safe
select is(public.is_admin(), false, 'is_admin false senza sub');
select is(public.staff_location(), null, 'staff_location null senza sub');

-- cliente c
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000c';
select is(public.is_admin(), false, 'is_admin false per customer');
select is(public.staff_location(), null, 'staff_location null per customer');
select is((select count(*) from public.profiles), 1::bigint, 'customer vede solo il proprio profilo');
select is((select count(*) from public.profiles where id = '00000000-0000-0000-0000-00000000000d'), 0::bigint, 'customer non vede un altro profilo');
select lives_ok($$update public.profiles set full_name = 'Nuovo', phone = '999' where id = '00000000-0000-0000-0000-00000000000c'$$, 'customer aggiorna full_name/phone');
select throws_ok($$update public.profiles set role = 'admin' where id = '00000000-0000-0000-0000-00000000000c'$$, '42501', null, 'customer non cambia il proprio ruolo');
select throws_ok($$update public.profiles set location_id = '00000000-0000-0000-0000-0000000000a1' where id = '00000000-0000-0000-0000-00000000000c'$$, '42501', null, 'customer non cambia la propria sede');
select throws_ok($$update public.profiles set email = 'x@x.it' where id = '00000000-0000-0000-0000-00000000000c'$$, '42501', null, 'customer non cambia la propria email');
select lives_ok($$update public.profiles set full_name = 'Hack' where id = '00000000-0000-0000-0000-00000000000d'$$, 'update su profilo altrui: nessun errore, 0 righe');
select throws_ok($$insert into public.profiles (id) values (gen_random_uuid())$$, '42501', null, 'customer non inserisce profili');
select throws_ok($$delete from public.profiles where id = '00000000-0000-0000-0000-00000000000c'$$, '42501', null, 'customer non cancella profili');
select throws_ok($$insert into public.categories (name) values ('X')$$, '42501', null, 'customer non scrive il menu');
reset role;
select is((select role from public.profiles where id = '00000000-0000-0000-0000-00000000000c'), 'customer'::public.user_role, 'ruolo invariato');
select is((select location_id from public.profiles where id = '00000000-0000-0000-0000-00000000000c'), null, 'sede invariata');
select is((select full_name || '/' || phone from public.profiles where id = '00000000-0000-0000-0000-00000000000c'), 'Nuovo/999', 'full_name/phone aggiornati');
select is((select full_name from public.profiles where id = '00000000-0000-0000-0000-00000000000d'), 'Cliente2', 'profilo altrui invariato');

-- cliente e con sede stray
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select is(public.staff_location(), null, 'staff_location null per customer con location_id stray');
reset role;

-- staff
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000b';
select is(public.staff_location(), '00000000-0000-0000-0000-0000000000a1'::uuid, 'staff_location = sede dello staff');
select is(public.is_admin(), false, 'is_admin false per staff');
select is((select count(*) from public.profiles), 1::bigint, 'staff vede solo il proprio profilo');
select throws_ok($$insert into public.categories (name) values ('X')$$, '42501', null, 'staff non scrive il menu');
reset role;

-- admin
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
select is(public.is_admin(), true, 'is_admin true per admin');
select is(public.staff_location(), null, 'staff_location null per admin');
select is((select count(*) from public.profiles), 6::bigint, 'admin vede tutti i profili');
select lives_ok($$insert into public.categories (id, name) values ('00000000-0000-0000-0000-0000000000c1', 'Panini')$$, 'admin inserisce in categories');
select lives_ok($$insert into public.products (category_id, name, base_price) values ('00000000-0000-0000-0000-0000000000c1', 'Classic', 7.5)$$, 'admin inserisce in products');
select lives_ok($$update public.locations set opening_hours = '{"mon":[["12:00","15:00"]]}' where id = '00000000-0000-0000-0000-0000000000a1'$$, 'admin aggiorna orari validi (EXECUTE sul CHECK)');
select throws_ok($$update public.locations set opening_hours = '{"mon":[["15:00","12:00"]]}' where id = '00000000-0000-0000-0000-0000000000a1'$$, '23514', null, 'admin: orari non validi respinti');
reset role;
select is((select count(*) from public.categories) + (select count(*) from public.products), 2::bigint, 'le scritture admin sono avvenute');
select is((select opening_hours from public.locations where name = 'Lequile'), '{"mon":[["12:00","15:00"]]}'::jsonb, 'orari aggiornati');

-- anon
set local role anon;
select throws_ok($$select public.is_admin()$$, '42501', null, 'anon non esegue is_admin');
select throws_ok($$select public.staff_location()$$, '42501', null, 'anon non esegue staff_location');
select throws_ok($$select * from public.profiles$$, '42501', null, 'anon non legge profiles');
select lives_ok($$select * from public.products$$, 'anon legge ancora products dopo la sostituzione dello stub');
reset role;

select * from finish();
rollback;
