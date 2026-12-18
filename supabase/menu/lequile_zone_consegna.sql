-- Lequile: zone di consegna e orario di consegna (richiede la migrazione 0021). Idempotente.
-- NON applicato in automatico: lo applica il titolare dal SQL editor dopo la revisione.
-- ATTENZIONE: da eseguire UNA volta. Rieseguirlo CANCELLA le zone di Lequile create a mano e
-- RIATTIVA quelle sospese (active = true), riportando tariffe e minimi a questi valori. Quando
-- arriverà la pagina zone del pannello (Blocco D/E) togliere la delete e l'aggiornamento di
-- active dall'on conflict.
-- ORDINE DI RILASCIO: migrazione 0021 -> app clienti che invia p_zone_id -> questo script (con le
-- zone attive una consegna senza zona riceve invalid_zone).
-- Il minimo di 20 € del «fuori zona» è un'interpretazione da confermare col titolare (decisions §21).
-- Regole del titolare: comuni serviti Lequile, Lecce, San Pietro in Lama, San Cesario di Lecce,
-- San Donato di Lecce, Monteroni di Lecce, consegna 3 €; ordine minimo 10 € a Lequile, 20 € negli
-- altri comuni; fuori zona («Altro comune») consegna 5 €, minimo 20 €. Asporto senza tariffa né
-- minimo (regola di place_order). Consegne con ARRIVO dalle 19:30 alle 23:15, tutti i giorni
-- (apertura 18:00–00:30): «prima possibile» si accetta se adesso + min_lead_minutes cade nella fascia. Le zone di Lequile non elencate qui vengono cancellate (gli ordini non le
-- referenziano: tariffa e totale restano salvati sull'ordine).
begin;
do $$
begin
  if not exists (select 1 from public.locations where id = '10000000-0000-4000-8000-000000000002') then
    raise exception 'sede di Lequile (10000000-0000-4000-8000-000000000002) non trovata';
  end if;
end $$;

delete from public.delivery_zones
 where location_id = '10000000-0000-4000-8000-000000000002'
   and id not in ('a0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000003',
                  'a0000000-0000-4000-8000-000000000004', 'a0000000-0000-4000-8000-000000000005', 'a0000000-0000-4000-8000-000000000006',
                  'a0000000-0000-4000-8000-0000000000ff');

insert into public.delivery_zones (id, location_id, name, fee, min_order, sort_order, active, is_fallback) values
  ('a0000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002', 'Lequile',              3.00, 10.00,  1, true, false),
  ('a0000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', 'Lecce',                3.00, 20.00,  2, true, false),
  ('a0000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000002', 'San Pietro in Lama',   3.00, 20.00,  3, true, false),
  ('a0000000-0000-4000-8000-000000000004', '10000000-0000-4000-8000-000000000002', 'San Cesario di Lecce', 3.00, 20.00,  4, true, false),
  ('a0000000-0000-4000-8000-000000000005', '10000000-0000-4000-8000-000000000002', 'San Donato di Lecce',  3.00, 20.00,  5, true, false),
  ('a0000000-0000-4000-8000-000000000006', '10000000-0000-4000-8000-000000000002', 'Monteroni di Lecce',   3.00, 20.00,  6, true, false),
  ('a0000000-0000-4000-8000-0000000000ff', '10000000-0000-4000-8000-000000000002', 'Altro comune (fuori zona)', 5.00, 20.00, 99, true, true)
on conflict (id) do update set location_id = excluded.location_id, name = excluded.name, fee = excluded.fee, min_order = excluded.min_order,
  sort_order = excluded.sort_order, active = excluded.active, is_fallback = excluded.is_fallback;

update public.locations
   set delivery_hours = '{"mon":[["19:30","23:15"]],"tue":[["19:30","23:15"]],"wed":[["19:30","23:15"]],"thu":[["19:30","23:15"]],"fri":[["19:30","23:15"]],"sat":[["19:30","23:15"]],"sun":[["19:30","23:15"]]}'::jsonb
 where id = '10000000-0000-4000-8000-000000000002';
commit;
