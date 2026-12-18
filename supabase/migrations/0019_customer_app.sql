-- 0019 letture per l'app clienti (Fase 2, Blocco A): ordini del cliente (my_orders, my_order),
-- tracciamento della consegna (my_order_tracking), regola fedeltà pubblica (loyalty_program),
-- promozioni e avvisi pubblici (public_campaigns, public_campaign); il cliente non legge più
-- direttamente rider_locations.
--
-- Regole comuni (decisions.md §1, §20): security definer con search_path vuoto, nomi qualificati,
-- errori P0001 con il codice nudo, stable (leggono soltanto). EXECUTE revocato a PUBLIC, anon,
-- authenticated e service_role e poi concesso solo dove serve: authenticated per i dati del
-- cliente, anon e authenticated per i dati pubblici (fedeltà, campagne).
-- TRAMITE QUESTE RPC il cliente non riceve rider_id, nome o telefono del rider, né colonne interne
-- (idempotency_key, last_alert_at, near_notified_at, rider_shift_id, paid_with, segmento,
-- conteggi, autore delle campagne): piano D5. Attenzione: la RLS di orders (0003) gli lascia
-- ancora leggere la PROPRIA riga intera con SELECT diretta e Realtime, rider_id compreso: rischio
-- accettato (UUID opaco, profili dei rider non leggibili), decisions §15.1 M6 e §20. L'app usa
-- solo le RPC e tratta gli eventi Realtime di orders come semplice segnale.

