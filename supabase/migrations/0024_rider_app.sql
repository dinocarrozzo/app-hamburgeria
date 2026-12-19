-- 0024 app rider (Fase 3, Blocco A; piano plans/2026-12-19-fase3-app-rider.md A1-A2, decisions §31).
--
--   1. orders.ready_at: quando la consegna è diventata 'pronto' (per «Pronta da N minuti»
--      nell'app e come punto di partenza dei rinvii di 0025). Impostata da un trigger BEFORE (copre
--      ogni percorso, come i trigger di 0013/0016: nessuna funzione viva ridefinita).
--   2. available_deliveries(): stessa funzione di 0011 ma SENZA coordinate (dest_lat/dest_lng) e
--      senza created_at, con ready_at. Le coordinate precisano il punto del cliente prima della
--      presa e senza mappa (§30) non servono a nessuno.
--   3. my_deliveries(): le consegne del rider chiamante con SOLO i dati che servono a portarle
--      (mai email, user_id, nota per la cucina, idempotency_key, prezzi unitari, product_id).
--   4. Chiusura della lettura diretta: via le policy orders_select_rider / order_items_select_rider
--      di 0011. Il rider legge i dati dei clienti solo da my_deliveries (stesso schema di §20 per
--      il cliente). Staff, admin e cliente non cambiano (policy proprie di 0003); rider_locations
--      (ramo rider_id = auth.uid()), report di turno e claim/release/complete/push_location sono
--      security definer o non passano da queste policy.
--
-- Regole comuni (decisions §1): security definer con search_path vuoto e nomi qualificati; errori
-- P0001 col codice nudo; EXECUTE revocato a public, anon, authenticated, service_role e concesso
-- solo ad authenticated.

