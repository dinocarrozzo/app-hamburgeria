-- 0015 promozioni e avvisi ai clienti (Fase 1b, Blocco C; spec §2.5, decisions §17):
--   campaigns        campagne composte dall'admin (promozione | avviso informativo), segmenti estendibili
--   consent_log      registro delle concessioni/ritiri del consenso marketing (GDPR)
--   preview_campaign / send_campaign / cancel_campaign   RPC solo admin
--   enqueue_campaign_batch / run_campaign_batches        invio a lotti (cron, 0016)
--   bucket Storage promo-images (protetto: lo schema storage non esiste nel Postgres locale)
--
-- Il database NON invia nulla: accoda righe in notifications_outbox (app 'customer', kind
-- campaign_promotion | campaign_info, payload {campaign_id, title, body, image_url, deep_link},
-- nessun dato personale); send-push le consegna (le promozioni solo ai token con consenso).
--
-- Impostazioni:
--   app.settings.promo_images_base_url   OBBLIGATORIA per le immagini: URL pubblico del bucket, es.
--       https://<progetto>.supabase.co/storage/v1/object/public/promo-images
--     le immagini delle campagne devono stare sotto questo prefisso. Se manca (o non è https)
--     nessuna immagine è accettata (le campagne senza immagine funzionano lo stesso).
--   app.settings.marketing_policy_version   (da impostare in produzione) versione dell'informativa in vigore, copiata in
--     consent_log.policy_version a ogni concessione/ritiro (es. 'informativa-2026-12').

-- ---------------------------------------------------------------------------
-- Validazioni (funzioni interne, usate dal trigger e da send_campaign)
-- ---------------------------------------------------------------------------
-- Immagine: solo sotto app.settings.promo_images_base_url (obbligatoria, https; senza -> false),
-- nome di file prudente (lettere, cifre, . _ - /; niente '..', '//', query, frammenti, credenziali).
create function public.campaign_image_url_ok(p_url text) returns boolean
language plpgsql stable set search_path = '' as $$
declare
  v_base text := nullif(btrim(current_setting('app.settings.promo_images_base_url', true)), '');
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
revoke all on function public.campaign_image_url_ok(text) from public, anon, authenticated, service_role;

-- Collegamenti diretti: elenco chiuso (UUID in minuscolo, come li restituisce Postgres).
create function public.campaign_deep_link_ok(p_link text) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(
    p_link ~ '^hamburgeria://(promo|news|product)/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    or p_link ~ '^hamburgeria://menu(\?location=[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})?$',
    false)
$$;
revoke all on function public.campaign_deep_link_ok(text) from public, anon, authenticated, service_role;

-- Segmenti: oggetto {type, location_id?}. Tipi oggi: 'all' e 'consented'. ESTENDIBILE: un tipo nuovo
-- si aggiunge ridefinendo questa funzione e campaign_recipients (create or replace, stessa firma),
-- senza toccare la tabella.
create function public.campaign_segment_ok(p_segment jsonb) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(
    jsonb_typeof(p_segment) = 'object'
    and p_segment ->> 'type' in ('all', 'consented')
    and jsonb_typeof(p_segment -> 'type') = 'string'
    and not exists (select 1 from jsonb_object_keys(p_segment) k where k not in ('type', 'location_id'))
    and (not (p_segment ? 'location_id')
         or (jsonb_typeof(p_segment -> 'location_id') = 'string'
             and p_segment ->> 'location_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')),
    false)
