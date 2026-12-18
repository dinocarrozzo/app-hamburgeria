-- Sede di Lequile: sede invernale (da usare fino all'estate). Orari: apertura 18:00-00:30, ogni giorno.
-- La fascia dopo mezzanotte è scritta nel giorno di calendario in cui cade (00:00-00:30).
update public.locations set
  address = 'Via Fitto 1, Lequile',
  opening_hours = '{"mon":[["00:00","00:30"],["18:00","24:00"]],"tue":[["00:00","00:30"],["18:00","24:00"]],"wed":[["00:00","00:30"],["18:00","24:00"]],"thu":[["00:00","00:30"],["18:00","24:00"]],"fri":[["00:00","00:30"],["18:00","24:00"]],"sat":[["00:00","00:30"],["18:00","24:00"]],"sun":[["00:00","00:30"],["18:00","24:00"]]}'::jsonb
where id = '10000000-0000-4000-8000-000000000002';
-- Estate: address = 'Via 4 Novembre, area mercatale, Lequile'
