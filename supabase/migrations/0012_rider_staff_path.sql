-- 0012 percorso staff sulle consegne dei rider (Fase 1b, Blocco A, correzioni della revisione):
-- set_order_status e apply_order_cancel ridefiniti con create or replace (stessa firma, stessi
-- attributi e grant). Corpi copiati da quelli VIVI di 0005 e cambiati solo nelle righe del rider
-- (verificato con diff):
--   - set_order_status(…, 'completato') su un ordine con rider_id: delivered_at = now() ed evento
--     rider_events 'complete' (rider dell'ordine, autore = chiamante); paid_with resta null;
--   - apply_order_cancel su un ordine 'in_consegna' con rider_id: evento 'cancel' con l'autore
--     (rider_id resta sull'ordine: il rider vede l'annullo).
-- Punti, coda notifiche e transizioni restano identici.

create or replace function public.apply_order_cancel(p_order_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_status public.order_status;
  v_rider uuid;
begin
  select o.status, o.rider_id into v_status, v_rider from public.orders o where o.id = p_order_id for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'order_not_found';
  end if;
  if v_status in ('completato', 'annullato') then
    raise exception using errcode = 'P0001', message = 'invalid_transition';
  end if;
  update public.orders set status = 'annullato' where id = p_order_id;
  -- consegna in corso con un rider: evento 'cancel' con l'autore (rider_id resta sull'ordine)
  if v_status = 'in_consegna' and v_rider is not null then
    insert into public.rider_events (order_id, rider_id, kind, actor_id) values (p_order_id, v_rider, 'cancel', auth.uid());
  end if;
  -- storno del premio riscattato: -delta della riga reward_redeem dell'ordine (non il costo
  -- attuale del premio); idempotente grazie a unique (order_id, reason)
  insert into public.loyalty_ledger (user_id, order_id, delta, reason)
  select l.user_id, l.order_id, -l.delta, 'reward_refund'
    from public.loyalty_ledger l
   where l.order_id = p_order_id and l.reason = 'reward_redeem'
  on conflict (order_id, reason) do nothing;
  perform public.queue_order_notification(p_order_id, 'order_status');
end $$;
revoke all on function public.apply_order_cancel(uuid) from public, anon, authenticated, service_role;

create or replace function public.set_order_status(p_order_id uuid, p_status public.order_status) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_order public.orders%rowtype;
  v_ok boolean;
begin
  if auth.uid() is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  select * into v_order from public.orders o where o.id = p_order_id for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'order_not_found';
  end if;
  if not (public.is_admin() or coalesce(public.staff_location() = v_order.location_id, false)) then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;

  if p_status = 'annullato' then
    perform public.apply_order_cancel(p_order_id);
    return;
  end if;

  v_ok := case p_status
    when 'in_preparazione' then v_order.status = 'accettato'
    when 'pronto'          then v_order.status = 'in_preparazione'
    when 'in_consegna'     then v_order.status = 'pronto' and v_order.type = 'delivery'
    when 'completato'      then (v_order.status = 'pronto' and v_order.type = 'pickup')
                             or (v_order.status = 'in_consegna' and v_order.type = 'delivery')
    else false
  end;
  if not coalesce(v_ok, false) then
    raise exception using errcode = 'P0001', message = 'invalid_transition';
  end if;

  update public.orders set status = p_status where id = p_order_id;
  -- consegna presa da un rider chiusa dallo staff: ora di consegna ed evento 'complete' con
  -- l'autore; paid_with resta null ("non indicato" nel report)
  if p_status = 'completato' and v_order.rider_id is not null then
    update public.orders set delivered_at = now() where id = p_order_id;
    insert into public.rider_events (order_id, rider_id, kind, actor_id) values (p_order_id, v_order.rider_id, 'complete', auth.uid());
  end if;
  -- accredito dei punti al completamento (stessa transazione; idempotente)
  if p_status = 'completato' then
    perform public.accrue_order_points(p_order_id);
  end if;
  perform public.queue_order_notification(p_order_id, 'order_status');
end $$;
revoke all on function public.set_order_status(uuid, public.order_status) from public, anon, service_role;
grant execute on function public.set_order_status(uuid, public.order_status) to authenticated;
