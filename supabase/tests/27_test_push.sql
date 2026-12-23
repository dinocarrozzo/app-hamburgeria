-- 0031: notifica di prova dell'app clienti (decisions §51). Prefisso UUID 0027.
begin;
create extension if not exists pgtap;
select plan(14);

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0027-0000000000c1', 'c1-27@x.it', '{"full_name":"C1"}'),
  ('00000000-0000-0000-0027-0000000000c2', 'c2-27@x.it', '{"full_name":"C2"}'),
  ('00000000-0000-0000-0027-0000000000e1', 'e1-27@x.it', '{}');
insert into public.push_tokens (user_id, token, platform, app) values
  ('00000000-0000-0000-0027-0000000000c1', 'tok-c1-27', 'android', 'customer'),
  ('00000000-0000-0000-0027-0000000000c2', 'tok-c2-27', 'android', 'customer'),
  ('00000000-0000-0000-0027-0000000000e1', 'tok-e1-27', 'android', 'staff');

select ok(has_function_privilege('authenticated', 'public.send_test_push()', 'execute'), 'authenticated può eseguirla');
select ok(not has_function_privilege('anon', 'public.send_test_push()', 'execute')
      and not has_function_privilege('service_role', 'public.send_test_push()', 'execute'), 'anon e service_role no');
select is((select pronargs from pg_proc where oid = 'public.send_test_push()'::regprocedure), 0::smallint,
  'nessun parametro: il destinatario non si può scegliere');

set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok('select public.send_test_push()', 'P0001', 'not_authenticated', 'senza utente');
set local request.jwt.claim.sub = '00000000-0000-0000-0027-0000000000e1';
select throws_ok('select public.send_test_push()', 'P0001', 'no_token', 'un token di un''altra app non basta');
set local request.jwt.claim.sub = '00000000-0000-0000-0027-0000000000c1';
select lives_ok('select public.send_test_push()', 'prima prova');
select throws_ok('select public.send_test_push()', 'P0001', 'too_many_requests', 'seconda prova entro 60 s');
set local request.jwt.claim.sub = '00000000-0000-0000-0027-0000000000c2';
select lives_ok('select public.send_test_push()', 'il limite è per utente');
reset role;

select is((select count(*) from public.notifications_outbox where kind = 'test_push' and user_id = '00000000-0000-0000-0027-0000000000c1'),
  1::bigint, 'una sola riga per chi ha chiamato');
select is((select app || payload::text from public.notifications_outbox where kind = 'test_push' and user_id = '00000000-0000-0000-0027-0000000000c1'),
  'customer{}', 'app customer, nessun dato nel payload');
select is((select next_attempt_at - created_at from public.notifications_outbox where kind = 'test_push' and user_id = '00000000-0000-0000-0027-0000000000c1'),
  interval '10 seconds', 'parte dopo 10 secondi');

-- dopo 60 secondi esatti si può di nuovo; a 59 no
update public.notifications_outbox set created_at = now() - interval '59 seconds' where kind = 'test_push';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0027-0000000000c1';
select throws_ok('select public.send_test_push()', 'P0001', 'too_many_requests', 'dopo 59 s ancora no');
reset role;
update public.notifications_outbox set created_at = now() - interval '60 seconds' where kind = 'test_push';
set local role authenticated;
select lives_ok('select public.send_test_push()', 'dopo 60 s sì');
reset role;
select is((select count(*) from public.notifications_outbox where kind = 'test_push' and user_id = '00000000-0000-0000-0027-0000000000c1'),
  2::bigint, 'seconda riga accodata');

select * from finish();
rollback;
