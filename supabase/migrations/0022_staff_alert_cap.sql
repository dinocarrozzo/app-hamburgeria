-- 0022 allarme insistente per lo staff (decisions §27, richiesta del titolare: «la notifica deve
-- ripetersi fino a che non si accetta l'ordine»).
--
-- Ridefinisce enqueue_unseen_order_reminders (0007) alzando il tetto dei rinvii da 6 a 60 per
-- ordine (costante v_cap). Il resto è IDENTICO a 0007: solo ordini 'nuovo', solo sedi aperte
-- adesso, for update skip locked, conteggio per destinatario (massimo fra i destinatari),
-- last_alert_at che avanza anche per un ordine al tetto, stessi privilegi (revoke a tutti,
-- grant a service_role). Con unseen_reminder_minutes = 1 il tetto copre circa un'ora di rinvii
-- (a 5 minuti coprirebbe 5 ore: oltre l'orario di apertura). Un ordine accettato, annullato
-- o con la sede chiusa smette comunque di essere rinviato prima del tetto.
-- Il suono più forte e insistente è un'altra cosa: canale Android new_orders_v2 (app e
-- push_templates.ts), non il database.
--
-- ---------------------------------------------------------------------------
-- Rinvii: per ogni ordine 'nuovo' non avvisato da almeno p_minutes minuti
-- (coalesce(last_alert_at, created_at)) in una sede aperta adesso, accoda 'order_unseen'
-- (app 'staff') agli stessi destinatari del nuovo ordine e aggiorna last_alert_at.
-- Restituisce il numero di ordini avvisati; una seconda chiamata nella stessa finestra
-- restituisce 0. TETTO: al massimo 60 rinvii per ordine (decisions §13; era 6 in 0007, alzato da 0022 / §27). Si contano le righe order_unseen
-- già accodate per quell'ordine, in qualsiasi stato, per destinatario (un rinvio genera una riga per
-- destinatario: si prende il massimo fra i destinatari, quindi 60 righe di uno stesso utente = 60
-- rinvii). Un ordine al tetto non accoda nulla, non conta nel risultato, ma last_alert_at avanza
-- comunque: la scansione non lo rivaluta a ogni minuto, solo a ogni finestra. Le righe bloccate (es. un'accettazione in corso) vengono saltate e riprese al
-- giro successivo. Chiamata dal cron (enqueue-unseen-order-reminders) o da service_role.
-- ---------------------------------------------------------------------------
create or replace function public.enqueue_unseen_order_reminders(p_minutes int) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v record;
  v_count int := 0;
  v_cap constant int := 60;
  v_sent int;
begin
  if p_minutes is null or p_minutes <= 0 then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'p_minutes deve essere un intero > 0';
  end if;
  for v in
    select o.id, o.location_id, l.name as location_name, o.type, o.created_at
      from public.orders o
      join public.locations l on l.id = o.location_id
     where o.status = 'nuovo'
       and coalesce(o.last_alert_at, o.created_at) <= now() - make_interval(mins => p_minutes)
       and public.opening_hours_contains(l.opening_hours, now())
     order by o.created_at, o.id
     for update of o skip locked
  loop
    select coalesce(max(c.n), 0) into v_sent
      from (select count(*) as n
              from public.notifications_outbox q
             where q.kind = 'order_unseen' and q.payload ->> 'order_id' = v.id::text
             group by q.user_id) c;
    if v_sent >= v_cap then
      update public.orders set last_alert_at = now() where id = v.id;
      continue;
    end if;
    insert into public.notifications_outbox (user_id, app, kind, payload)
    select r.user_id, 'staff', 'order_unseen',
           jsonb_build_object('order_id', v.id, 'location_id', v.location_id, 'location_name', v.location_name,
                              'type', v.type,
                              'minutes_waiting', floor(extract(epoch from now() - v.created_at) / 60)::int)
      from public.push_staff_recipients(v.location_id) as r(user_id);
    update public.orders set last_alert_at = now() where id = v.id;
    v_count := v_count + 1;
  end loop;
  return v_count;
end $$;
revoke all on function public.enqueue_unseen_order_reminders(int) from public, anon, authenticated, service_role;
grant execute on function public.enqueue_unseen_order_reminders(int) to service_role;
