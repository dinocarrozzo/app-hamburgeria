-- supabase/menu/special_burger_aggiunte.sql (decisions §42): gruppi a domande per Special Burgers e
-- Smashburger, idempotente, senza toccare le altre categorie. Prefisso UUID 0023.
-- Lo script si include con \i (ROOT arriva da scripts/test-db.sh).
begin;
create extension if not exists pgtap;
select plan(33);

insert into public.categories (id, name) values
  ('00000000-0000-0000-0023-0000000000c1', 'Special Burgers'),
  ('00000000-0000-0000-0023-0000000000c2', 'Smashburger'),
  ('00000000-0000-0000-0023-0000000000c3', 'Panini fai da te');
insert into public.products (id, category_id, name, description, base_price) values
  ('00000000-0000-0000-0023-0000000000b0', '00000000-0000-0000-0023-0000000000c1', '3 Double', 'Doppio hamburger di manzo da 150g', 15),
  ('00000000-0000-0000-0023-0000000000b1', '00000000-0000-0000-0023-0000000000c1', 'Singolo', 'Hamburger di manzo, cheddar, bacon', 10),
  ('00000000-0000-0000-0023-0000000000b2', '00000000-0000-0000-0023-0000000000c1', 'Doppio', 'Doppio burger con salsa', 12),
  ('00000000-0000-0000-0023-0000000000b3', '00000000-0000-0000-0023-0000000000c1', 'Con Formula', 'Pulled pork', 8),
  ('00000000-0000-0000-0023-0000000000b4', '00000000-0000-0000-0023-0000000000c2', 'Smash Extra', 'Hamburger smash', 8),
  ('00000000-0000-0000-0023-0000000000b5', '00000000-0000-0000-0023-0000000000c2', 'Smash Formato', 'Hamburger smash', 8),
  ('00000000-0000-0000-0023-0000000000b6', '00000000-0000-0000-0023-0000000000c3', 'Fai da te', 'Costruiscilo tu', 7);
insert into public.product_ingredients (product_id, name) values
  ('00000000-0000-0000-0023-0000000000b1', 'Cheddar'), ('00000000-0000-0000-0023-0000000000b1', 'Bacon'),
  ('00000000-0000-0000-0023-0000000000b1', 'Salsa BBQ');
-- riferimento: 3 Double
insert into public.option_groups (id, product_id, name, min_select, max_select) values
  ('00000000-0000-0000-0023-0000000000f1', '00000000-0000-0000-0023-0000000000b0', 'Salse', 0, 14),
  ('00000000-0000-0000-0023-0000000000f2', '00000000-0000-0000-0023-0000000000b0', 'Condimenti a pagamento', 0, 20),
  ('00000000-0000-0000-0023-0000000000f3', '00000000-0000-0000-0023-0000000000b0', 'Pane', 0, 1);
insert into public.options (id, group_id, name, extra_price) values
  ('00000000-0000-0000-0023-0000000000e1', '00000000-0000-0000-0023-0000000000f1', 'Barbecue', 0),
  ('00000000-0000-0000-0023-0000000000e2', '00000000-0000-0000-0023-0000000000f1', 'Burger', 0),
  ('00000000-0000-0000-0023-0000000000e3', '00000000-0000-0000-0023-0000000000f2', 'Cheddar', 1.00),
  ('00000000-0000-0000-0023-0000000000e4', '00000000-0000-0000-0023-0000000000f2', 'Scamorza', 1.00),
  ('00000000-0000-0000-0023-0000000000e5', '00000000-0000-0000-0023-0000000000f2', 'Funghi', 0.50),
  ('00000000-0000-0000-0023-0000000000e6', '00000000-0000-0000-0023-0000000000f2', 'Bacon affumicato', 1.50),
  ('00000000-0000-0000-0023-0000000000e7', '00000000-0000-0000-0023-0000000000f3', 'Pane senza glutine', 3.00);
-- Con Formula: già condimenti a pagamento (con un formaggio) e Formula
insert into public.option_groups (id, product_id, name, min_select, max_select) values
  ('00000000-0000-0000-0023-0000000000f4', '00000000-0000-0000-0023-0000000000b3', 'Formula', 1, 1),
  ('00000000-0000-0000-0023-0000000000f5', '00000000-0000-0000-0023-0000000000b3', 'Condimenti a pagamento', 0, 20);
insert into public.options (id, group_id, name, extra_price) values
  ('00000000-0000-0000-0023-0000000000e8', '00000000-0000-0000-0023-0000000000f4', 'Scelgo io', 0),
  ('00000000-0000-0000-0023-0000000000e9', '00000000-0000-0000-0023-0000000000f5', 'Emmental', 1.00),
  ('00000000-0000-0000-0023-0000000000ea', '00000000-0000-0000-0023-0000000000f5', 'Funghi', 0.50);
