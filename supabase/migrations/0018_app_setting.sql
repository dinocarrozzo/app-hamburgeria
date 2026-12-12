-- 0018 impostazioni da un'unica funzione (con ripiego su Vault) e chiusura del turno per id
-- (Fase 1b, revisione finale: I3, M1, M4 in decisions.md §19).
--
-- 1. app_setting(name): legge app.settings.<name> (alter database … set) e, se assente o vuota,
--    il segreto Vault con lo stesso nome (vault.decrypted_secrets). Sui progetti dove
--    `alter database` è negato basta quindi salvare i valori in Vault: nessuna funzione da
--    ridefinire a mano. Valore ripulito dagli spazi; vuoto o assente -> null. Nome ammesso:
--    ^[a-z][a-z0-9_]{0,62}$ (altrimenti null). Vault è letto con SQL dinamico solo se la vista
--    esiste (in locale e nei test può mancare: nessun errore).
--    security definer (Vault è leggibile solo dal proprietario), NON eseguibile dai client né da
--    service_role: la usano solo le funzioni interne qui sotto (proprietario postgres).
-- 2. Le funzioni che leggevano current_setting('app.settings.*') passano da app_setting, con
--    stessa firma, attributi e privilegi (create or replace): request_push_drain,
--    unseen_reminder_minutes (0007), campaign_image_url_ok, log_marketing_consent,
--    campaigns_validate (0015).
-- 3. campaigns_validate distingue images_not_configured (manca promo_images_base_url: il
--    pannello dice di avvisare chi gestisce il sistema invece di far ricaricare l'immagine) da
--    invalid_image_url.
-- 4. close_rider_shift(p_shift_id): come close_shift(p_rider_id) ma sul turno indicato, così la
--    conferma del pannello chiude esattamente il turno che lo staff vede; se nel frattempo il
--    rider l'ha chiuso e ne ha aperto un altro -> no_open_shift (il nuovo non si tocca).
--    Errori: not_authenticated; forbidden (non staff/admin, o staff di un'altra sede: la sede
--    del turno non cambia, si verifica prima del blocco); shift_not_found; no_open_shift;
--    delivery_in_progress. close_shift(p_rider_id) resta invariata.

create function public.app_setting(p_name text) returns text
language plpgsql stable security definer set search_path = '' as $$
declare
  v_value text;
begin
  if p_name is null or p_name !~ '^[a-z][a-z0-9_]{0,62}$' then
    return null;
  end if;
  v_value := nullif(btrim(current_setting('app.settings.' || p_name, true)), '');
  if v_value is null and to_regclass('vault.decrypted_secrets') is not null then
    execute 'select s.decrypted_secret from vault.decrypted_secrets s where s.name = $1 order by s.decrypted_secret limit 1'
      into v_value using p_name;
    v_value := nullif(btrim(v_value), '');
  end if;
  return v_value;
end $$;
revoke all on function public.app_setting(text) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 0007: sveglia send-push e soglia dei rinvii
-- ---------------------------------------------------------------------------
create or replace function public.request_push_drain(p_reason text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_url text := public.app_setting('functions_url');
  v_secret text := public.app_setting('webhook_secret');
begin
  if v_url is null or v_secret is null then
    return false;
  end if;
  if to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is null then
    return false;
  end if;
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := $4)'
    using rtrim(v_url, '/') || '/send-push',
          jsonb_build_object('reason', p_reason),
          jsonb_build_object('Content-Type', 'application/json', 'x-webhook-secret', v_secret),
          30000;
  return true;
end $$;

create or replace function public.unseen_reminder_minutes() returns int
language plpgsql stable security definer set search_path = '' as $$
declare
  v_digits text := substring(public.app_setting('unseen_reminder_minutes') from '^\s*([0-9]{1,4})\s*$');
begin
  if v_digits is not null and v_digits::int between 1 and 1440 then
    return v_digits::int;
  end if;
  return 5;
end $$;

-- ---------------------------------------------------------------------------
-- 0015: immagini delle campagne e registro dei consensi
-- ---------------------------------------------------------------------------
create or replace function public.campaign_image_url_ok(p_url text) returns boolean
language plpgsql stable set search_path = '' as $$
declare
  v_base text := public.app_setting('promo_images_base_url');
  v_file text;
begin
  if p_url is null or char_length(p_url) > 2048 then
    return false;
  end if;
  if v_base is null or left(v_base, 8) <> 'https://' then
    return false;
  end if;
  v_base := rtrim(v_base, '/') || '/';
  if left(p_url, char_length(v_base)) <> v_base then
    return false;
  end if;
  v_file := substr(p_url, char_length(v_base) + 1);
  return v_file ~ '^[A-Za-z0-9_-][A-Za-z0-9._/-]*$' and position('..' in v_file) = 0 and position('//' in v_file) = 0;
end $$;

create or replace function public.campaigns_validate() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (tg_op = 'INSERT' or new.image_url is distinct from old.image_url) and new.image_url is not null then
    if public.app_setting('promo_images_base_url') is null then
      raise exception using errcode = 'P0001', message = 'images_not_configured';
    end if;
    if not public.campaign_image_url_ok(new.image_url) then
      raise exception using errcode = 'P0001', message = 'invalid_image_url';
    end if;
  end if;
  if (tg_op = 'INSERT' or new.deep_link is distinct from old.deep_link)
     and new.deep_link is not null and not public.campaign_deep_link_ok(new.deep_link) then
    raise exception using errcode = 'P0001', message = 'invalid_deep_link';
  end if;
  if (tg_op = 'INSERT' or new.segment is distinct from old.segment) and not public.campaign_segment_ok(new.segment) then
    raise exception using errcode = 'P0001', message = 'invalid_segment';
  end if;
  return new;
end $$;

create or replace function public.log_marketing_consent() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.app <> 'customer' then
    return null;
  end if;
  if (tg_op = 'INSERT' and new.marketing_consent)
     or (tg_op = 'UPDATE' and new.user_id = old.user_id and new.marketing_consent <> old.marketing_consent)
     or (tg_op = 'UPDATE' and new.user_id <> old.user_id and new.marketing_consent) then
    insert into public.consent_log (user_id, granted, policy_version, token_id)
    values (new.user_id, new.marketing_consent, left(public.app_setting('marketing_policy_version'), 100), new.id);
  end if;
  return null;
end $$;

-- ---------------------------------------------------------------------------
-- Chiusura del turno indicato (pannello)
-- ---------------------------------------------------------------------------
create function public.close_rider_shift(p_shift_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_location uuid;
begin
  if auth.uid() is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  if not (public.is_admin() or public.staff_location() is not null) then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  -- sede del turno (non cambia) letta senza blocco: lo staff di un'altra sede non prende mai il blocco
  select s.location_id into v_location from public.rider_shifts s where s.id = p_shift_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'shift_not_found';
  end if;
  if not (public.is_admin() or coalesce(public.staff_location() = v_location, false)) then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  perform 1 from public.rider_shifts s where s.id = p_shift_id and s.ended_at is null for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'no_open_shift';
  end if;
  if exists (select 1 from public.orders o where o.rider_shift_id = p_shift_id and o.status = 'in_consegna') then
    raise exception using errcode = 'P0001', message = 'delivery_in_progress';
  end if;
  update public.rider_shifts set ended_at = now() where id = p_shift_id;
end $$;
revoke all on function public.close_rider_shift(uuid) from public, anon, service_role;
grant execute on function public.close_rider_shift(uuid) to authenticated;