$$;
revoke all on function public.campaign_segment_ok(jsonb) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- campaigns
-- Stati: draft (modificabile) -> scheduled (invio programmato) | sending (lotti in corso) -> sent;
-- draft/scheduled/sending -> cancelled. Lo stato e i contatori cambiano solo dalle funzioni.
-- force_send: l'admin ha confermato "Invia comunque" (per le programmate vale all'orario d'invio).
-- cursor_user_id: ultimo destinatario accodato (i lotti avanzano per user_id, nessun duplicato).
-- skipped_recent: destinatari saltati da un invio programmato NON forzato perché già raggiunti da
-- una promozione nelle 24 ore precedenti.
-- ---------------------------------------------------------------------------
create table public.campaigns (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('promotion', 'info')),
  title text not null check (char_length(title) <= 80 and char_length(btrim(title)) >= 1),
  body text not null check (char_length(body) <= 500 and char_length(btrim(body)) >= 1),
  image_url text check (char_length(image_url) <= 2048),
  deep_link text,
  segment jsonb not null default '{"type":"all"}',
  scheduled_at timestamptz,
  status text not null default 'draft' check (status in ('draft', 'scheduled', 'sending', 'sent', 'cancelled')),
  created_by uuid default auth.uid() references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  send_started_at timestamptz,
  sent_at timestamptz,
  recipients_count int not null default 0 check (recipients_count >= 0),
  skipped_recent int not null default 0 check (skipped_recent >= 0),
  limit_overridden boolean not null default false,
  force_send boolean not null default false,
  cursor_user_id uuid
);
create index campaigns_due_idx on public.campaigns (scheduled_at) where status = 'scheduled';
create index campaigns_sending_idx on public.campaigns (send_started_at) where status = 'sending';

-- Errori di dominio leggibili dal pannello (invece di 23514): invalid_image_url, invalid_deep_link,
-- invalid_segment. Si controllano solo i campi inseriti o cambiati (le funzioni che aggiornano lo
-- stato non rivalidano; send_campaign ricontrolla l'immagine perché l'impostazione può cambiare).
create function public.campaigns_validate() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (tg_op = 'INSERT' or new.image_url is distinct from old.image_url)
     and new.image_url is not null and not public.campaign_image_url_ok(new.image_url) then
    raise exception using errcode = 'P0001', message = 'invalid_image_url';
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
revoke all on function public.campaigns_validate() from public, anon, authenticated, service_role;
create trigger campaigns_validate before insert or update on public.campaigns
  for each row execute function public.campaigns_validate();

-- RLS: solo l'admin (policy per comando); scrittura solo delle bozze e solo dei campi di
-- composizione (grant di colonna). Staff, rider e clienti: nessuna riga. anon e service_role:
-- nessun privilegio (send-push legge tutto dal payload della coda).
alter table public.campaigns enable row level security;
revoke all on public.campaigns from public, anon, authenticated, service_role;
grant select, delete on public.campaigns to authenticated;
grant insert (kind, title, body, image_url, deep_link, segment, scheduled_at) on public.campaigns to authenticated;
grant update (kind, title, body, image_url, deep_link, segment, scheduled_at) on public.campaigns to authenticated;
create policy campaigns_admin_select on public.campaigns for select to authenticated using (public.is_admin());
create policy campaigns_admin_insert on public.campaigns for insert to authenticated with check (public.is_admin() and status = 'draft');
create policy campaigns_admin_update on public.campaigns for update to authenticated
  using (public.is_admin() and status = 'draft') with check (public.is_admin() and status = 'draft');
create policy campaigns_admin_delete on public.campaigns for delete to authenticated using (public.is_admin() and status = 'draft');