-- Smash Extra: ha già Extra; Smash Formato: ha già Formato; Fai da te: non va toccato
insert into public.option_groups (id, product_id, name, min_select, max_select) values
  ('00000000-0000-0000-0023-0000000000f6', '00000000-0000-0000-0023-0000000000b4', 'Extra', 0, 2),
  ('00000000-0000-0000-0023-0000000000f7', '00000000-0000-0000-0023-0000000000b5', 'Formato', 1, 1),
  ('00000000-0000-0000-0023-0000000000f8', '00000000-0000-0000-0023-0000000000b6', 'Base', 1, 1);
insert into public.options (id, group_id, name, extra_price) values
  ('00000000-0000-0000-0023-0000000000eb', '00000000-0000-0000-0023-0000000000f6', 'Extra cheese', 1.00),
  ('00000000-0000-0000-0023-0000000000ec', '00000000-0000-0000-0023-0000000000f7', 'Single', 0),
  ('00000000-0000-0000-0023-0000000000ed', '00000000-0000-0000-0023-0000000000f7', 'Doppio', 3.00),
  ('00000000-0000-0000-0023-0000000000ee', '00000000-0000-0000-0023-0000000000f8', 'Cheddar', 1.00);

create schema t23;
create function t23.grp(p_prod text, p_name text) returns uuid language sql stable as $$
  select id from public.option_groups where product_id = ('00000000-0000-0000-0023-0000000000b' || p_prod)::uuid and name = p_name $$;
create function t23.opts(p_prod text, p_group text) returns text language sql stable as $$
  select coalesce(string_agg(o.name || '=' || o.extra_price, ',' order by o.name), '')
    from public.options o where o.group_id = t23.grp(p_prod, p_group) $$;
create function t23.names(p_prod text) returns text language sql stable as $$
  select coalesce(string_agg(name, ',' order by sort_order, name), '') from public.option_groups
   where product_id = ('00000000-0000-0000-0023-0000000000b' || p_prod)::uuid $$;
create function t23.snap() returns text language sql stable as $$
  select md5(coalesce((select string_agg(row(g.*)::text, ';' order by g.id) from public.option_groups g), '') ||
             coalesce((select string_agg(row(o.*)::text, ';' order by o.id) from public.options o), '')) $$;
create function t23.snap_fdt() returns text language sql stable as $$
  select md5(coalesce((select string_agg(row(g.*)::text, ';' order by g.id) from public.option_groups g where g.product_id = '00000000-0000-0000-0023-0000000000b6'), '') ||
             coalesce((select string_agg(row(o.*)::text, ';' order by o.id) from public.options o join public.option_groups g on g.id = o.group_id where g.product_id = '00000000-0000-0000-0023-0000000000b6'), '')) $$;
create temp table before_fdt as select t23.snap_fdt() as s;

\set sbafile :ROOT '/supabase/menu/special_burger_aggiunte.sql'
\i :sbafile

-- «Singolo» (Special, ingredienti: cheddar, bacon, salsa BBQ)
select is(t23.names('1'), 'Salse,Formaggio fuso,Formato,Condimenti a pagamento,Pane', 'Singolo: i 5 gruppi, nell''ordine delle domande');
select is(t23.opts('1', 'Salse'), 'Burger=0.00', 'Singolo: salse dal riferimento senza Barbecue (già in ricetta: Salsa BBQ)');
select is(t23.opts('1', 'Formaggio fuso'), 'Scamorza=1.00', 'Singolo: formaggio fuso senza Cheddar (già in ricetta), prezzo del riferimento');
select is(t23.opts('1', 'Condimenti a pagamento'), 'Funghi=0.50', 'Singolo: altri ingredienti senza Bacon (già in ricetta) e senza formaggi');
select is(t23.opts('1', 'Pane'), 'Pane senza glutine=3.00', 'Singolo: pane senza glutine +3,00');
select is(t23.opts('1', 'Formato'), 'Doppia carne=4.00,Normale=0.00', 'Singolo: Formato Normale / Doppia carne +4,00 (Special Burgers)');
select is((select min_select || '-' || max_select from public.option_groups where id = t23.grp('1', 'Formato')), '1-1', 'Formato obbligatorio 1-1');
select is((select min_select || '-' || max_select from public.option_groups where id = t23.grp('1', 'Formaggio fuso')), '0-3', 'Formaggio fuso facoltativo 0-3');
select is((select question from public.option_groups where id = t23.grp('1', 'Salse')), 'Vuoi aggiungere salse?', 'domanda salse');
select is((select question from public.option_groups where id = t23.grp('1', 'Formaggio fuso')), 'Vuoi aggiungere formaggio fuso?', 'domanda formaggio fuso');
select is((select question from public.option_groups where id = t23.grp('1', 'Formato')), 'Hai fame esagerata? (doppia carne)', 'domanda doppia carne');
select is((select question from public.option_groups where id = t23.grp('1', 'Condimenti a pagamento')), 'Vuoi aggiungere altri ingredienti?', 'domanda altri ingredienti');
select is((select question from public.option_groups where id = t23.grp('1', 'Pane')), 'Vuoi il pane senza glutine?', 'domanda pane s/g');
select is((select array_agg(sort_order order by sort_order) from public.option_groups where product_id = '00000000-0000-0000-0023-0000000000b1'), array[10,20,30,50,60], 'sort_order 10/20/30/50/60');

