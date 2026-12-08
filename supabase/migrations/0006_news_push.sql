-- 0006 novità e token push: news, push_tokens (con app), can_register_push_app.
-- Novità: lettura pubblica (anon e authenticated) delle sole righe già pubblicate
-- (published_at <= now()); l'admin vede anche bozze e programmate e scrive; lo staff non scrive.
-- Token push: ogni utente lavora solo sulle proprie righe; l'admin non ha accessi speciali (i push
-- li invia il server con service_role, che bypassa RLS).

create table public.news (
  id uuid primary key default gen_random_uuid(),
  title text not null check (char_length(btrim(title)) between 1 and 200),
  body text not null check (char_length(btrim(body)) between 1 and 5000),
  image_url text,
  -- null = tutte le sedi; cancellata la sede si cancellano le sue novità
  location_id uuid references public.locations(id) on delete cascade,
  published_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
create index news_location_id_idx on public.news(location_id);
create index news_published_at_idx on public.news(published_at desc);

-- Un token per riga, univoco globale. Limite noto: su un dispositivo condiviso un secondo utente
-- non può riregistrare lo stesso token (Fase 2: RPC di riassegnazione o cancellazione al logout).
create table public.push_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  token text not null unique check (char_length(token) between 1 and 4096),
  platform text not null check (platform in ('ios', 'android', 'web')),
  marketing_consent boolean not null default false,
  created_at timestamptz not null default now(),
  -- app che ha registrato il token: i messaggi vanno solo ai token dell'app giusta (§9.1)
  app text not null check (app in ('customer', 'staff', 'rider'))
);
create index push_tokens_user_id_idx on public.push_tokens(user_id);

-- RLS. news: la policy di lettura pubblica NON chiama is_admin() (non eseguibile da anon, §7);
-- l'admin ha una policy separata solo per authenticated. Le scritture dei client passano
-- unicamente dalla policy admin (authenticated ha il privilegio, ma senza policy = nessuna riga).
alter table public.news enable row level security;
alter table public.push_tokens enable row level security;
revoke all on public.news, public.push_tokens from public, anon, authenticated;
grant select on public.news to anon;
grant select, insert, update, delete on public.news to authenticated;
-- push_tokens: anon nessun privilegio; update solo su token e marketing_consent
-- (user_id, platform e app immutabili: per cambiarli si registra un nuovo token).
grant select, insert, delete on public.push_tokens to authenticated;
grant update (token, marketing_consent) on public.push_tokens to authenticated;

create policy news_select_published on public.news for select to anon, authenticated
  using (published_at <= now());
create policy news_admin on public.news for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
-- Chi può avere un token di quale app (decisions §9.1): customer -> ogni utente autenticato;
-- staff -> admin o staff con sede (NULL-safe: staff_location() è NULL per clienti e admin);
-- rider -> nessuno finché non esiste il ruolo (la Fase 1b ridefinisce la funzione). Un cliente
-- con un token 'staff' riceverebbe i dati dei nuovi ordini. Usata nel with check della policy.
create function public.can_register_push_app(p_app text) returns boolean
language sql stable security definer set search_path = '' as $$
  select case p_app
    when 'customer' then auth.uid() is not null
    when 'staff' then coalesce(public.is_admin() or public.staff_location() is not null, false)
    else false
  end
$$;
revoke all on function public.can_register_push_app(text) from public, anon, authenticated, service_role;
grant execute on function public.can_register_push_app(text) to authenticated;

create policy push_tokens_own on public.push_tokens for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid() and public.can_register_push_app(app));