-- ---------------------------------------------------------------------------
-- consent_log: una riga per ogni concessione (granted = true) o ritiro (false) del consenso
-- marketing su un token dell'app clienti. Scritta solo dal trigger su push_tokens; il cliente legge
-- le proprie righe, l'admin tutte. token_id senza chiave esterna (i token si cancellano al logout:
-- la riga del registro resta). Cancellato l'account si cancella anche il registro.
-- ---------------------------------------------------------------------------
create table public.consent_log (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null default 'marketing' check (kind in ('marketing')),
  granted boolean not null,
  policy_version text check (char_length(policy_version) <= 100),
  token_id uuid,
  -- ora reale (non l'inizio della transazione): ordina più cambi nella stessa transazione
  created_at timestamptz not null default clock_timestamp()
);
create index consent_log_user_idx on public.consent_log (user_id, created_at);
alter table public.consent_log enable row level security;
revoke all on public.consent_log from public, anon, authenticated, service_role;
grant select on public.consent_log to authenticated;
create policy consent_log_select on public.consent_log for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

-- Trigger su push_tokens (copre register_push_token e le scritture dirette consentite al
-- cliente). Registra quando il consenso di un token cliente CAMBIA per il suo proprietario:
--   insert con consenso -> concessione; update dello stesso proprietario con valore diverso ->
--   concessione/ritiro; cambio di proprietario (dispositivo condiviso) con consenso -> concessione
--   per il nuovo proprietario. NON registra: lo spostamento del token a un altro utente per il
--   vecchio proprietario (non è un suo ritiro) e la cancellazione del token (logout, cambio di
--   ruolo, account cancellato: non sono ritiri, e con l'account cancellato una riga nuova
--   violerebbe la chiave esterna).
create function public.log_marketing_consent() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.app <> 'customer' then
    return null;
  end if;
  if (tg_op = 'INSERT' and new.marketing_consent)
     or (tg_op = 'UPDATE' and new.user_id = old.user_id and new.marketing_consent <> old.marketing_consent)
     or (tg_op = 'UPDATE' and new.user_id <> old.user_id and new.marketing_consent) then
    insert into public.consent_log (user_id, granted, policy_version, token_id)
    values (new.user_id, new.marketing_consent,
            left(nullif(btrim(current_setting('app.settings.marketing_policy_version', true)), ''), 100), new.id);
  end if;
  return null;
end $$;
revoke all on function public.log_marketing_consent() from public, anon, authenticated, service_role;
create trigger push_tokens_consent_log after insert or update of marketing_consent, user_id on public.push_tokens
  for each row execute function public.log_marketing_consent();

-- ---------------------------------------------------------------------------
-- Destinatari (interna): utenti con almeno un token dell'app clienti; per le PROMOZIONI solo chi
-- ha almeno un token con consenso (send-push poi invia solo ai token con consenso); per gli AVVISI
-- tutti. Segmento 'consented': solo chi ha consenso anche per gli avvisi. location_id: solo chi ha
-- ordinato in quella sede. Un tipo di segmento sconosciuto non restituisce nessuno.
-- ---------------------------------------------------------------------------
create function public.campaign_recipients(p_kind text, p_segment jsonb) returns setof uuid
language sql stable security definer set search_path = '' as $$
  select distinct t.user_id
    from public.push_tokens t
   where t.app = 'customer'
     and (p_kind = 'info' or (p_kind = 'promotion' and t.marketing_consent))
     and (p_segment ->> 'type' = 'all' or (p_segment ->> 'type' = 'consented' and t.marketing_consent))
     and (p_segment ->> 'location_id' is null
          or exists (select 1 from public.orders o
                      where o.user_id = t.user_id and o.location_id = (p_segment ->> 'location_id')::uuid))
$$;
revoke all on function public.campaign_recipients(text, jsonb) from public, anon, authenticated, service_role;

-- Conteggi dell'anteprima: destinatari e quanti hanno già ricevuto una PROMOZIONE (di un'altra
-- campagna) nelle ultime 24 ore. Si conta l'accodamento (created_at della riga), non la consegna.
create function public.campaign_audience(p_campaign public.campaigns) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'recipients', count(*),
    'already_received_24h', count(*) filter (where exists (
      select 1 from public.notifications_outbox q
       where q.kind = 'campaign_promotion' and q.user_id = r.user_id
         and q.created_at > now() - interval '24 hours'
         and q.payload ->> 'campaign_id' is distinct from p_campaign.id::text)))
    from public.campaign_recipients(p_campaign.kind, p_campaign.segment) as r(user_id)
$$;
revoke all on function public.campaign_audience(public.campaigns) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Accoda un lotto (interna; send_campaign e il cron): fino a p_limit destinatari (1..1000, null ->
-- 500) dopo il cursore, in ordine di user_id. Promozione NON forzata: salta (skipped_recent) chi ha
-- ricevuto una promozione nelle ultime 24 ore; forzata: li include e registra limit_overridden.
-- Un lotto non pieno chiude la campagna (sent). Solo campagne 'sending'; altrimenti 0.
-- ---------------------------------------------------------------------------
create function public.enqueue_campaign_batch(p_campaign_id uuid, p_limit int default 500) returns int
language plpgsql security definer set search_path = '' as $$
declare
  cmp public.campaigns%rowtype;
  v_limit int := greatest(1, least(coalesce(p_limit, 500), 1000));
  v_batch uuid[];
  v_recent uuid[] := '{}';
  v_n int;
  v_skipped int := 0;
