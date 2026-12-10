-- 0010 turni dei rider (Fase 1b, Blocco A): vincolo sede per staff e rider, token push 'rider',
-- tabella rider_shifts e RPC start_shift / end_shift / close_shift.
--
-- Regole comuni (decisions.md §1): funzioni security definer con search_path vuoto e nomi
-- qualificati; errori P0001 con il codice nudo; EXECUTE revocato a public/anon/service_role e
-- concesso solo ad authenticated; guardie NULL-safe (coalesce(staff_location() = x, false)).

-- ---------------------------------------------------------------------------
-- Vincolo: staff e rider hanno sempre una sede (sostituisce il CHECK solo-staff di 0002,
-- nome generato da Postgres: profiles_check).
-- ---------------------------------------------------------------------------
alter table public.profiles drop constraint profiles_check;
alter table public.profiles add constraint profiles_location_required
  check (role not in ('staff', 'rider') or location_id is not null);

-- ---------------------------------------------------------------------------
-- Token push 'rider': ora consentiti al ruolo rider (stessa firma e stesse ACL di 0006;
-- create or replace conserva le ACL, che qui si riaffermano comunque).
-- ---------------------------------------------------------------------------
create or replace function public.can_register_push_app(p_app text) returns boolean
language sql stable security definer set search_path = '' as $$
  select case p_app
    when 'customer' then auth.uid() is not null
    when 'staff' then coalesce(public.is_admin() or public.staff_location() is not null, false)
    when 'rider' then exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'rider')
    else false
  end
$$;
revoke all on function public.can_register_push_app(text) from public, anon, authenticated, service_role;
grant execute on function public.can_register_push_app(text) to authenticated;

-- ---------------------------------------------------------------------------
-- Turni. Un solo turno aperto (ended_at null) per rider. La sede è quella del profilo del rider
-- all'apertura. rider_id: on delete set null, così il turno (e gli incassi del report) restano
-- anche se l'account del rider viene cancellato.
-- ---------------------------------------------------------------------------
create table public.rider_shifts (
  id uuid primary key default gen_random_uuid(),
  rider_id uuid references auth.users(id) on delete set null,
  location_id uuid not null references public.locations(id),
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  check (ended_at is null or ended_at >= started_at)
);
create unique index rider_shifts_one_open on public.rider_shifts (rider_id) where ended_at is null;
create index rider_shifts_location_id_idx on public.rider_shifts (location_id, started_at);

-- Account del rider cancellato: la FK mette rider_id a null (UPDATE che attiva i trigger di riga);
-- un turno ancora aperto si chiude adesso, altrimenti resterebbe aperto per sempre (nessuno
-- potrebbe più chiuderlo con close_shift). Le sue consegne in corso restano con rider_id null e
-- lo staff le riporta a 'pronto' con release_delivery. Interna: nessun client la esegue.
create function public.close_orphan_rider_shift() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.rider_id is null and old.rider_id is not null and new.ended_at is null then
    new.ended_at := now();
  end if;
  return new;
end $$;
revoke all on function public.close_orphan_rider_shift() from public, anon, authenticated, service_role;
create trigger rider_shifts_close_orphan
  before update of rider_id on public.rider_shifts
  for each row execute function public.close_orphan_rider_shift();

-- RLS: il rider legge i propri turni, staff della sede e admin quelli della sede / tutti.
-- Nessuna scrittura diretta: solo le funzioni.
alter table public.rider_shifts enable row level security;
revoke all on public.rider_shifts from public, anon, authenticated;
grant select on public.rider_shifts to authenticated;
create policy rider_shifts_select on public.rider_shifts for select to authenticated
  using (
    rider_id = auth.uid()
    or coalesce(location_id = public.staff_location(), false)
    or public.is_admin()
  );

