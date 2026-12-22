-- 0028: telefono della sede (decisions §43). Prefisso UUID 0024.
begin;
create extension if not exists pgtap;
select plan(16);

select has_column('public', 'locations', 'phone', 'locations.phone esiste');
select col_type_is('public', 'locations', 'phone', 'text', 'phone è text');
select col_is_null('public', 'locations', 'phone', 'phone è facoltativo');
select col_hasnt_default('public', 'locations', 'phone', 'phone senza valore predefinito');

insert into public.locations (id, name, opening_hours) values
  ('00000000-0000-0000-0024-0000000000a1', 'Senza telefono', '{}'),
  ('00000000-0000-0000-0024-0000000000a2', 'Con telefono', '{}');
update public.locations set phone = '+39 0832 123456' where id = '00000000-0000-0000-0024-0000000000a2';

select is((select phone from public.locations where id = '00000000-0000-0000-0024-0000000000a1'), null,
  'una sede esistente o nuova resta senza telefono');
select is((select phone from public.locations where id = '00000000-0000-0000-0024-0000000000a2'), '+39 0832 123456',
  'il telefono si salva così com''è');

-- formati validi
select lives_ok($$update public.locations set phone = '0832123456' where id = '00000000-0000-0000-0024-0000000000a1'$$,
  'numero fisso senza prefisso');
select lives_ok($$update public.locations set phone = '+39 333 123 4567' where id = '00000000-0000-0000-0024-0000000000a1'$$,
  'cellulare con prefisso e spazi');
select lives_ok($$update public.locations set phone = '(0832) 12-34-56' where id = '00000000-0000-0000-0024-0000000000a1'$$,
  'parentesi e trattini');
select lives_ok($$update public.locations set phone = null where id = '00000000-0000-0000-0024-0000000000a1'$$,
  'si può svuotare con null');

-- formati non validi
select throws_ok($$update public.locations set phone = '' where id = '00000000-0000-0000-0024-0000000000a1'$$,
  '23514', null, 'la stringa vuota non è un telefono');
select throws_ok($$update public.locations set phone = 'chiama Mario' where id = '00000000-0000-0000-0024-0000000000a1'$$,
  '23514', null, 'lettere non ammesse');
select throws_ok($$update public.locations set phone = '12345' where id = '00000000-0000-0000-0024-0000000000a1'$$,
  '23514', null, 'troppo corto');
select throws_ok($$update public.locations set phone = '0832+123456' where id = '00000000-0000-0000-0024-0000000000a1'$$,
  '23514', null, '«+» solo all''inizio');

-- lettura pubblica (come il resto della sede) e scrittura solo admin
set local role anon;
select is((select phone from public.locations where id = '00000000-0000-0000-0024-0000000000a2'), '+39 0832 123456',
  'anon legge il telefono della sede');
select throws_ok($$update public.locations set phone = '0832999999' where id = '00000000-0000-0000-0024-0000000000a2'$$,
  '42501', null, 'anon non può modificare il telefono');
reset role;

select * from finish();
rollback;
