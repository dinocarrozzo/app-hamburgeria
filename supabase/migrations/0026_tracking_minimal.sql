-- 0026 — Tracciamento minimo per il cliente (decisions §36, MD-1 della revisione finale della Fase 3).
-- my_order_tracking (0019, già installata) non restituisce più lat, lng, accuratezza né direzione
-- del rider: al cliente basta sapere QUANDO il rider ha inviato l'ultima posizione (l'app clienti
-- mostra solo un riquadro testuale, senza mappa: decisions §30). Le coordinate del rider restano
-- visibili solo a staff della sede, admin e al rider stesso (rider_locations, RLS invariata).
--   {order_id, status, type, promised_time, dest: {lat, lng} | null,
--    rider: {recorded_at} | null,
--    reason: null | 'other_delivery_first' | 'stale' | 'none'}
-- Invariate tutte le altre regole di 0019 (una sola consegna in corso, riga dello stesso rider,
-- al massimo 5 minuti, errori). `dest` è l'indirizzo del cliente stesso (già nel contratto di 0019).
-- Stessa firma e stessi privilegi di 0019: create or replace non tocca i grant, ma si ripetono
-- revoke e grant per non dipendere dallo stato precedente.
create or replace function public.my_order_tracking(p_order_id uuid) returns jsonb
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
          v_rider := jsonb_build_object('recorded_at', v_loc.recorded_at);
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
