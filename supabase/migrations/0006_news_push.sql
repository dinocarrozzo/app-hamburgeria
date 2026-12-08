-- 0006 novità e token push: news, push_tokens (con app), can_register_push_app,
-- register_push_token / unregister_push_token, pulizia dei token al cambio di ruolo.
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

-- ---------------------------------------------------------------------------
-- Registrazione del token del DISPOSITIVO (decisions §9.1). I tablet dello staff sono condivisi:
-- il token FCM appartiene al dispositivo, non alla persona, e il token è univoco. Con le sole
-- policy un secondo utente sullo stesso tablet non potrebbe registrarlo (23505 / riga altrui).
-- register_push_token sposta la proprietà della riga al chiamante: possedere il token FCM (un
-- valore lungo e non indovinabile, che FCM consegna solo all'app installata sul dispositivo) è la
-- prova che il chiamante sta usando quel dispositivo adesso; chi prima lo usava non deve più
-- ricevere i messaggi su un dispositivo che non ha in mano. Il tipo di app resta vincolato da
-- can_register_push_app (un cliente non può prendersi un token 'staff').
-- Errori: not_authenticated; invalid_request (token 1..4096 caratteri, platform/app fuori elenco);
-- forbidden (app non ammessa per il chiamante). L'app la chiama al login e a ogni rinnovo del token.
-- ---------------------------------------------------------------------------
create function public.register_push_token(p_token text, p_platform text, p_app text, p_marketing_consent boolean default false)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  if p_token is null or char_length(p_token) not between 1 and 4096 then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'token di 1..4096 caratteri';
  end if;
  if p_platform is null or p_platform not in ('ios', 'android', 'web') then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'platform: ios, android o web';
  end if;
  if p_app is null or p_app not in ('customer', 'staff', 'rider') then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'app: customer, staff o rider';
  end if;
  if not public.can_register_push_app(p_app) then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  insert into public.push_tokens (user_id, token, platform, app, marketing_consent)
  values (v_uid, p_token, p_platform, p_app, coalesce(p_marketing_consent, false))
  on conflict (token) do update
    set user_id = excluded.user_id,
        platform = excluded.platform,
        app = excluded.app,
        marketing_consent = excluded.marketing_consent;
end $$;
revoke all on function public.register_push_token(text, text, text, boolean) from public, anon, authenticated, service_role;
grant execute on function public.register_push_token(text, text, text, boolean) to authenticated;

-- Al logout: cancella la riga del chiamante per quel token (nessun errore se non c'è; mai righe
-- di altri utenti, anche con lo stesso token).
create function public.unregister_push_token(p_token text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  delete from public.push_tokens t where t.token = p_token and t.user_id = auth.uid();
end $$;
revoke all on function public.unregister_push_token(text) from public, anon, authenticated, service_role;
grant execute on function public.unregister_push_token(text) to authenticated;

-- Cambio di ruolo: chi non è più staff/admin perde i token 'staff' (non deve più ricevere i nuovi
-- ordini); i token 'rider' si tengono solo con il ruolo rider (che ancora non esiste). I token
-- 'customer' restano. Interna (trigger): nessuno la esegue direttamente.
create function public.drop_push_tokens_on_role_change() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.push_tokens t
   where t.user_id = new.id
     and ((t.app = 'staff' and new.role::text not in ('staff', 'admin'))
       or (t.app = 'rider' and new.role::text <> 'rider'));
  return null;
end $$;
revoke all on function public.drop_push_tokens_on_role_change() from public, anon, authenticated, service_role;

create trigger profiles_drop_push_tokens_on_role_change
  after update of role on public.profiles
  for each row execute function public.drop_push_tokens_on_role_change();