begin
  select * into cmp from public.campaigns c where c.id = p_campaign_id for update;
  if not found or cmp.status <> 'sending' then
    return 0;
  end if;
  select array_agg(r.user_id order by r.user_id) into v_batch
    from (select x.user_id from public.campaign_recipients(cmp.kind, cmp.segment) as x(user_id)
           where cmp.cursor_user_id is null or x.user_id > cmp.cursor_user_id
           order by x.user_id limit v_limit) r;
  if v_batch is null then
    update public.campaigns set status = 'sent', sent_at = now() where id = cmp.id;
    return 0;
  end if;
  if cmp.kind = 'promotion' then
    -- I1: un solo accodamento di promozioni alla volta (send_campaign e i lotti del cron): il
    -- conteggio dei già raggiunti vede le righe delle altre promozioni appena confermate.
    perform pg_advisory_xact_lock(hashtext('campaign_promotion_enqueue'));
    select coalesce(array_agg(u), '{}') into v_recent
      from unnest(v_batch) u
     where exists (select 1 from public.notifications_outbox q
                    where q.kind = 'campaign_promotion' and q.user_id = u
                      and q.created_at > now() - interval '24 hours'
                      and q.payload ->> 'campaign_id' is distinct from cmp.id::text);
    if not cmp.force_send then
      v_skipped := cardinality(v_recent);
    end if;
  end if;
  insert into public.notifications_outbox (user_id, app, kind, payload)
  select u, 'customer', 'campaign_' || cmp.kind,
         jsonb_build_object('campaign_id', cmp.id, 'title', cmp.title, 'body', cmp.body, 'image_url', cmp.image_url, 'deep_link', cmp.deep_link)
    from unnest(v_batch) u
   where cmp.force_send or not (u = any (v_recent));
  get diagnostics v_n = row_count;
  update public.campaigns
     set cursor_user_id = v_batch[cardinality(v_batch)],
         recipients_count = recipients_count + v_n,
         skipped_recent = skipped_recent + v_skipped,
         limit_overridden = limit_overridden or (cmp.force_send and cardinality(v_recent) > 0),
         status = case when cardinality(v_batch) < v_limit then 'sent' else status end,
         sent_at = case when cardinality(v_batch) < v_limit then now() else sent_at end
   where id = cmp.id;
  return v_n;
end $$;
revoke all on function public.enqueue_campaign_batch(uuid, int) from public, anon, authenticated, service_role;