-- ---------------------------------------------------------------------------
-- Ordini di un utente nel formato dell'app (interna, condivisa da my_orders, my_order ed
-- export_my_data di 0020). Filtri: user_id = p_uid (sempre), id = p_order_id se indicato,
-- cursore (p_before, p_before_id) se indicato, al massimo p_limit righe (null = tutte).
-- Ordinamento created_at desc, id desc: stabile anche a parità di created_at. Il cursore è sempre
-- la coppia (created_at, id) dell'ultima riga ricevuta, così la pagina successiva non perde
-- ordini con lo stesso created_at (my_orders richiede i due valori insieme).
-- items = righe nell'ordine di position: {product_name, quantity, unit_price, addons,
-- removed_ingredients, is_reward} (product_id non c'è: un prodotto cancellato non conta).
-- rider_assigned = rider_id is not null: l'unico segno del rider che il cliente vede.
-- Nessun EXECUTE a nessuno: la chiamano solo le funzioni del proprietario.
-- ---------------------------------------------------------------------------
create function public.customer_orders(p_uid uuid, p_order_id uuid, p_limit int, p_before timestamptz, p_before_id uuid)
returns table (id uuid, location_id uuid, location_name text, type public.order_type, status public.order_status,
               time_mode public.time_mode, requested_time timestamptz, promised_time timestamptz, subtotal numeric,
               delivery_fee numeric, total numeric, customer_name text, phone text, email text, address text,
               address_notes text, note text, created_at timestamptz, delivered_at timestamptz, rider_assigned boolean,
               items jsonb)
language sql stable set search_path = '' as $$
  select o.id, o.location_id, l.name, o.type, o.status, o.time_mode, o.requested_time, o.promised_time,
         o.subtotal::numeric, o.delivery_fee::numeric, o.total::numeric, o.customer_name, o.phone, o.email, o.address,
         o.address_notes, o.note, o.created_at, o.delivered_at, o.rider_id is not null,
         coalesce((select jsonb_agg(jsonb_build_object('product_name', i.product_name, 'quantity', i.quantity,
                                                       'unit_price', i.unit_price, 'addons', i.addons,
                                                       'removed_ingredients', i.removed_ingredients,
                                                       'is_reward', i.is_reward) order by i.position)
                     from public.order_items i where i.order_id = o.id), '[]'::jsonb)
    from public.orders o
    join public.locations l on l.id = o.location_id
   where o.user_id = p_uid
     and (p_order_id is null or o.id = p_order_id)
     and (p_before is null or (o.created_at, o.id) < (p_before, p_before_id))
   order by o.created_at desc, o.id desc
   limit p_limit
$$;
revoke all on function public.customer_orders(uuid, uuid, int, timestamptz, uuid) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Ordini del cliente, dal più recente. Errori (in quest'ordine): not_authenticated;
-- invalid_request (p_limit null o fuori 1..50; p_before e p_before_id non entrambi presenti o
-- entrambi assenti). Paginazione: passare created_at e id dell'ultima riga ricevuta come p_before
-- e p_before_id (created_at così come è arrivato, senza riconvertirlo: precisione al microsecondo).
-- ---------------------------------------------------------------------------
create function public.my_orders(p_limit int default 20, p_before timestamptz default null, p_before_id uuid default null)
returns table (id uuid, location_id uuid, location_name text, type public.order_type, status public.order_status,
               time_mode public.time_mode, requested_time timestamptz, promised_time timestamptz, subtotal numeric,
               delivery_fee numeric, total numeric, customer_name text, phone text, email text, address text,
               address_notes text, note text, created_at timestamptz, delivered_at timestamptz, rider_assigned boolean,
               items jsonb)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  if p_limit is null or p_limit not between 1 and 50 or (p_before is null) <> (p_before_id is null) then
    raise exception using errcode = 'P0001', message = 'invalid_request';
  end if;
  return query select * from public.customer_orders(v_uid, null, p_limit, p_before, p_before_id);
end $$;
revoke all on function public.my_orders(int, timestamptz, uuid) from public, anon, authenticated, service_role;
grant execute on function public.my_orders(int, timestamptz, uuid) to authenticated;
-- indice per l'elenco del cliente (filtro user_id, ordinamento e cursore (created_at, id))
create index if not exists orders_user_created_idx on public.orders (user_id, created_at desc, id desc);

-- ---------------------------------------------------------------------------
-- Un ordine del cliente (stesse colonne). Errori: not_authenticated; order_not_found se l'ordine
-- non esiste O è di un altro (nessuna distinzione: non si rivela l'esistenza degli ordini altrui;
-- vale anche per staff, admin e rider, che hanno il pannello e le loro RPC).
-- ---------------------------------------------------------------------------
create function public.my_order(p_order_id uuid)
returns table (id uuid, location_id uuid, location_name text, type public.order_type, status public.order_status,
               time_mode public.time_mode, requested_time timestamptz, promised_time timestamptz, subtotal numeric,
               delivery_fee numeric, total numeric, customer_name text, phone text, email text, address text,
               address_notes text, note text, created_at timestamptz, delivered_at timestamptz, rider_assigned boolean,
               items jsonb)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  return query select * from public.customer_orders(v_uid, p_order_id, 1, null, null) c where p_order_id is not null;
  if not found then
    raise exception using errcode = 'P0001', message = 'order_not_found';
  end if;
end $$;
revoke all on function public.my_order(uuid) from public, anon, authenticated, service_role;
grant execute on function public.my_order(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Tracciamento di un ordine del cliente:
--   {order_id, status, type, promised_time, dest: {lat, lng} | null,
--    rider: {lat, lng, accuracy_m, heading, recorded_at} | null,
--    reason: null | 'other_delivery_first' | 'stale' | 'none'}
-- rider valorizzato (e reason null) solo se valgono TUTTE queste condizioni:
--   - l'ordine è 'in_consegna' e ha un rider;
--   - il rider non ha consegne 'in_consegna' di ALTRI clienti: altrimenti la sua posizione
--     mostrerebbe dove si ferma da altri -> reason 'other_delivery_first' per tutti i clienti
--     coinvolti (l'app: «il rider ha un'altra consegna prima della tua»); altri ordini dello
--     STESSO cliente non contano (la posizione non rivela nulla di altri);
--   - la riga di rider_locations è dello STESSO rider (una riga orfana conta come assente) e ha
--     al massimo 5 minuti; più vecchia -> reason 'stale' («posizione non aggiornata»);
-- negli altri casi rider null e reason 'none' (ordine non in consegna, senza rider o senza
-- posizione). Mai rider_id, nome, telefono o velocità.
-- Errori: not_authenticated; order_not_found (inesistente o altrui).
-- ---------------------------------------------------------------------------
create function public.my_order_tracking(p_order_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_order public.orders%rowtype;
  v_loc public.rider_locations%rowtype;
  v_rider jsonb;
  v_reason text := 'none';
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  select * into v_order from public.orders o where o.id = p_order_id and o.user_id = v_uid;
  if not found then
    raise exception using errcode = 'P0001', message = 'order_not_found';
  end if;
  if v_order.status = 'in_consegna' and v_order.rider_id is not null then
    if exists (select 1 from public.orders o2
                where o2.rider_id = v_order.rider_id and o2.status = 'in_consegna' and o2.id <> v_order.id
                  and o2.user_id is distinct from v_order.user_id) then
      v_reason := 'other_delivery_first';
    else
      select * into v_loc from public.rider_locations l
       where l.order_id = v_order.id and l.rider_id = v_order.rider_id;
      if found then
        if v_loc.recorded_at < now() - interval '5 minutes' then
          v_reason := 'stale';
        else
          v_reason := null;
          v_rider := jsonb_build_object('lat', v_loc.lat, 'lng', v_loc.lng, 'accuracy_m', v_loc.accuracy_m,
                                        'heading', v_loc.heading, 'recorded_at', v_loc.recorded_at);
        end if;
      end if;
    end if;
  end if;
  return jsonb_build_object(
    'order_id', v_order.id,
    'status', v_order.status,
    'type', v_order.type,
    'promised_time', v_order.promised_time,
    'dest', case when v_order.dest_lat is not null and v_order.dest_lng is not null
                 then jsonb_build_object('lat', v_order.dest_lat, 'lng', v_order.dest_lng) end,
    'rider', v_rider,
    'reason', v_reason);
end $$;
revoke all on function public.my_order_tracking(uuid) from public, anon, authenticated, service_role;
grant execute on function public.my_order_tracking(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- rider_locations: tolto il ramo del cliente dell'ordine (piano D5, decisions §15.1 M6). La riga
-- contiene rider_id e la Realtime la spedirebbe intera al cliente; il cliente legge la posizione
-- solo da my_order_tracking. Restano il rider della riga, l'admin e lo staff della sede
-- dell'ordine (pannello invariato).
-- ---------------------------------------------------------------------------
drop policy rider_locations_select on public.rider_locations;
create policy rider_locations_select on public.rider_locations for select to authenticated
  using (
    rider_id = auth.uid()
    or public.is_admin()
    or exists (select 1 from public.orders o
                where o.id = rider_locations.order_id
                  and coalesce(o.location_id = public.staff_location(), false))
  );

-- ---------------------------------------------------------------------------
-- Programma fedeltà pubblico (anche per gli ospiti):
--   {rule: {mode, points_per_unit, categories: [nomi] | null} | null,
--    rewards: [{id, name, points_cost}]}
-- rule = l'unica regola attiva (null se nessuna); categories null = tutte le categorie, altrimenti
-- i nomi delle categorie ancora esistenti, per nome. Premi attivi per points_cost, name, id.
-- Non rivela id delle regole né regole inattive (la tabella resta solo dell'admin).
-- ---------------------------------------------------------------------------
create function public.loyalty_program() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'rule', (select jsonb_build_object(
                      'mode', r.mode,
                      'points_per_unit', r.points_per_unit,
                      'categories', case when r.category_ids is null then null
                                         else coalesce((select jsonb_agg(c.name order by c.name, c.id)
                                                          from public.categories c where c.id = any (r.category_ids)), '[]'::jsonb)
                                    end)
               from public.loyalty_rules r where r.active),
    'rewards', coalesce((select jsonb_agg(jsonb_build_object('id', w.id, 'name', w.name, 'points_cost', w.points_cost)
                                          order by w.points_cost, w.name, w.id)
                           from public.rewards w where w.active), '[]'::jsonb))
$$;
revoke all on function public.loyalty_program() from public, anon, authenticated, service_role;
grant execute on function public.loyalty_program() to anon, authenticated;

-- ---------------------------------------------------------------------------
-- Promozioni e avvisi pubblici: campagne 'sent' o 'sending' con invio iniziato negli ultimi 30
-- giorni (le campagne non contengono dati personali, decisions §17). sent_at = send_started_at
-- (l'inizio dell'invio: le campagne in invio non hanno ancora sent_at). Mai segmento, conteggi,
-- autore o stato. Nota: una campagna con segmento per sede è visibile a tutti nell'app
-- (contenuto generico: accettato, decisions §20).
-- public_campaigns: dalla più recente, p_limit 1..20 (altrimenti invalid_request).
-- public_campaign: la singola campagna (collegamento hamburgeria://promo/<id>); campaign_not_found
-- se non esiste o non è pubblica (bozza, programmata, annullata, più vecchia di 30 giorni).
-- ---------------------------------------------------------------------------
create function public.public_campaigns(p_limit int default 10)
returns table (id uuid, kind text, title text, body text, image_url text, deep_link text, sent_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  if p_limit is null or p_limit not between 1 and 20 then
    raise exception using errcode = 'P0001', message = 'invalid_request';
  end if;
  return query
    select c.id, c.kind, c.title, c.body, c.image_url, c.deep_link, c.send_started_at
      from public.campaigns c
     where c.status in ('sent', 'sending') and c.send_started_at > now() - interval '30 days'
     order by c.send_started_at desc, c.id desc
     limit p_limit;
end $$;
revoke all on function public.public_campaigns(int) from public, anon, authenticated, service_role;
grant execute on function public.public_campaigns(int) to anon, authenticated;

create function public.public_campaign(p_campaign_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_result jsonb;
begin
  select jsonb_build_object('id', c.id, 'kind', c.kind, 'title', c.title, 'body', c.body, 'image_url', c.image_url,
                            'deep_link', c.deep_link, 'sent_at', c.send_started_at)
    into v_result
    from public.campaigns c
   where c.id = p_campaign_id
     and c.status in ('sent', 'sending') and c.send_started_at > now() - interval '30 days';
  if v_result is null then
    raise exception using errcode = 'P0001', message = 'campaign_not_found';
  end if;
  return v_result;
end $$;
revoke all on function public.public_campaign(uuid) from public, anon, authenticated, service_role;
grant execute on function public.public_campaign(uuid) to anon, authenticated;
