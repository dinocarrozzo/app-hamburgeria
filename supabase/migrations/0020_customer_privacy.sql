-- 0020 consenso marketing con la versione mostrata dall'app, esportazione dei dati ed eliminazione
-- dell'account (Fase 2, Blocco A; piano D8, D10; decisions §20).
--
-- Regole comuni (decisions.md §1): security definer con search_path vuoto, nomi qualificati,
-- errori P0001 con il codice nudo; EXECUTE revocato a PUBLIC, anon, authenticated, service_role e
-- concesso solo ad authenticated.

-- ---------------------------------------------------------------------------
-- Consenso marketing di un dispositivo dell'app clienti, con la versione dell'informativa che il
-- cliente ha davvero visto. Errori (in quest'ordine): not_authenticated; invalid_request
-- (p_granted null; p_policy_version null, vuota, oltre 100 caratteri o con caratteri fuori da
-- [A-Za-z0-9._-]); invalid_policy_version (p_granted true e versione diversa da quella in vigore,
-- app_setting('marketing_policy_version'), o nessuna versione configurata: fail-closed);
-- token_not_found (nessuna riga del chiamante con quel token e app 'customer').
-- Versioni ammesse: per CONCEDERE solo quella in vigore (scelta più semplice, decisions §20.1: un
-- elenco di versioni pubbliche non serve finché l'app scarica il testo corrente; se la versione
-- cambia mentre l'app è aperta, l'app riceve invalid_policy_version, ricarica l'informativa e la
-- ripropone). Il RITIRO è sempre ammesso con qualsiasi versione ben formata (quella mostrata).
-- È l'UNICA via per concedere il consenso: register_push_token rifiuta true e il client non ha
-- più INSERT/UPDATE sulla colonna marketing_consent (sotto).
-- La riga del token si blocca (FOR UPDATE: un register_push_token concorrente che sposta il token
-- non fa sparire l'aggiornamento in silenzio), poi la versione passa al trigger
-- log_marketing_consent con un'impostazione LOCALE della transazione, azzerata subito dopo
-- l'aggiornamento: un altro cambio nella stessa transazione usa di nuovo il ripiego.
-- Stesso valore -> nessuna riga di registro (il trigger registra solo i cambi).
-- ---------------------------------------------------------------------------
create function public.set_marketing_consent(p_token text, p_granted boolean, p_policy_version text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  if p_granted is null or p_policy_version is null or p_policy_version !~ '^[A-Za-z0-9._-]{1,100}$' then
    raise exception using errcode = 'P0001', message = 'invalid_request';
  end if;
  if p_granted and p_policy_version is distinct from public.app_setting('marketing_policy_version') then
    raise exception using errcode = 'P0001', message = 'invalid_policy_version',
      hint = 'si concede solo con la versione dell''informativa in vigore';
  end if;
  perform 1 from public.push_tokens t
   where t.token = p_token and t.user_id = v_uid and t.app = 'customer'
     for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'token_not_found';
  end if;
  perform set_config('hamburgeria.consent_policy_version', p_policy_version, true);
  update public.push_tokens t set marketing_consent = p_granted
   where t.token = p_token and t.user_id = v_uid and t.app = 'customer';
  perform set_config('hamburgeria.consent_policy_version', '', true);
end $$;
revoke all on function public.set_marketing_consent(text, boolean, text) from public, anon, authenticated, service_role;
grant execute on function public.set_marketing_consent(text, boolean, text) to authenticated;

-- ---------------------------------------------------------------------------
-- Le altre vie per CONCEDERE il consenso si chiudono (il ritiro resta possibile ovunque):
--   - colonne di push_tokens per il client: INSERT solo (user_id, token, platform, app), quindi
--     marketing_consent prende il default false; UPDATE solo (token). Prima (0006) INSERT su tutta
--     la tabella e UPDATE (token, marketing_consent). La policy RLS resta quella di 0006.
--   - register_push_token (stessa firma, attributi e privilegi di 0006; corpo copiato cambiando
--     SOLO il consenso): p_marketing_consent true -> invalid_request (subito dopo
--     not_authenticated); null e false come prima (null: resta il valore se il proprietario non
--     cambia, altrimenti false; false: ritiro). Le app staff/admin passano sempre null.
-- ---------------------------------------------------------------------------
revoke insert, update on public.push_tokens from authenticated;
grant insert (user_id, token, platform, app) on public.push_tokens to authenticated;
grant update (token) on public.push_tokens to authenticated;

create or replace function public.register_push_token(p_token text, p_platform text, p_app text, p_marketing_consent boolean default null)
returns void language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception using errcode = 'P0001', message = 'not_authenticated'; end if;
  if p_marketing_consent then
    raise exception using errcode = 'P0001', message = 'invalid_request',
      hint = 'il consenso si concede solo con set_marketing_consent; qui solo null o false'; end if;
  if p_token is null or char_length(p_token) not between 1 and 4096 or p_token ~ '^\s*$' then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'token di 1..4096 caratteri, non vuoto'; end if;
  if p_platform is null or p_platform not in ('ios', 'android', 'web') then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'platform: ios, android o web'; end if;
  if p_app is null or p_app not in ('customer', 'staff', 'rider') then
    raise exception using errcode = 'P0001', message = 'invalid_request', hint = 'app: customer, staff o rider'; end if;
  if not public.can_register_push_app(p_app) then raise exception using errcode = 'P0001', message = 'forbidden'; end if;
  insert into public.push_tokens (user_id, token, platform, app, marketing_consent)
  values (v_uid, p_token, p_platform, p_app, false)
  on conflict (token) do update
    set user_id = excluded.user_id, platform = excluded.platform,
        marketing_consent = case when p_marketing_consent is not null then p_marketing_consent
          when public.push_tokens.user_id = excluded.user_id then public.push_tokens.marketing_consent else false end
    where public.push_tokens.app = excluded.app;
  if not found then raise exception using errcode = 'P0001', message = 'forbidden', hint = 'token già registrato per un''altra app'; end if;
end $$;
revoke all on function public.register_push_token(text, text, text, boolean) from public, anon, authenticated, service_role;
grant execute on function public.register_push_token(text, text, text, boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- log_marketing_consent: stessa firma, attributi e privilegi di 0015/0018; corpo copiato da 0018
-- cambiando SOLO la versione: prima quella della transazione (set_marketing_consent), poi il
-- ripiego app_setting('marketing_policy_version') (ritiro da register_push_token, scritture del
-- superutente o di service_role).
-- ---------------------------------------------------------------------------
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
    values (new.user_id, new.marketing_consent,
            coalesce(left(nullif(btrim(current_setting('hamburgeria.consent_policy_version', true)), ''), 100),
                     left(public.app_setting('marketing_policy_version'), 100)),
            new.id);
  end if;
  return null;
end $$;

-- ---------------------------------------------------------------------------
-- Esportazione dei dati personali del chiamante (diritto di accesso, GDPR art. 15) raccolti
-- dall'app clienti. Aperta a ogni ruolo (uno staff o un rider può ordinare dall'app clienti), con
-- scope 'app_clienti': contiene ciò che l'utente ha fatto come cliente; i dati di lavoro del
-- personale (turni, eventi di consegna, notifiche staff/rider) restano fuori (decisions §20.1,
-- piano D10). Contenuto:
--   {generated_at, scope: 'app_clienti', profile: {full_name, phone, email, registered_at},
--    orders: [stesso formato di my_orders, tutti, dal più recente],
--    loyalty: {balance, movements: [{reason, delta, order_id, created_at}] dal più vecchio},
--    marketing_consent_log: [{granted, policy_version, created_at}] dal più vecchio,
--    devices: [{platform, app, marketing_consent, created_at}],
--    notifications: [{kind, created_at, sent_at, order_id, campaign_id, title}] dell'app clienti,
--      dalla più vecchia; title solo per le campagne (testo pubblico); niente corpo, immagine,
--      link, tentativi o errori}
-- Mai i token push (né i loro id), mai rider_id, mai colonne interne. registered_at =
-- auth.users.created_at, null se non leggibile (lettura dinamica protetta).
-- Errori: not_authenticated (anche senza profilo: account cancellato con una sessione ancora
-- valida).
-- ---------------------------------------------------------------------------
create function public.export_my_data() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_registered timestamptz;
begin
  if v_uid is null or not exists (select 1 from public.profiles p where p.id = v_uid) then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  begin
    execute 'select u.created_at from auth.users u where u.id = $1' into v_registered using v_uid;
  exception when others then
    v_registered := null;
  end;
  return jsonb_build_object(
    'generated_at', now(),
    'scope', 'app_clienti',
    'profile', (select jsonb_build_object('full_name', p.full_name, 'phone', p.phone, 'email', p.email,
                                          'registered_at', v_registered)
                  from public.profiles p where p.id = v_uid),
    'orders', coalesce((select jsonb_agg(to_jsonb(c) order by c.created_at desc, c.id desc)
                          from public.customer_orders(v_uid, null, null, null, null) c), '[]'::jsonb),
    'loyalty', jsonb_build_object(
      'balance', (select coalesce(sum(l.delta), 0) from public.loyalty_ledger l where l.user_id = v_uid),
      'movements', coalesce((select jsonb_agg(jsonb_build_object('reason', l.reason, 'delta', l.delta, 'order_id', l.order_id,
                                                                 'created_at', l.created_at) order by l.created_at, l.id)
                               from public.loyalty_ledger l where l.user_id = v_uid), '[]'::jsonb)),
    'marketing_consent_log', coalesce((select jsonb_agg(jsonb_build_object('granted', c.granted, 'policy_version', c.policy_version,
                                                                           'created_at', c.created_at) order by c.created_at, c.id)
                                         from public.consent_log c where c.user_id = v_uid), '[]'::jsonb),
    'devices', coalesce((select jsonb_agg(jsonb_build_object('platform', t.platform, 'app', t.app,
                                                             'marketing_consent', t.marketing_consent, 'created_at', t.created_at)
                                          order by t.created_at, t.id)
                           from public.push_tokens t where t.user_id = v_uid), '[]'::jsonb),
    'notifications', coalesce((select jsonb_agg(jsonb_build_object('kind', n.kind, 'created_at', n.created_at, 'sent_at', n.sent_at,
                                                                   'order_id', n.payload ->> 'order_id',
                                                                   'campaign_id', n.payload ->> 'campaign_id',
                                                                   'title', case when n.kind like 'campaign\_%' then n.payload ->> 'title' end)
                                                order by n.created_at, n.id)
                                 from public.notifications_outbox n where n.user_id = v_uid and n.app = 'customer'), '[]'::jsonb));
end $$;
revoke all on function public.export_my_data() from public, anon, authenticated, service_role;
grant execute on function public.export_my_data() to authenticated;

-- ---------------------------------------------------------------------------
-- Eliminazione dell'account del chiamante (solo clienti), in una transazione:
--   1. not_authenticated;
--   2. blocco FOR UPDATE della riga del profilo (lo stesso di place_order passo 4: un ordine
--      concorrente o attende questa funzione, e poi non trova più il profilo -> not_authenticated,
--      o la fa attendere, e allora questa vede il nuovo ordine aperto); profilo assente ->
--      not_authenticated;
--   3. ruolo diverso da 'customer' -> forbidden (staff, admin e rider li gestisce l'admin);
--   4. un ordine del chiamante in uno stato aperto (tutto tranne completato e annullato: un
--      eventuale stato nuovo conta come aperto) -> open_orders;
--   5. anonymize_customer_orders (sotto, ripetibile);
--   6. delete da auth.users -> cascate esistenti: profiles, push_tokens, loyalty_ledger,
--      consent_log, notifications_outbox; orders.user_id diventa null. Un errore di privilegio
--      (42501: su Supabase ospitato il proprietario delle funzioni potrebbe non avere DELETE su
--      auth.users) diventa account_deletion_unavailable e annulla TUTTA la chiamata (nessuna
--      anonimizzazione a metà); altri errori passano così come sono.
-- Verifica nella checklist di staging (README). Ripiego progettato nel piano (A2) se in staging
-- esce account_deletion_unavailable: Edge Function delete-account che chiama la stessa
-- anonimizzazione (ripetibile: rieseguirla dopo un tentativo fallito non cambia nulla) e poi
-- auth.admin.deleteUser.
-- Il registro dei consensi si cancella in cascata con l'account: scelta attuale (minimizzazione).
-- Alternativa DA CONFERMARE con il titolare, non implementata: tenere una sola riga anonima di
-- prova (senza user_id) per dimostrare il consenso in caso di contestazione (decisions §20.1).
-- ---------------------------------------------------------------------------
-- Anonimizzazione degli ordini di un utente (interna: nessun EXECUTE ai ruoli dei client; la
-- chiama delete_my_account, in futuro l'eventuale Edge Function del ripiego con service_role da
-- concedere allora). Nome, email, indirizzo, note indirizzo, nota e coordinate a null, telefono
-- '' (colonna not null). Restano importi, righe, sede, stato, orari e campi del rider (report di
-- turno e contabilità). Ripetibile: una seconda esecuzione non cambia nulla.
create function public.anonymize_customer_orders(p_uid uuid) returns void
language sql set search_path = '' as $$
  update public.orders o
     set customer_name = null, phone = '', email = null, address = null, address_notes = null, note = null,
         dest_lat = null, dest_lng = null
   where o.user_id = p_uid;
$$;
revoke all on function public.anonymize_customer_orders(uuid) from public, anon, authenticated, service_role;

create function public.delete_my_account() returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  select p.role into v_role from public.profiles p
   where p.id = v_uid
     for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  if v_role <> 'customer' then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  if exists (select 1 from public.orders o
              where o.user_id = v_uid
                and o.status not in ('completato', 'annullato')) then
    raise exception using errcode = 'P0001', message = 'open_orders';
  end if;
  perform public.anonymize_customer_orders(v_uid);
  begin
    delete from auth.users u where u.id = v_uid;
  exception when insufficient_privilege then
    raise exception using errcode = 'P0001', message = 'account_deletion_unavailable',
      hint = 'eliminazione non disponibile ora: riprova più tardi o contatta il locale';
  end;
end $$;
revoke all on function public.delete_my_account() from public, anon, authenticated, service_role;
grant execute on function public.delete_my_account() to authenticated;
