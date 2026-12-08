-- 0001 menu: sedi, categorie, prodotti, opzioni, ingredienti + RLS.

-- Stub: sostituito da 0002 (create or replace, stessa firma).
create function public.is_admin() returns boolean
language sql stable as $$ select false $$;

-- Validazione orari di apertura: oggetto con chiavi mon..sun, ogni valore un array di
-- fasce [inizio, fine] "HH:MM" (la fine può essere "24:00"), inizio < fine. Non solleva mai.
-- Chiamata dal CHECK su locations, quindi eseguibile da chi scrive tramite RLS
-- (authenticated, service_role); revocata a public/anon (non serve loro).
create function public.opening_hours_valid(h jsonb) returns boolean
language plpgsql immutable set search_path = '' as $$
declare
  k text;
  v jsonb;
  slot jsonb;
  s text;
  e text;
begin
  if h is null or jsonb_typeof(h) <> 'object' then return false; end if;
  for k, v in select key, value from jsonb_each(h) loop
    if k not in ('mon','tue','wed','thu','fri','sat','sun') then return false; end if;
    if jsonb_typeof(v) <> 'array' then return false; end if;
    for slot in select value from jsonb_array_elements(v) loop
      if jsonb_typeof(slot) <> 'array' or jsonb_array_length(slot) <> 2 then return false; end if;
      if jsonb_typeof(slot -> 0) <> 'string' or jsonb_typeof(slot -> 1) <> 'string' then return false; end if;
      s := slot ->> 0;
      e := slot ->> 1;
      if s !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then return false; end if;
      if e !~ '^(([01][0-9]|2[0-3]):[0-5][0-9]|24:00)$' then return false; end if;
      if s >= e then return false; end if;
    end loop;
  end loop;
  return true;
exception when others then
  return false;
end $$;
revoke all on function public.opening_hours_valid(jsonb) from public, anon;
grant execute on function public.opening_hours_valid(jsonb) to authenticated, service_role;

create table public.locations (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  address text,
  opening_hours jsonb not null default '{}'
    constraint locations_opening_hours_valid check (public.opening_hours_valid(opening_hours)),
  orders_enabled boolean not null default true,
  orders_supported boolean not null default true,
  delivery_fee numeric(8,2) not null default 0 check (delivery_fee >= 0),
  min_lead_minutes int not null default 30 check (min_lead_minutes >= 0)
);

create table public.categories (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  sort_order int not null default 0
);

create table public.products (
  id uuid primary key default gen_random_uuid(),
  category_id uuid not null references public.categories(id) on delete restrict,
  name text not null,
  description text,
  image_url text,
  base_price numeric(8,2) not null check (base_price >= 0),
  available boolean not null default true
);
create index products_category_id_idx on public.products(category_id);

create table public.location_products (
  location_id uuid not null references public.locations(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  price_override numeric(8,2) check (price_override >= 0),
  available boolean not null default true,
  primary key (location_id, product_id)
);
create index location_products_product_id_idx on public.location_products(product_id);

create table public.option_groups (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  name text not null,
  min_select int not null default 0 check (min_select >= 0),
  max_select int not null default 1,
  check (min_select <= max_select)
);
create index option_groups_product_id_idx on public.option_groups(product_id);

create table public.options (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references public.option_groups(id) on delete cascade,
  name text not null,
  extra_price numeric(8,2) not null default 0 check (extra_price >= 0),
  available boolean not null default true
);
create index options_group_id_idx on public.options(group_id);

create table public.product_ingredients (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  name text not null,
  removable boolean not null default true
);
create index product_ingredients_product_id_idx on public.product_ingredients(product_id);

-- RLS: lettura pubblica, scrittura solo admin.
do $$
declare t text;
begin
  foreach t in array array['locations','categories','products','location_products','option_groups','options','product_ingredients'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to anon', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
    execute format('create policy %I on public.%I for select using (true)', t || '_read', t);
    execute format('create policy %I on public.%I for all to authenticated using (public.is_admin()) with check (public.is_admin())', t || '_admin_write', t);
  end loop;
end $$;
