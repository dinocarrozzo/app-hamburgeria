begin;
create extension if not exists pgtap;
select plan(63);

-- ===========================================================================
-- Report di fine turno (0014): shift_report_rows / shift_report_summary.
-- Fixture (superutente). Prefissi UUID: 0001 utenti, 0002 sedi, 0003 prodotti, 0007 categorie,
-- 0009 chiavi di idempotenza (= numero dell'ordine di test).
-- Prezzi: Patatine 3.00, Bibita 2.50, consegna Lequile 2.00. Ordine con q Patatine + 1 Bibita:
--   q=1 -> 3.00 + 2.50 + 2.00 = 7.50; q=2 -> 10.50; q=3 -> 13.50; q=4 -> 16.50.
-- Gli orari di presa/consegna sono spostati come fixture (now() è fisso nella transazione) così le
-- durate sono note: durata = delivered_at - rider_claimed_at.
-- ===========================================================================
insert into public.locations (id, name, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes) values
  ('00000000-0000-0000-0002-000000000001', 'Lequile', '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true, true, 2.00, 30),
  ('00000000-0000-0000-0002-000000000002', 'Lecce',   '{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}', true, true, 1.00, 30);
insert into public.categories (id, name) values ('00000000-0000-0000-0007-000000000001', 'Contorni');
insert into public.products (id, category_id, name, base_price) values
  ('00000000-0000-0000-0003-000000000001', '00000000-0000-0000-0007-000000000001', 'Patatine', 3.00),
  ('00000000-0000-0000-0003-000000000002', '00000000-0000-0000-0007-000000000001', 'Bibita', 2.50);
insert into public.location_products (location_id, product_id)
  select '00000000-0000-0000-0002-000000000001', p from unnest(array['00000000-0000-0000-0003-000000000001', '00000000-0000-0000-0003-000000000002']::uuid[]) p;

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0001-0000000000c1', 'c1@x.it', '{"full_name":"Mario Rossi"}'),
  ('00000000-0000-0000-0001-0000000000a1', 'r1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a2', 'r2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000a3', 'r3@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000e1', 'e1@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000e2', 'e2@x.it', '{}'),
  ('00000000-0000-0000-0001-0000000000ad', 'ad@x.it', '{}');
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000001'
 where id in ('00000000-0000-0000-0001-0000000000a1', '00000000-0000-0000-0001-0000000000a2');
update public.profiles set role = 'rider', location_id = '00000000-0000-0000-0002-000000000002' where id = '00000000-0000-0000-0001-0000000000a3';
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000001' where id = '00000000-0000-0000-0001-0000000000e1';
update public.profiles set role = 'staff', location_id = '00000000-0000-0000-0002-000000000002' where id = '00000000-0000-0000-0001-0000000000e2';
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0001-0000000000ad';

create schema test_h;
grant usage on schema test_h to authenticated, anon;
create function test_h.k(n int) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0009-' || lpad(n::text, 12, '0'))::uuid $$;
create function test_h.ready(p_id uuid) returns uuid language sql security definer as
$$ update public.orders set status = 'pronto', promised_time = now() + interval '30 minutes' where id = p_id returning id $$;
-- ordine n (consegna, q Patatine + 1 Bibita) del cliente corrente con nome 'Cliente <x>', poi 'pronto'
create function test_h.po(n int, q int, p_name text) returns uuid language sql as $$
  select test_h.ready(public.place_order(
    p_idempotency_key => test_h.k(n), p_location_id => '00000000-0000-0000-0002-000000000001', p_type => 'delivery',
    p_time_mode => 'asap', p_requested_time => null, p_phone => '333 1234567', p_email => null,
    p_address => 'Via Roma ' || n || ', Lequile', p_note => 'Suonare due volte',
    p_items => jsonb_build_array(
      jsonb_build_object('product_id', '00000000-0000-0000-0003-000000000001', 'quantity', q),
      jsonb_build_object('product_id', '00000000-0000-0000-0003-000000000002', 'quantity', 1)),
    p_customer_name => 'Cliente ' || p_name, p_address_notes => 'Scala B, citofono'))
$$;
create function test_h.oid(n int) returns uuid language sql stable security definer as
$$ select id from public.orders where idempotency_key = test_h.k(n) $$;
-- FIXTURE: presa p_claim minuti fa e consegna p_deliv minuti fa (null = non toccare delivered_at)
create function test_h.times(n int, p_claim int, p_deliv int) returns void language sql security definer as $$
  update public.orders set rider_claimed_at = now() - make_interval(mins => p_claim),
                           delivered_at = case when p_deliv is null then delivered_at else now() - make_interval(mins => p_deliv) end
   where idempotency_key = test_h.k(n)
$$;
create function test_h.shift(p_rider uuid) returns uuid language sql stable security definer as
$$ select id from public.rider_shifts where rider_id = p_rider order by started_at desc, id limit 1 $$;
-- righe del report come testo: stato|nome|indirizzo|presa (min fa)|consegna (min fa)|durata|totale|pagamento
create function test_h.rows(p_shift uuid) returns text language sql as $$
  select string_agg(r.status || '|' || coalesce(r.customer_name, '-') || '|' || r.address || '|'
                    || extract(epoch from now() - r.claimed_at)::int / 60 || '|'
                    || coalesce((extract(epoch from now() - r.delivered_at)::int / 60)::text, '-') || '|'
                    || coalesce(r.duration_seconds::text, '-') || '|' || r.total || '|' || coalesce(r.paid_with, '-'), E'\n')
    from public.shift_report_rows(p_shift) r
$$;
create function test_h.summ(p_shift uuid) returns text language sql as $$
  select s ->> 'deliveries' || '|' || coalesce(s ->> 'avg_duration_seconds', 'null') || '|' || (s ->> 'cash_total') || '|'
      || (s ->> 'pos_total') || '|' || (s ->> 'unspecified_total') || '|' || (s ->> 'cancelled') || '|' || (s ->> 'in_progress') || '|'
      || (s ->> 'partial')
    from public.shift_report_summary(p_shift) s
$$;
grant execute on all functions in schema test_h to authenticated, anon;

-- ===========================================================================
-- Catalogo
-- ===========================================================================
select ok((select prosecdef and 'search_path=""' = any(proconfig) and provolatile = 's' from pg_proc where oid = f::regprocedure),
  f || ': security definer, stable, search_path vuoto')
  from unnest(array['public.shift_report_rows(uuid)', 'public.shift_report_summary(uuid)']) f;
select is((select proacl::text from pg_proc where oid = f::regprocedure), '{postgres=X/postgres,authenticated=X/postgres}',
  f || ': EXECUTE solo a authenticated (niente PUBLIC/anon/service_role)')
  from unnest(array['public.shift_report_rows(uuid)', 'public.shift_report_summary(uuid)']) f;
select is(pg_get_function_result('public.shift_report_rows(uuid)'::regprocedure),
  'TABLE(order_id uuid, status text, customer_name text, address text, claimed_at timestamp with time zone, delivered_at timestamp with time zone, duration_seconds integer, total numeric, paid_with text)',
  'shift_report_rows: colonne esatte (niente telefono, email, nota, note dell''indirizzo)');
select is(pg_get_function_result('public.shift_report_summary(uuid)'::regprocedure), 'jsonb', 'shift_report_summary restituisce jsonb');

-- ===========================================================================
-- Turno 1 di r1: consegne di vario esito
--   1 Cliente A q2 10.50 contanti, presa 40' fa, consegna 20' fa -> 1200 s
--   2 Cliente B q3 13.50 POS,      presa 30' fa, consegna 15' fa ->  900 s
--   3 Cliente C q1  7.50 contanti, presa 20' fa, consegna 10' fa ->  600 s
--   4 Cliente D q4 16.50 completata dallo staff (pagamento non indicato), presa 50' fa, consegna 25' fa -> 1500 s
--   5 Cliente E q2 10.50 annullata dallo staff durante la consegna, presa 5' fa (esclusa dai totali)
--   6 Cliente F q1  7.50 presa e rilasciata da r1 (non è del turno: non compare)
--   7 Cliente G q1  7.50 ancora in consegna, presa 1' fa (esclusa dai totali, riepilogo parziale)
-- Turno di r2: 8 Cliente H q2 10.50 contanti 1000 s; 9 Cliente I q1 7.50 POS 1001.6 s (troncati a 1001).
-- ===========================================================================
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select lives_ok($$select test_h.po(1, 2, 'A'), test_h.po(2, 3, 'B'), test_h.po(3, 1, 'C'), test_h.po(4, 4, 'D'), test_h.po(5, 2, 'E'),
                         test_h.po(6, 1, 'F'), test_h.po(7, 1, 'G'), test_h.po(8, 2, 'H'), test_h.po(9, 1, 'I')$$, 'c1: nove ordini pronti');
select is((select string_agg(total::text, ',' order by idempotency_key) from public.orders), '10.50,13.50,7.50,16.50,10.50,7.50,7.50,10.50,7.50',
  'totali degli ordini come calcolati a mano');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok($$select public.start_shift()$$, 'r1 apre il turno 1');
select lives_ok(format('select public.claim_delivery(%L), public.complete_delivery(%L, ''cash'')', test_h.oid(1), test_h.oid(1)), 'r1: 1 consegnata, contanti');
select lives_ok(format('select public.claim_delivery(%L), public.complete_delivery(%L, ''pos'')', test_h.oid(2), test_h.oid(2)), 'r1: 2 consegnata, POS');
select lives_ok(format('select public.claim_delivery(%L), public.complete_delivery(%L, ''cash'')', test_h.oid(3), test_h.oid(3)), 'r1: 3 consegnata, contanti');
select lives_ok(format('select public.claim_delivery(%L), public.claim_delivery(%L), public.claim_delivery(%L), public.claim_delivery(%L)',
  test_h.oid(4), test_h.oid(5), test_h.oid(6), test_h.oid(7)), 'r1 prende 4, 5, 6 e 7');
select lives_ok(format('select public.release_delivery(%L)', test_h.oid(6)), 'r1 rilascia la 6');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select public.set_order_status(%L, ''completato'')', test_h.oid(4)), 'lo staff completa la 4 dal pannello');
select lives_ok(format('select public.cancel_order(%L)', test_h.oid(5)), 'lo staff annulla la 5 in consegna');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select lives_ok($$select public.start_shift()$$, 'r2 apre il suo turno');
select lives_ok(format('select public.claim_delivery(%L), public.complete_delivery(%L, ''cash''), public.claim_delivery(%L), public.complete_delivery(%L, ''pos'')',
  test_h.oid(8), test_h.oid(8), test_h.oid(9), test_h.oid(9)), 'r2: 8 contanti, 9 POS');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a3';
select lives_ok($$select public.start_shift()$$, 'r3 (Lecce) apre un turno senza consegne');
reset role;
-- FIXTURE: orari noti
do $$ begin
  perform test_h.times(1, 40, 20), test_h.times(2, 30, 15), test_h.times(3, 20, 10), test_h.times(4, 50, 25),
          test_h.times(5, 5, null), test_h.times(7, 1, null);
end $$;
update public.orders set rider_claimed_at = now() - interval '30 minutes', delivered_at = now() - interval '30 minutes' + interval '1000 seconds' where id = test_h.oid(8);
update public.orders set rider_claimed_at = now() - interval '29 minutes', delivered_at = now() - interval '29 minutes' + interval '1001.6 seconds' where id = test_h.oid(9);
-- FIXTURE incoerente: la 6 (rilasciata, 'pronto') con ancora il turno 1: non deve comparire
update public.orders set rider_shift_id = test_h.shift('00000000-0000-0000-0001-0000000000a1') where id = test_h.oid(6);
create temp table sh on commit drop as
  select test_h.shift('00000000-0000-0000-0001-0000000000a1') as s1, test_h.shift('00000000-0000-0000-0001-0000000000a2') as s2,
         test_h.shift('00000000-0000-0000-0001-0000000000a3') as s3;
grant select on sh to authenticated, anon;

-- ===========================================================================
-- Autorizzazioni
-- ===========================================================================
set local role anon;
select throws_ok(format('select * from public.shift_report_rows(%L)', (select s1 from sh)), '42501', 'permission denied for function shift_report_rows', 'anon: righe negate');
select throws_ok(format('select public.shift_report_summary(%L)', (select s1 from sh)), '42501', 'permission denied for function shift_report_summary', 'anon: riepilogo negato');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '';
select throws_ok(format('select * from public.shift_report_rows(%L)', (select s1 from sh)), 'P0001', 'not_authenticated', 'senza sessione: righe -> not_authenticated');
select throws_ok(format('select public.shift_report_summary(%L)', (select s1 from sh)), 'P0001', 'not_authenticated', 'senza sessione: riepilogo -> not_authenticated');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select throws_ok($$select * from public.shift_report_rows('00000000-0000-0000-0000-00000000ffff')$$, 'P0001', 'shift_not_found', 'turno inesistente: righe -> shift_not_found');
select throws_ok($$select public.shift_report_summary(null)$$, 'P0001', 'shift_not_found', 'turno null: riepilogo -> shift_not_found');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000c1';
select throws_ok(format('select * from public.shift_report_rows(%L)', (select s1 from sh)), 'P0001', 'forbidden', 'righe del turno 1: cliente (con ordini nel turno) -> forbidden');
select throws_ok(format('select public.shift_report_summary(%L)', (select s1 from sh)), 'P0001', 'forbidden', 'riepilogo del turno 1: cliente (con ordini nel turno) -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select throws_ok(format('select * from public.shift_report_rows(%L)', (select s1 from sh)), 'P0001', 'forbidden', 'righe del turno 1: un altro rider -> forbidden');
select throws_ok(format('select public.shift_report_summary(%L)', (select s1 from sh)), 'P0001', 'forbidden', 'riepilogo del turno 1: un altro rider -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select throws_ok(format('select * from public.shift_report_rows(%L)', (select s1 from sh)), 'P0001', 'forbidden', 'righe del turno 1: staff di unaltra sede -> forbidden');
select throws_ok(format('select public.shift_report_summary(%L)', (select s1 from sh)), 'P0001', 'forbidden', 'riepilogo del turno 1: staff di unaltra sede -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a3';
select throws_ok(format('select * from public.shift_report_rows(%L)', (select s1 from sh)), 'P0001', 'forbidden', 'righe del turno 1: rider di unaltra sede -> forbidden');
select throws_ok(format('select public.shift_report_summary(%L)', (select s1 from sh)), 'P0001', 'forbidden', 'riepilogo del turno 1: rider di unaltra sede -> forbidden');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select lives_ok(format('select count(*) from public.shift_report_rows(%L)', (select s1 from sh)), 'righe del turno 1: il rider del turno le legge');
select lives_ok(format('select public.shift_report_summary(%L)', (select s1 from sh)), 'riepilogo del turno 1: il rider del turno lo legge');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select lives_ok(format('select count(*) from public.shift_report_rows(%L)', (select s1 from sh)), 'righe del turno 1: staff della sede le legge');
select lives_ok(format('select public.shift_report_summary(%L)', (select s1 from sh)), 'riepilogo del turno 1: staff della sede lo legge');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select lives_ok(format('select count(*) from public.shift_report_rows(%L)', (select s1 from sh)), 'righe del turno 1: admin le legge');
select lives_ok(format('select public.shift_report_summary(%L)', (select s1 from sh)), 'riepilogo del turno 1: admin lo legge');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e2';
select lives_ok(format('select public.shift_report_summary(%L)', (select s3 from sh)), 'staff Lecce legge il turno di r3 (Lecce)');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select throws_ok(format('select public.shift_report_summary(%L)', (select s3 from sh)), 'P0001', 'forbidden', 'staff Lequile non legge il turno di Lecce');

-- ===========================================================================
-- Contenuto: righe e riepilogo calcolati a mano
-- ===========================================================================
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is(test_h.rows((select s1 from sh)),
  'completato|Cliente D|Via Roma 4, Lequile|50|25|1500|16.50|-' || E'\n' ||
  'completato|Cliente A|Via Roma 1, Lequile|40|20|1200|10.50|cash' || E'\n' ||
  'completato|Cliente B|Via Roma 2, Lequile|30|15|900|13.50|pos' || E'\n' ||
  'completato|Cliente C|Via Roma 3, Lequile|20|10|600|7.50|cash' || E'\n' ||
  'annullato|Cliente E|Via Roma 5, Lequile|5|-|-|10.50|-' || E'\n' ||
  'in_consegna|Cliente G|Via Roma 7, Lequile|1|-|-|7.50|-',
  'turno 1: righe per ora di presa; annullata e in corso elencate senza durata; rilasciata (6) e turni altrui assenti');
select is((select array_agg(order_id order by claimed_at) from public.shift_report_rows((select s1 from sh))),
  array[test_h.oid(4), test_h.oid(1), test_h.oid(2), test_h.oid(3), test_h.oid(5), test_h.oid(7)], 'turno 1: id degli ordini');
select ok(not exists (select 1 from public.shift_report_rows((select s1 from sh)) r
                    where (to_jsonb(r) - 'order_id' - 'claimed_at' - 'delivered_at')::text ~* '(333|Suonare|Scala|citofono|@)'),
  'righe senza telefono, email, nota, note dell''indirizzo');
-- deliveries 4; durata media (1500+1200+900+600)/4 = 1050; contanti 10.50+7.50 = 18.00; POS 13.50;
-- non indicato 16.50; annullate 1; in corso 1; turno aperto -> parziale
select is(test_h.summ((select s1 from sh)), '4|1050|18.00|13.50|16.50|1|1|true', 'turno 1 aperto: riepilogo parziale calcolato a mano');
select is((select array_agg(k order by k) from jsonb_object_keys(public.shift_report_summary((select s1 from sh))) k),
  array['avg_duration_seconds', 'cancelled', 'cash_total', 'deliveries', 'ended_at', 'in_progress', 'partial', 'pos_total', 'shift_id', 'started_at', 'unspecified_total'],
  'riepilogo: chiavi esatte');
select is((select (s ->> 'shift_id')::uuid = (select s1 from sh) and (s ->> 'started_at')::timestamptz = now() and s -> 'ended_at' = 'null'::jsonb
             from public.shift_report_summary((select s1 from sh)) s), true, 'riepilogo: id, inizio e fine (null) del turno');
select is((select jsonb_typeof(s -> 'cash_total') || jsonb_typeof(s -> 'deliveries') || jsonb_typeof(s -> 'partial') from public.shift_report_summary((select s1 from sh)) s),
  'numbernumberboolean', 'riepilogo: importi e conteggi numerici, parziale booleano');

-- la consegna in corso si conclude (POS, 60 s): consegne 5, media (4200+60)/5 = 852, POS 21.00
select lives_ok(format('select public.complete_delivery(%L, ''pos'')', test_h.oid(7)), 'r1 consegna la 7 con POS');
select is(test_h.summ((select s1 from sh)), '5|852|18.00|21.00|16.50|1|0|true', 'dopo la 7: riepilogo aggiornato, ancora parziale');
select lives_ok($$select public.end_shift()$$, 'r1 chiude il turno');
select is(test_h.summ((select s1 from sh)), '5|852|18.00|21.00|16.50|1|0|false', 'turno chiuso: riepilogo definitivo');
select is((select (s ->> 'ended_at')::timestamptz = now() from public.shift_report_summary((select s1 from sh)) s), true, 'riepilogo: fine del turno');

-- turno di r2: media (1000+1001.6)/2 = 1000.8 -> arrotondata a 1001; durata della riga troncata a 1001
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a2';
select is(test_h.summ((select s2 from sh)), '2|1001|10.50|7.50|0.00|0|0|true', 'turno di r2: media 1000.8 arrotondata a 1001, totali separati');
select is((select string_agg(duration_seconds::text, ',' order by claimed_at) from public.shift_report_rows((select s2 from sh))), '1000,1001', 'turno di r2: durate in secondi interi (1001.6 troncato)');
-- turno senza consegne
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a3';
select is(test_h.summ((select s3 from sh)), '0|null|0.00|0.00|0.00|0|0|true', 'turno senza consegne: zeri e media nulla');
select is((select count(*) from public.shift_report_rows((select s3 from sh))), 0::bigint, 'turno senza consegne: nessuna riga');

-- ===========================================================================
-- Minimizzazione: il rider legge le righe (nomi e indirizzi) solo fino a 12 ore dalla fine del
-- turno; il riepilogo (senza dati personali) sempre. Staff e admin sempre.
-- ===========================================================================
reset role;
update public.rider_shifts set started_at = now() - interval '20 hours', ended_at = now() - interval '11 hours 59 minutes' where id = (select s1 from sh); -- FIXTURE
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select is((select count(*) from public.shift_report_rows((select s1 from sh))), 6::bigint, 'turno finito 11h59m fa: il rider legge ancora le righe');
reset role;
update public.rider_shifts set ended_at = now() - interval '13 hours' where id = (select s1 from sh); -- FIXTURE
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000a1';
select throws_ok(format('select * from public.shift_report_rows(%L)', (select s1 from sh)), 'P0001', 'forbidden', 'turno finito 13 ore fa: righe negate al rider');
select is(test_h.summ((select s1 from sh)), '5|852|18.00|21.00|16.50|1|0|false', 'turno finito 13 ore fa: il rider legge ancora il riepilogo');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is((select count(*) from public.shift_report_rows((select s1 from sh))), 6::bigint, 'turno finito 13 ore fa: lo staff della sede legge le righe');
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000ad';
select is((select count(*) from public.shift_report_rows((select s1 from sh))), 6::bigint, 'turno finito 13 ore fa: l''admin legge le righe');
-- account del rider cancellato: il turno resta (rider null) e lo staff ne legge il report
reset role;
delete from auth.users where id = '00000000-0000-0000-0001-0000000000a1';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0001-0000000000e1';
select is(test_h.summ((select s1 from sh)), '5|852|18.00|21.00|16.50|1|0|false', 'rider cancellato: lo staff legge ancora il riepilogo del turno');
reset role;

select * from finish();
rollback;