-- Cron (job campaign-batches, 0016): avvia le campagne programmate scadute (in ordine di orario)
-- e accoda un lotto per ogni campagna in invio. SKIP LOCKED: due esecuzioni concorrenti non
-- prendono la stessa campagna. Restituisce le righe accodate. Interna.
-- M5: all'orario l'immagine si ricontrolla (l'impostazione può essere cambiata): se non è più
-- valida la programmata viene annullata (WARNING), come send_campaign la respingerebbe.
-- M4: ogni campagna è in un blocco d'eccezione: un errore (per esempio un utente cancellato fra
-- la lettura e l'inserimento) annulla solo il lavoro di QUELLA campagna, che resta com'era
-- (programmata o in invio) e si ritenta al giro dopo; le altre proseguono. WARNING con il motivo.
create function public.run_campaign_batches(p_limit int default 500) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v record;
  v_total int := 0;
begin
  for v in
    select c.id, c.image_url from public.campaigns c
     where c.status = 'scheduled' and c.scheduled_at <= now()
     order by c.scheduled_at, c.id
     for update skip locked
  loop
    begin
      if v.image_url is not null and not public.campaign_image_url_ok(v.image_url) then
        update public.campaigns set status = 'cancelled' where id = v.id;
        raise warning 'run_campaign_batches: campagna % annullata, immagine non più valida (invalid_image_url)', v.id;
        continue;
      end if;
      update public.campaigns set status = 'sending', send_started_at = now() where id = v.id;
      v_total := v_total + public.enqueue_campaign_batch(v.id, p_limit);
    exception when others then
      raise warning 'run_campaign_batches: avvio della campagna % non riuscito (SQLSTATE %: %), si ritenta al prossimo giro', v.id, sqlstate, sqlerrm;
    end;
  end loop;
  for v in
    select c.id from public.campaigns c
     where c.status = 'sending'
     order by c.send_started_at, c.id
     for update skip locked
  loop
    begin
      v_total := v_total + public.enqueue_campaign_batch(v.id, p_limit);
    exception when others then
      raise warning 'run_campaign_batches: lotto della campagna % non accodato (SQLSTATE %: %), si ritenta al prossimo giro', v.id, sqlstate, sqlerrm;
    end;
  end loop;
  return v_total;
end $$;
revoke all on function public.run_campaign_batches(int) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- RPC admin
-- Errori: not_authenticated -> forbidden (non admin) -> campaign_not_found -> invalid_status.
-- ---------------------------------------------------------------------------
create function public.preview_campaign(p_campaign_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  cmp public.campaigns%rowtype;
begin
  if auth.uid() is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  if not public.is_admin() then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  select * into cmp from public.campaigns c where c.id = p_campaign_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'campaign_not_found';
  end if;
  return public.campaign_audience(cmp);
end $$;
revoke all on function public.preview_campaign(uuid) from public, anon, authenticated, service_role;
grant execute on function public.preview_campaign(uuid) to authenticated;

-- Invia una bozza. scheduled_at nel futuro -> 'scheduled' (il limite si valuta all'orario
-- d'invio, vedi enqueue_campaign_batch; p_force vale allora come conferma anticipata). Altrimenti:
-- PROMOZIONE con destinatari già raggiunti da una promozione nelle ultime 24 ore e p_force non
-- vero -> frequency_limit_exceeded (DETAIL = {"recipients":N,"already_received_24h":M}, nulla
-- cambia); con p_force procede e registra limit_overridden. Gli avvisi non hanno limite. Accoda il
-- primo lotto (500) nella stessa transazione; il resto lo accoda il cron.
-- Risultato: {status, recipients, already_received_24h, enqueued, limit_overridden} oppure
-- {status:'scheduled', scheduled_at}.
create function public.send_campaign(p_campaign_id uuid, p_force boolean default false) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  cmp public.campaigns%rowtype;
  v_force boolean := coalesce(p_force, false);
  v_aud jsonb;
  v_already int;
  v_n int;
begin
  if auth.uid() is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  if not public.is_admin() then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  select * into cmp from public.campaigns c where c.id = p_campaign_id for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'campaign_not_found';
  end if;
  if cmp.status <> 'draft' then
    raise exception using errcode = 'P0001', message = 'invalid_status';
  end if;
  if cmp.image_url is not null and not public.campaign_image_url_ok(cmp.image_url) then
    raise exception using errcode = 'P0001', message = 'invalid_image_url';
  end if;
  if cmp.scheduled_at is not null and cmp.scheduled_at > now() then
    update public.campaigns set status = 'scheduled', force_send = v_force where id = cmp.id;
    return jsonb_build_object('status', 'scheduled', 'scheduled_at', cmp.scheduled_at);
  end if;
  if cmp.kind = 'promotion' then
    -- I1: serializza le promozioni prima del conteggio dei già raggiunti (vedi enqueue_campaign_batch)
    perform pg_advisory_xact_lock(hashtext('campaign_promotion_enqueue'));
  end if;
  v_aud := public.campaign_audience(cmp);
  v_already := (v_aud ->> 'already_received_24h')::int;
  if cmp.kind = 'promotion' and v_already > 0 and not v_force then
    raise exception using errcode = 'P0001', message = 'frequency_limit_exceeded', detail = v_aud::text,
      hint = 'send_campaign(id, true) per inviare comunque';
  end if;
  update public.campaigns
     set status = 'sending', send_started_at = now(), force_send = v_force,
         limit_overridden = (cmp.kind = 'promotion' and v_force and v_already > 0)
   where id = cmp.id;
  v_n := public.enqueue_campaign_batch(cmp.id, 500);
  select * into cmp from public.campaigns x where x.id = p_campaign_id;
  return v_aud || jsonb_build_object('status', cmp.status, 'enqueued', v_n, 'limit_overridden', cmp.limit_overridden);
end $$;
revoke all on function public.send_campaign(uuid, boolean) from public, anon, authenticated, service_role;
grant execute on function public.send_campaign(uuid, boolean) to authenticated;

-- Annulla una bozza, una programmata o un invio in corso (i lotti successivi non partono; le
-- righe già accodate restano in coda e vengono consegnate).
create function public.cancel_campaign(p_campaign_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  cmp public.campaigns%rowtype;
begin
  if auth.uid() is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  if not public.is_admin() then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  select * into cmp from public.campaigns c where c.id = p_campaign_id for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'campaign_not_found';
  end if;
  if cmp.status not in ('draft', 'scheduled', 'sending') then
    raise exception using errcode = 'P0001', message = 'invalid_status';
  end if;
  update public.campaigns set status = 'cancelled' where id = cmp.id;
end $$;
revoke all on function public.cancel_campaign(uuid) from public, anon, authenticated, service_role;
grant execute on function public.cancel_campaign(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Bucket Storage promo-images: pubblico in lettura (URL pubblico), caricamento/modifica/
-- cancellazione/elenco solo admin; 2 MB, jpeg/png/webp (se la versione di storage ha quelle
-- colonne). PROTETTO: senza lo schema storage (Postgres locale) non fa nulla. Idempotente; chiamate
-- dinamiche così la funzione si crea anche senza lo schema. Interna (migrazione o SQL editor).
-- ---------------------------------------------------------------------------
create function public.setup_promo_images_storage() returns text
language plpgsql security definer set search_path = '' as $$
begin
  if to_regclass('storage.buckets') is null or to_regclass('storage.objects') is null then
    return 'storage non disponibile: nessun bucket';
  end if;
  execute $q$insert into storage.buckets (id, name, public) values ('promo-images', 'promo-images', true)
             on conflict (id) do update set public = true$q$;
  if exists (select 1 from pg_catalog.pg_attribute where attrelid = 'storage.buckets'::regclass and attname = 'file_size_limit' and not attisdropped) then
    execute $q$update storage.buckets set file_size_limit = 2097152 where id = 'promo-images'$q$;
  end if;
  if exists (select 1 from pg_catalog.pg_attribute where attrelid = 'storage.buckets'::regclass and attname = 'allowed_mime_types' and not attisdropped) then
    execute $q$update storage.buckets set allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp'] where id = 'promo-images'$q$;
  end if;
  execute 'drop policy if exists promo_images_admin_select on storage.objects';
  execute 'drop policy if exists promo_images_admin_insert on storage.objects';
  execute 'drop policy if exists promo_images_admin_update on storage.objects';
  execute 'drop policy if exists promo_images_admin_delete on storage.objects';
  execute $q$create policy promo_images_admin_select on storage.objects for select to authenticated
             using (bucket_id = 'promo-images' and public.is_admin())$q$;
  execute $q$create policy promo_images_admin_insert on storage.objects for insert to authenticated
             with check (bucket_id = 'promo-images' and public.is_admin())$q$;
  execute $q$create policy promo_images_admin_update on storage.objects for update to authenticated
             using (bucket_id = 'promo-images' and public.is_admin()) with check (bucket_id = 'promo-images' and public.is_admin())$q$;
  execute $q$create policy promo_images_admin_delete on storage.objects for delete to authenticated
             using (bucket_id = 'promo-images' and public.is_admin())$q$;
  return 'bucket promo-images pronto';
end $$;
revoke all on function public.setup_promo_images_storage() from public, anon, authenticated, service_role;
select public.setup_promo_images_storage();
