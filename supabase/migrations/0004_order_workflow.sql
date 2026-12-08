-- 0004 workflow ordini: accept_order, set_order_status, cancel_order, set_promised_time,
-- set_orders_enabled; helper interni apply_order_cancel e queue_order_notification;
-- orders nella pubblicazione realtime (se esiste).
--
-- Regole comuni alle funzioni sugli ordini (decisions.md §1, §2 "0004"):
--   1. auth.uid() nullo -> not_authenticated;
--   2. select ... for update della riga dell'ordine come PRIMO accesso; tutti i controlli di
--      stato avvengono sulla riga bloccata (due membri dello staff non si sovrappongono);
--   3. riga mancante -> order_not_found;
--   4. autorizzazione: admin ovunque, staff solo della sede dell'ordine, guardia NULL-safe
--      coalesce(staff_location() = location_id, false) (staff_location() è NULL per clienti e
--      admin). Il cliente può solo cancel_order sul proprio ordine 'nuovo'; altrimenti forbidden.
--      L'autorizzazione precede sempre il ramo 'annullato' di set_order_status;
--   5. transizioni invalide o ripetute -> invalid_transition, senza righe in outbox.

-- Accoda una notifica per il cliente dell'ordine con lo stato corrente della riga.
-- payload {order_id, status, promised_time, time_mode}; nessuna riga se l'ordine non ha più un
-- cliente (utente cancellato: user_id null). Interna: nessun client la esegue.
create function public.queue_order_notification(p_order_id uuid, p_kind text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.notifications_outbox (user_id, kind, payload)
  select o.user_id, p_kind,
         jsonb_build_object('order_id', o.id, 'status', o.status,
                            'promised_time', o.promised_time, 'time_mode', o.time_mode)
    from public.orders o
   where o.id = p_order_id and o.user_id is not null;
end $$;
revoke all on function public.queue_order_notification(uuid, text) from public, anon, authenticated, service_role;

-- Annulla un ordine non finale (stesso codice per cancel_order e set_order_status(…,'annullato')).
-- Interna: il chiamante ha già autenticato, bloccato e autorizzato; qui si riblocca comunque
-- la riga (no-op nella stessa transazione) e si controlla lo stato. 0005 la ridefinisce
-- (create or replace) per lo storno dei punti.
create function public.apply_order_cancel(p_order_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_status public.order_status;
begin
  select o.status into v_status from public.orders o where o.id = p_order_id for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'order_not_found';
  end if;
  if v_status in ('completato', 'annullato') then
    raise exception using errcode = 'P0001', message = 'invalid_transition';
  end if;
  update public.orders set status = 'annullato' where id = p_order_id;
  perform public.queue_order_notification(p_order_id, 'order_status');
end $$;
revoke all on function public.apply_order_cancel(uuid) from public, anon, authenticated, service_role;

-- nuovo -> accettato (solo staff della sede o admin).
-- asap: p_promised_time obbligatorio (promised_time_required) e strettamente futuro (invalid_time).
-- scheduled: senza orario vale requested_time; l'orario risultante (esplicito o requested_time)
-- deve essere strettamente futuro, altrimenti invalid_time (lo staff indica un orario futuro).
-- Outbox: UNA riga, order_accepted (asap, o scheduled con orario invariato) oppure
-- order_time_changed (scheduled con orario diverso da requested_time).
create function public.accept_order(p_order_id uuid, p_promised_time timestamptz default null) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_order public.orders%rowtype;
  v_time timestamptz;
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
  if v_order.status <> 'nuovo' then
    raise exception using errcode = 'P0001', message = 'invalid_transition';
  end if;

  if v_order.time_mode = 'asap' then
    v_time := p_promised_time;
  else
    v_time := coalesce(p_promised_time, v_order.requested_time);
  end if;
  if v_time is null then
    raise exception using errcode = 'P0001', message = 'promised_time_required';
  end if;
  if v_time <= now() then
    raise exception using errcode = 'P0001', message = 'invalid_time';
  end if;

  update public.orders set status = 'accettato', promised_time = v_time where id = p_order_id;
  perform public.queue_order_notification(p_order_id,
    case when v_order.time_mode = 'scheduled' and v_time is distinct from v_order.requested_time
         then 'order_time_changed' else 'order_accepted' end);
end $$;

-- Avanza lo stato (solo staff della sede o admin):
--   accettato -> in_preparazione -> pronto -> completato (pickup)
--                                  pronto -> in_consegna -> completato (delivery)
-- 'annullato' da qualunque stato non finale tramite apply_order_cancel (dopo l'autorizzazione).
-- 'nuovo'/'accettato' (o NULL) non sono mai destinazioni valide qui.
create function public.set_order_status(p_order_id uuid, p_status public.order_status) returns void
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
  perform public.queue_order_notification(p_order_id, 'order_status');
end $$;

-- Annulla: staff della sede o admin da qualunque stato non finale; il cliente solo il
-- proprio ordine e solo se 'nuovo' (altrimenti forbidden, anche per lo staff di un'altra sede
-- che sia cliente dell'ordine).
create function public.cancel_order(p_order_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_order public.orders%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  select * into v_order from public.orders o where o.id = p_order_id for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'order_not_found';
  end if;
  if not (public.is_admin()
          or coalesce(public.staff_location() = v_order.location_id, false)
          or (coalesce(v_order.user_id = v_uid, false) and v_order.status = 'nuovo')) then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  perform public.apply_order_cancel(p_order_id);
end $$;

-- Cambia l'orario promesso (staff della sede o admin) in accettato/in_preparazione/pronto;
-- orario strettamente futuro (NULL -> invalid_time). Outbox: order_time_changed.
-- Stesso orario già promesso -> nessuna modifica e nessuna notifica (no-op).
create function public.set_promised_time(p_order_id uuid, p_promised_time timestamptz) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_order public.orders%rowtype;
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
  if v_order.status not in ('accettato', 'in_preparazione', 'pronto') then
    raise exception using errcode = 'P0001', message = 'invalid_transition';
  end if;
  if p_promised_time is null or p_promised_time <= now() then
    raise exception using errcode = 'P0001', message = 'invalid_time';
  end if;
  if p_promised_time = v_order.promised_time then
    return;
  end if;
  update public.orders set promised_time = p_promised_time where id = p_order_id;
  perform public.queue_order_notification(p_order_id, 'order_time_changed');
end $$;

-- Interruttore "ordini aperti/sospesi" di una sede (admin, o staff della sede).
-- Ordine dei controlli: not_authenticated -> location_not_found -> forbidden ->
-- orders_not_supported (anche per l'admin) -> invalid_request (p_enabled NULL).
-- location_not_found prima di forbidden non rivela nulla: le sedi sono leggibili da tutti.
-- Blocco FOR NO KEY UPDATE (non FOR UPDATE): non blocca i FOR KEY SHARE delle FK degli
-- insert concorrenti in orders/location_products.
create function public.set_orders_enabled(p_location_id uuid, p_enabled boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_supported boolean;
begin
  if auth.uid() is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  select l.orders_supported into v_supported from public.locations l where l.id = p_location_id for no key update;
  if not found then
    raise exception using errcode = 'P0001', message = 'location_not_found';
  end if;
  if not (public.is_admin() or coalesce(public.staff_location() = p_location_id, false)) then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  if not v_supported then
    raise exception using errcode = 'P0001', message = 'orders_not_supported';
  end if;
  if p_enabled is null then
    raise exception using errcode = 'P0001', message = 'invalid_request';
  end if;
  update public.locations set orders_enabled = p_enabled where id = p_location_id;
end $$;

revoke all on function public.accept_order(uuid, timestamptz) from public, anon, service_role;
revoke all on function public.set_order_status(uuid, public.order_status) from public, anon, service_role;
revoke all on function public.cancel_order(uuid) from public, anon, service_role;
revoke all on function public.set_promised_time(uuid, timestamptz) from public, anon, service_role;
revoke all on function public.set_orders_enabled(uuid, boolean) from public, anon, service_role;
grant execute on function public.accept_order(uuid, timestamptz) to authenticated;
grant execute on function public.set_order_status(uuid, public.order_status) to authenticated;
grant execute on function public.cancel_order(uuid) to authenticated;
grant execute on function public.set_promised_time(uuid, timestamptz) to authenticated;
grant execute on function public.set_orders_enabled(uuid, boolean) to authenticated;

-- Realtime: aggiunge public.orders alla pubblicazione supabase_realtime in modo idempotente.
-- Pubblicazione assente (Postgres locale) -> non crea nulla; FOR ALL TABLES (alcuni progetti
-- Supabase) -> orders è già inclusa e ALTER ... ADD TABLE fallirebbe, quindi si salta; già
-- presente -> nulla. È una funzione (non un blocco DO) per poterla rieseguire nei test.
-- Solo per le migrazioni: nessun client la esegue.
create function public.add_orders_to_realtime_publication() returns void
language plpgsql set search_path = '' as $$
declare
  v_all boolean;
begin
  select p.puballtables into v_all from pg_catalog.pg_publication p where p.pubname = 'supabase_realtime';
  if not found or v_all then
    return;
  end if;
  if not exists (select 1 from pg_catalog.pg_publication_tables t
                  where t.pubname = 'supabase_realtime' and t.schemaname = 'public' and t.tablename = 'orders') then
    alter publication supabase_realtime add table public.orders;
  end if;
end $$;
revoke all on function public.add_orders_to_realtime_publication() from public, anon, authenticated, service_role;
select public.add_orders_to_realtime_publication();
