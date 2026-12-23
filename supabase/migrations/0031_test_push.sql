-- 0031 notifica di prova dell'app clienti (decisions §51): il cliente la invia SOLO a sé stesso
-- dalla schermata «Stato notifiche», per controllare tutta la catena (coda, send-push, FCM, telefono).
--
-- Nessun parametro: destinatario = auth.uid(), testo fisso in push_templates.ts (kind 'test_push').
-- Parte dopo 10 secondi, il tempo di uscire dall'app (con l'app aperta Android non mostra la
-- notifica nell'elenco): il trigger della coda sveglia send-push subito ma la riga non è ancora
-- prendibile, la prende il giro del cron (0023).
-- Limite: una ogni 60 secondi per utente; il blocco consultivo serializza due chiamate insieme.
-- Errori: not_authenticated; no_token (nessun telefono con app 'customer'); too_many_requests.
-- RILASCIO: prima send-push con il nuovo tipo, poi questa migrazione (altrimenti le righe si
-- chiudono come «unknown kind»).
create function public.send_test_push() returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('send_test_push:' || v_uid::text, 0));
  if not exists (select 1 from public.push_tokens t where t.user_id = v_uid and t.app = 'customer') then
    raise exception using errcode = 'P0001', message = 'no_token';
  end if;
  if exists (select 1 from public.notifications_outbox q
              where q.user_id = v_uid and q.kind = 'test_push' and q.created_at > now() - interval '60 seconds') then
    raise exception using errcode = 'P0001', message = 'too_many_requests';
  end if;
  insert into public.notifications_outbox (user_id, app, kind, payload, next_attempt_at)
  values (v_uid, 'customer', 'test_push', '{}'::jsonb, now() + interval '10 seconds');
end $$;
revoke all on function public.send_test_push() from public, anon, authenticated, service_role;
grant execute on function public.send_test_push() to authenticated;