-- Apre il turno del rider chiamante. Errori: not_authenticated; forbidden (ruolo diverso da
-- rider); shift_already_open. Il blocco FOR UPDATE della riga del profilo serializza due avvii
-- concorrenti dello stesso rider (il secondo vede il turno del primo: niente 23505 grezzo).
create function public.start_shift() returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_location uuid;
  v_id uuid;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  select p.role, p.location_id into v_role, v_location from public.profiles p where p.id = v_uid for update;
  if not found or v_role <> 'rider' then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  if exists (select 1 from public.rider_shifts s where s.rider_id = v_uid and s.ended_at is null) then
    raise exception using errcode = 'P0001', message = 'shift_already_open';
  end if;
  insert into public.rider_shifts (rider_id, location_id) values (v_uid, v_location) returning id into v_id;
  return v_id;
end $$;

-- Chiude il turno aperto del chiamante. Nessun controllo di ruolo: chi non ha un turno aperto
-- riceve no_open_shift (così anche un rider appena retrocesso può chiudere il proprio turno).
-- delivery_in_progress se il turno ha una consegna 'in_consegna'. Il blocco FOR UPDATE del turno
-- si scontra con il FOR SHARE di claim_delivery: una presa concorrente o finisce prima (e qui si
-- vede la consegna in corso) o aspetta e poi trova il turno chiuso (not_in_shift).
create function public.end_shift() returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_shift uuid;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  select s.id into v_shift from public.rider_shifts s where s.rider_id = v_uid and s.ended_at is null for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'no_open_shift';
  end if;
  if exists (select 1 from public.orders o where o.rider_shift_id = v_shift and o.status = 'in_consegna') then
    raise exception using errcode = 'P0001', message = 'delivery_in_progress';
  end if;
  update public.rider_shifts set ended_at = now() where id = v_shift;
end $$;

-- Chiude il turno aperto di un rider (staff della sede del turno, o admin). Errori:
-- not_authenticated; forbidden; no_open_shift; delivery_in_progress.
-- Senza turno aperto l'autorizzazione si valuta sulla sede del profilo del rider, così lo staff
-- di un'altra sede riceve sempre forbidden (non scopre se il turno esiste).
-- La sede si verifica PRIMA di bloccare (lo staff di un'altra sede non prende mai il blocco del
-- turno di un rider altrui). Poi si blocca ESATTAMENTE il turno letto e autorizzato (per id, se
-- ancora aperto): se nel frattempo il rider lo ha chiuso e ne ha aperto un altro (magari in
-- un'altra sede dopo un cambio di sede) quello nuovo non viene toccato -> no_open_shift
-- (decisions §16, M7). La sede di un turno non cambia, quindi resta valida dopo il blocco.
create function public.close_shift(p_rider_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_shift public.rider_shifts%rowtype;
  v_shift_id uuid;
  v_location uuid;
begin
  if auth.uid() is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  if not (public.is_admin() or public.staff_location() is not null) then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  -- turno aperto e sua sede, o in mancanza la sede del profilo del rider (lettura senza blocco)
  select s.id, s.location_id into v_shift_id, v_location
    from public.rider_shifts s where s.rider_id = p_rider_id and s.ended_at is null;
  if v_shift_id is null then
    v_location := (select p.location_id from public.profiles p where p.id = p_rider_id);
  end if;
  if not (public.is_admin() or coalesce(public.staff_location() = v_location, false)) then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  -- blocco del turno autorizzato (per id), solo se ancora aperto
  select * into v_shift from public.rider_shifts s where s.id = v_shift_id and s.ended_at is null for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'no_open_shift';
  end if;
  if exists (select 1 from public.orders o where o.rider_shift_id = v_shift.id and o.status = 'in_consegna') then
    raise exception using errcode = 'P0001', message = 'delivery_in_progress';
  end if;
  update public.rider_shifts set ended_at = now() where id = v_shift.id;
end $$;

revoke all on function public.start_shift() from public, anon, service_role;
revoke all on function public.end_shift() from public, anon, service_role;
revoke all on function public.close_shift(uuid) from public, anon, service_role;
grant execute on function public.start_shift() to authenticated;
grant execute on function public.end_shift() to authenticated;
grant execute on function public.close_shift(uuid) to authenticated;
