-- 0014 report di fine turno del rider (Fase 1b, Blocco B): shift_report_rows (una riga per
-- consegna del turno) e shift_report_summary (totali in jsonb).
--
-- Regole comuni (decisions.md §1, §16): security definer con search_path vuoto; errori P0001 con
-- il codice nudo; EXECUTE solo ad authenticated. Funzioni di sola lettura (stable).
-- Dati minimi: nome del cliente e indirizzo (senza note), orari, durata, totale, pagamento.
-- MAI telefono, email, nota dell'ordine o note dell'indirizzo.
--
-- Quali ordini: quelli con rider_shift_id = turno e stato
--   'completato'  consegna conclusa (dal rider con contanti/POS, o dallo staff: paid_with null =
--                 "non indicato" -> unspecified_total);
--   'annullato'   annullata durante la consegna: ELENCATA (stato 'annullato', senza durata) ma
--                 ESCLUSA dai totali; contata in 'cancelled';
--   'in_consegna' ancora in corso (solo a turno aperto): elencata, esclusa dai totali, contata in
--                 'in_progress'.
-- Una consegna rilasciata perde rider_shift_id (release_delivery) e quindi non compare: non è
-- stata consegnata in quel turno.
-- Durata = delivered_at - rider_claimed_at in secondi interi (troncati), solo per 'completato'.
--
-- Autorizzazione: il rider del turno, lo staff della sede del TURNO, l'admin; altrimenti
-- forbidden. Minimizzazione per il rider (staff e admin leggono sempre tutto):
--   - RIGHE (nomi e indirizzi): solo a turno aperto o finito da meno di 12 ore, E per ogni riga
--     la stessa condizione della RLS di orders (§15 I2): consegna ancora 'in_consegna' o presa da
--     meno di 12 ore. Un turno dimenticato aperto per giorni non riapre l'accesso alle consegne
--     vecchie (decisions §16, I1);
--   - RIEPILOGO (nessun dato personale): sempre.
-- Errori: not_authenticated; shift_not_found (id inesistente o null); forbidden.

-- ---------------------------------------------------------------------------
-- Righe del report, ordinate per ora di presa in carico (poi id).
-- ---------------------------------------------------------------------------
create function public.shift_report_rows(p_shift_id uuid)
returns table (order_id uuid, status text, customer_name text, address text, claimed_at timestamptz,
               delivered_at timestamptz, duration_seconds int, total numeric, paid_with text)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_shift public.rider_shifts%rowtype;
  v_full boolean;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  select * into v_shift from public.rider_shifts s where s.id = p_shift_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'shift_not_found';
  end if;
  -- staff della sede del turno e admin: tutte le righe; il rider: filtro per riga (sotto)
  v_full := public.is_admin() or coalesce(public.staff_location() = v_shift.location_id, false);
  if not (v_full
          or (coalesce(v_shift.rider_id = v_uid, false)
              and (v_shift.ended_at is null or v_shift.ended_at > now() - interval '12 hours'))) then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  return query
    select o.id, o.status::text, o.customer_name, o.address, o.rider_claimed_at, o.delivered_at,
           case when o.status = 'completato'
                then floor(extract(epoch from o.delivered_at - o.rider_claimed_at))::int end,
           o.total::numeric, o.paid_with
      from public.orders o
     where o.rider_shift_id = p_shift_id
       and o.status in ('completato', 'annullato', 'in_consegna')
       and (v_full or o.status = 'in_consegna' or o.rider_claimed_at > now() - interval '12 hours')
     order by o.rider_claimed_at, o.id;
end $$;

-- ---------------------------------------------------------------------------
-- Riepilogo: {shift_id, started_at, ended_at, partial (turno ancora aperto), deliveries
-- (completate), avg_duration_seconds (media delle durate delle completate, arrotondata al secondo;
-- null senza consegne), cash_total, pos_total, unspecified_total (completate senza pagamento
-- indicato), cancelled, in_progress}. Importi numeric con due decimali (0.00 se nessuno).
-- ---------------------------------------------------------------------------
create function public.shift_report_summary(p_shift_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_shift public.rider_shifts%rowtype;
  v_result jsonb;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  select * into v_shift from public.rider_shifts s where s.id = p_shift_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'shift_not_found';
  end if;
  if not (public.is_admin()
          or coalesce(public.staff_location() = v_shift.location_id, false)
          or coalesce(v_shift.rider_id = v_uid, false)) then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  select jsonb_build_object(
           'shift_id', v_shift.id,
           'started_at', v_shift.started_at,
           'ended_at', v_shift.ended_at,
           'partial', v_shift.ended_at is null,
           'deliveries', count(*) filter (where o.status = 'completato'),
           'avg_duration_seconds',
             round(avg(extract(epoch from o.delivered_at - o.rider_claimed_at)) filter (where o.status = 'completato'))::int,
           'cash_total', coalesce(sum(o.total) filter (where o.status = 'completato' and o.paid_with = 'cash'), 0.00),
           'pos_total', coalesce(sum(o.total) filter (where o.status = 'completato' and o.paid_with = 'pos'), 0.00),
           'unspecified_total', coalesce(sum(o.total) filter (where o.status = 'completato' and o.paid_with is null), 0.00),
           'cancelled', count(*) filter (where o.status = 'annullato'),
           'in_progress', count(*) filter (where o.status = 'in_consegna'))
    into v_result
    from public.orders o
   where o.rider_shift_id = p_shift_id;
  return v_result;
end $$;

revoke all on function public.shift_report_rows(uuid) from public, anon, service_role;
revoke all on function public.shift_report_summary(uuid) from public, anon, service_role;
grant execute on function public.shift_report_rows(uuid) to authenticated;
grant execute on function public.shift_report_summary(uuid) to authenticated;
