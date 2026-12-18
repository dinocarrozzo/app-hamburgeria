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
-- [A-Za-z0-9._-]); token_not_found (nessuna riga del chiamante con quel token e app 'customer').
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
-- log_marketing_consent: stessa firma, attributi e privilegi di 0015/0018; corpo copiato da 0018
-- cambiando SOLO la versione: prima quella della transazione (set_marketing_consent), poi il
-- ripiego app_setting('marketing_policy_version') (register_push_token e scritture dirette).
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
-- Esportazione dei dati personali del chiamante (diritto di accesso, GDPR art. 15). Ogni ruolo
-- può esportare i propri dati. Contenuto:
--   {generated_at, profile: {full_name, phone, email, registered_at} | null,
--    orders: [stesso formato di my_orders, tutti, dal più recente],
--    loyalty: {balance, movements: [{reason, delta, order_id, created_at}] dal più vecchio},
--    marketing_consent_log: [{granted, policy_version, created_at}] dal più vecchio,
--    devices: [{platform, app, marketing_consent, created_at}]}
-- Mai i token push (né i loro id), mai rider_id, mai colonne interne. registered_at =
-- auth.users.created_at, null se non leggibile (lettura dinamica protetta).
-- Errori: not_authenticated.
-- ---------------------------------------------------------------------------
create function public.export_my_data() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_registered timestamptz;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  begin
    execute 'select u.created_at from auth.users u where u.id = $1' into v_registered using v_uid;
  exception when others then
    v_registered := null;
  end;
  return jsonb_build_object(
    'generated_at', now(),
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
                           from public.push_tokens t where t.user_id = v_uid), '[]'::jsonb));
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
--   4. un ordine del chiamante in nuovo/accettato/in_preparazione/pronto/in_consegna -> open_orders;
--   5. anonimizzazione dei suoi ordini: nome, email, indirizzo, note indirizzo, nota e coordinate
--      a null, telefono '' (colonna not null). Restano importi, righe, sede, stato, orari e campi del
--      rider (report di turno e contabilità);
--   6. delete da auth.users -> cascate esistenti: profiles, push_tokens, loyalty_ledger,
--      consent_log, notifications_outbox; orders.user_id diventa null.
-- LIMITE NOTO: su Supabase ospitato il proprietario delle funzioni (postgres) potrebbe non avere
-- DELETE su auth.users: allora la chiamata fallisce per intero (nulla viene anonimizzato a metà).
-- Verifica nella checklist di staging (README); ripiego progettato nel piano (A2): RPC
-- anonymize_my_account + Edge Function delete-account con auth.admin.deleteUser.
-- ---------------------------------------------------------------------------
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
                and o.status in ('nuovo', 'accettato', 'in_preparazione', 'pronto', 'in_consegna')) then
    raise exception using errcode = 'P0001', message = 'open_orders';
  end if;
  update public.orders o
     set customer_name = null, phone = '', email = null, address = null, address_notes = null, note = null,
         dest_lat = null, dest_lng = null
   where o.user_id = v_uid;
  delete from auth.users u where u.id = v_uid;
end $$;
revoke all on function public.delete_my_account() from public, anon, authenticated, service_role;
grant execute on function public.delete_my_account() to authenticated;
