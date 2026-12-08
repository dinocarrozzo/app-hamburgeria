-- 0002 profili e ruoli: profiles, is_admin(), staff_location(), trigger di registrazione.

create type public.user_role as enum ('customer', 'staff', 'admin');

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text,
  phone text,
  email text,
  role public.user_role not null default 'customer',
  location_id uuid references public.locations(id) on delete set null,
  check (role <> 'staff' or location_id is not null)
);
create index profiles_location_id_idx on public.profiles(location_id);

-- Sostituisce lo stub di 0001 (stessa firma). NULL-safe: senza sub non c'è riga -> false.
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin'
  )
$$;

-- Sede dello staff chiamante; NULL per clienti, admin e anonimi.
create function public.staff_location() returns uuid
language sql stable security definer set search_path = '' as $$
  select (
    select p.location_id from public.profiles p
    where p.id = auth.uid() and p.role = 'staff'
  )
$$;

revoke all on function public.is_admin() from public, anon;
revoke all on function public.staff_location() from public, anon;
grant execute on function public.is_admin() to authenticated, service_role;
grant execute on function public.staff_location() to authenticated, service_role;

-- Profilo alla registrazione: ruolo sempre 'customer', mai letto dai metadati.
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, email, full_name, phone, role)
  values (
    new.id,
    new.email,
    new.raw_user_meta_data ->> 'full_name',
    new.raw_user_meta_data ->> 'phone',
    'customer'
  );
  return new;
end $$;
revoke all on function public.handle_new_user() from public, anon, authenticated, service_role;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- RLS: il client legge il proprio profilo (l'admin tutti) e aggiorna solo nome e telefono.
-- Ruolo e sede cambiano solo con service role.
alter table public.profiles enable row level security;
revoke all on public.profiles from anon, authenticated;
grant select on public.profiles to authenticated;
grant update (full_name, phone) on public.profiles to authenticated;

create policy profiles_select on public.profiles for select to authenticated
  using (id = auth.uid() or public.is_admin());
create policy profiles_update_own on public.profiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());