-- ---------------------------------------------------------------------------
-- 1. ready_at
-- Regola: una consegna che ENTRA in 'pronto' da uno stato di preparazione prende ready_at = now().
-- Un rilascio (in_consegna -> pronto, rider che non può più portarla) la CONSERVA: il cibo è
-- pronto da allora e il rider deve vederlo («Pronta da 25 minuti», non «da 0»). Asporto mai; un
-- aggiornamento da 'pronto' a 'pronto' (solo correzioni da SQL) non la tocca. Ammessa nulla (ordini
-- precedenti a questa migrazione, asporto): i rinvii di 0025 la ignorano (nessuna sirena per
-- ordini storici). Una consegna riportata indietro e di nuovo 'pronto' (solo da SQL:
-- set_order_status non ha transizioni all'indietro) prende una ready_at nuova.
-- ---------------------------------------------------------------------------
alter table public.orders add column ready_at timestamptz;

create function public.set_order_ready_at() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.ready_at := now();
  return new;
end $$;
revoke all on function public.set_order_ready_at() from public, anon, authenticated, service_role;
create trigger orders_set_ready_at
  before update of status on public.orders
  for each row
  when (new.status = 'pronto' and old.status <> 'pronto' and old.status <> 'in_consegna' and new.type = 'delivery')
  execute function public.set_order_ready_at();

-- ---------------------------------------------------------------------------
-- 2. available_deliveries: cambia il tipo di ritorno, quindi drop + create (nessun'altra funzione
-- la usa; il pannello legge orders con le policy dello staff). Corpo, errori, ordinamento e
-- privilegi come 0011.
-- ---------------------------------------------------------------------------
drop function public.available_deliveries();

-- Consegne disponibili per il rider chiamante (in turno): ordini 'delivery' in stato 'pronto',
-- senza rider, della sede del suo turno aperto. Solo dati minimi: niente telefono, email, nota,
-- address_notes, coordinate. items_count = numero di righe dell'ordine. Ordinati per
-- coalesce(promised_time, requested_time, created_at), poi id.
-- Errori: not_authenticated; forbidden (ruolo diverso da rider); not_in_shift.
create function public.available_deliveries()
returns table (id uuid, customer_name text, address text, requested_time timestamptz, promised_time timestamptz,
               items_count int, total numeric, ready_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_location uuid;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  select p.role into v_role from public.profiles p where p.id = v_uid;
  if v_role is distinct from 'rider' then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  select s.location_id into v_location from public.rider_shifts s where s.rider_id = v_uid and s.ended_at is null;
  if not found then
    raise exception using errcode = 'P0001', message = 'not_in_shift';
  end if;
  return query
    select o.id, o.customer_name, o.address, o.requested_time, o.promised_time,
           (select count(*)::int from public.order_items i where i.order_id = o.id),
           o.total::numeric, o.ready_at
      from public.orders o
     where o.location_id = v_location
       and o.type = 'delivery' and o.status = 'pronto' and o.rider_id is null
     order by coalesce(o.promised_time, o.requested_time, o.created_at), o.id;
end $$;
revoke all on function public.available_deliveries() from public, anon, authenticated, service_role;
grant execute on function public.available_deliveries() to authenticated;

-- ---------------------------------------------------------------------------
-- 3. my_deliveries: consegne del rider chiamante (rider_id = auth.uid()) ancora in corso oppure
-- prese da meno di 12 ore (concluse o annullate dal locale: così l'app vede la fine), con la
-- stessa finestra della vecchia RLS (§15 I2). Una consegna rilasciata non è più sua (rider_id
-- nullo) e sparisce. Nessun controllo di ruolo: un rider retrocesso a metà consegna deve poterla
-- leggere e concludere (come §15); dopo la finestra non vede più nulla.
-- Ordine: prima le 'in_consegna' per ora di presa, poi le altre dalla più recente
-- (coalesce(delivered_at, rider_claimed_at) desc), a parità per id.
-- items = [{product_name, quantity, addons, removed_ingredients, is_reward}] per position; addons
-- SOLO i nomi (place_order salva {option_id, name, price}: id e prezzi al rider non servono).
-- Telefono, note dell'indirizzo e coordinate SOLO finché la consegna è 'in_consegna' (dopo la fine
-- all'app basta lo stato; il report del turno usa shift_report_rows): null per concluse e annullate.
-- Errori: not_authenticated.
-- ---------------------------------------------------------------------------
create function public.my_deliveries()
returns table (id uuid, status text, customer_name text, phone text, address text, address_notes text,
               dest_lat double precision, dest_lng double precision, total numeric,
               requested_time timestamptz, promised_time timestamptz, claimed_at timestamptz,
               delivered_at timestamptz, paid_with text, items jsonb)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  return query
    select o.id, o.status::text, o.customer_name,
           case when o.status = 'in_consegna' then o.phone end,
           o.address,
           case when o.status = 'in_consegna' then o.address_notes end,
           case when o.status = 'in_consegna' then o.dest_lat end,
           case when o.status = 'in_consegna' then o.dest_lng end,
           o.total::numeric, o.requested_time, o.promised_time,
           o.rider_claimed_at, o.delivered_at, o.paid_with,
           coalesce((select jsonb_agg(jsonb_build_object(
                              'product_name', i.product_name, 'quantity', i.quantity,
                              'addons', coalesce((select jsonb_agg(a.value ->> 'name' order by a.ord)
                                                    from jsonb_array_elements(i.addons) with ordinality a(value, ord)
                                                   where jsonb_typeof(a.value) = 'object' and a.value ->> 'name' is not null), '[]'::jsonb),
                              'removed_ingredients', i.removed_ingredients, 'is_reward', i.is_reward)
                            order by i.position)
                       from public.order_items i where i.order_id = o.id), '[]'::jsonb)
      from public.orders o
     where o.rider_id = v_uid
       and (o.status = 'in_consegna' or o.rider_claimed_at > now() - interval '12 hours')
     order by (o.status <> 'in_consegna'),
              case when o.status = 'in_consegna' then o.rider_claimed_at end,
              coalesce(o.delivered_at, o.rider_claimed_at) desc,
              o.id;
end $$;
revoke all on function public.my_deliveries() from public, anon, authenticated, service_role;
grant execute on function public.my_deliveries() to authenticated;

-- ---------------------------------------------------------------------------
-- 4. Niente più lettura diretta di orders / order_items per il rider (piano D4): la policy dava
-- TUTTE le colonne (email, user_id, nota per la cucina, idempotency_key…) anche a una chiamata
-- manuale dell'API. L'app rider non usa Realtime (piano D4/D7): nessun evento perso.
-- ---------------------------------------------------------------------------
drop policy orders_select_rider on public.orders;
drop policy order_items_select_rider on public.order_items;