-- «3 Double» (riferimento): i formaggi si spostano con lo stesso id opzione
select is((select group_id from public.options where id = '00000000-0000-0000-0023-0000000000e3'), t23.grp('0', 'Formaggio fuso'), 'riferimento: Cheddar spostato in Formaggio fuso (stesso id)');
select is(t23.opts('0', 'Condimenti a pagamento'), 'Bacon affumicato=1.50,Funghi=0.50', 'riferimento: restano gli altri condimenti');
select is(t23.names('0'), 'Salse,Formaggio fuso,Condimenti a pagamento,Pane', 'riferimento: già doppio per la descrizione, nessun Formato');
-- «Doppio»: già doppio, nessuna doppia carne
select ok(t23.grp('2', 'Formato') is null, 'Doppio: nessun Formato (descrizione «doppio burger»)');
-- «Con Formula»: niente Formato; il formaggio presente si sposta
select ok(t23.grp('3', 'Formato') is null, 'Con Formula: nessun Formato');
select is(t23.opts('3', 'Formaggio fuso'), 'Cheddar=1.00,Emmental=1.00,Scamorza=1.00', 'Con Formula: Emmental spostato + Cheddar e Scamorza copiati');
select is(t23.opts('3', 'Condimenti a pagamento'), 'Funghi=0.50', 'Con Formula: restano i condimenti non formaggio');
-- Smashburger con Extra: solo salse, formato (+3,00), pane; niente formaggio/altri ingredienti
select is(t23.names('4'), 'Salse,Formato,Extra,Pane', 'Smash Extra: salse, formato, extra, pane (niente formaggio fuso né altri ingredienti)');
select is(t23.opts('4', 'Formato'), 'Doppia carne=3.00,Normale=0.00', 'Smash Extra: doppia carne +3,00 (Smashburger)');
select is((select question from public.option_groups where id = t23.grp('4', 'Extra')), 'Vuoi aggiungere extra formaggio o bacon?', 'Extra: domanda impostata');
-- Smashburger con Formato esistente: invariato, solo domanda
select is(t23.opts('5', 'Formato'), 'Doppio=3.00,Single=0.00', 'Smash Formato: opzioni del Formato esistente invariate');
select is((select question from public.option_groups where id = t23.grp('5', 'Formato')), 'Hai fame esagerata? (doppia carne)', 'Smash Formato: domanda impostata');
-- altre categorie intatte
select is(t23.snap_fdt(), (select s from before_fdt), 'Panini fai da te: gruppi e opzioni intatti');
select ok((select question from public.option_groups where id = t23.grp('6', 'Base')) is null, 'Panini fai da te: nessuna domanda');

-- idempotenza e modifiche del pannello
update public.option_groups set question = 'Domanda del titolare', sort_order = 99 where id = t23.grp('1', 'Salse');
create temp table after1 as select t23.snap() as s;
\i :sbafile
select is(t23.snap(), (select s from after1), 'seconda esecuzione: nessuna modifica (niente duplicati)');
select is((select question from public.option_groups where id = t23.grp('1', 'Salse')), 'Domanda del titolare', 'la domanda modificata a mano non viene sovrascritta');
select is((select sort_order from public.option_groups where id = t23.grp('1', 'Salse')), 99, 'l''ordine modificato a mano non viene sovrascritto');
select is((select count(*)::int from (select product_id, name from public.option_groups group by 1, 2 having count(*) > 1) d), 0, 'nessun gruppo con nome ripetuto nello stesso prodotto');
select is((select count(*)::int from (select group_id, name from public.options group by 1, 2 having count(*) > 1) d), 0, 'nessuna opzione ripetuta nello stesso gruppo');
select * from finish();
rollback;
