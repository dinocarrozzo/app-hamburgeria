# Hamburgeria

App per una hamburgeria con più sedi (Lecce, Lequile). **Fase 1** (questo repository): backend
Supabase (menu, ordini, fedeltà, novità, notifiche push FCM) e **pannello di gestione Flutter** per
staff e admin (web; l'app Android per i tablet arriva con il Task 14). Le app per clienti e rider e le
promozioni sono Fase 2+ (vedi `docs/superpowers/specs/2026-10-20-hamburgeria-app-design.md`, §12).

Cosa fa oggi, in breve: i clienti (futura app) creano ordini con la funzione SQL `place_order`, che
ricalcola tutto sui prezzi del database; lo staff della sede vede gli ordini nel pannello, li accetta
indicando l'orario promesso e ne avanza lo stato; l'admin gestisce menu, fedeltà e novità; ogni nuovo
ordine mette in coda una notifica push per lo staff, che la Edge Function `send-push` consegna via FCM.

> Cosa **non** è stato verificato in questo ambiente di sviluppo: nessun Supabase reale, nessun Docker,
> nessun Firebase, nessuna build Android. Tutto ciò che dipende da questi pezzi si verifica su staging
> con la checklist in fondo (sezione 11).

## Struttura

```
supabase/
  config.toml        # configurazione Supabase (CLI 2.x)
  migrations/        # 0001 menu, 0002 profili/ruoli, 0003 ordini + place_order, 0004 workflow ordini
                     # + set_orders_enabled + realtime, 0005 fedeltà, 0006 novità e token push,
                     # 0007 coda notifiche, cron e funzioni del mittente, 0008 amministrazione menu
  seed.sql           # dati iniziali (sedi, menu, regola fedeltà, premio): idempotente
  tests/             # test pgTAP (support/bootstrap.sql = stub di Supabase, solo per i test)
  functions/         # Edge Function send-push (Deno) + _shared
apps/admin/          # pannello Flutter (web; Android nel Task 14)
scripts/             # setup-env.sh, test-db.sh, e2e-sql.sh, lib/pg-local.sh
docs/superpowers/    # specifiche, piano, progress.md e decisions.md (decisions.md è vincolante)
```

## Comandi di sviluppo

```
bash scripts/setup-env.sh          # installa Postgres 16, pgTAP, deno, supabase CLI, Flutter (idempotente)
bash scripts/test-db.sh            # test pgTAP su Postgres locale (opzionale: file specifici)
bash scripts/e2e-sql.sh            # scenario end-to-end SQL (seed + vere RPC), exit != 0 se qualcosa non torna
deno test supabase/functions       # test dell'Edge Function
deno check supabase/functions/send-push/index.ts && deno lint supabase/functions
cd apps/admin && flutter analyze && flutter test
cd apps/admin && flutter build web --release \
  --dart-define=SUPABASE_URL=https://<ref>.supabase.co --dart-define=SUPABASE_ANON_KEY=<anon-key>
```

Flutter vive in `/opt/flutter`: `export PATH="$PATH:/opt/flutter/bin"` (o riaprire la shell di login).
`flutter build web` scrive in `apps/admin/build/` (ignorata da git).

**Non lanciare insieme `test-db.sh` ed `e2e-sql.sh`**: usano lo stesso cluster locale.

## Ambiente locale (cosa è e cosa non è)

Senza Docker non esistono `supabase start` né `supabase test db`. `scripts/test-db.sh` e
`scripts/e2e-sql.sh` usano un cluster **Postgres 16** locale, fuori dal repository
(`/var/lib/hamburgeria-pgdata`, porta 54329, solo socket Unix; variabili `HAMBURGERIA_PGDATA`,
`HAMBURGERIA_PGPORT`, `PGBIN`). Ricreano ogni volta il database (`hamburgeria_test` / `hamburgeria_e2e`),
applicano `supabase/tests/support/bootstrap.sql` (ruoli `anon`/`authenticated`/`service_role`, schema
`auth` simulato, `auth.uid()` dai GUC `request.jwt.claim.*`; **non è una migrazione e non va mai
applicato a Supabase**), le migrazioni e (e2e) il seed. Il **cluster resta in esecuzione** tra un
lancio e l'altro.

- **Versione di Postgres.** Localmente è la 16, mentre `supabase/config.toml` dichiara
  `major_version = 17` (valore predefinito del CLI). Il campo conta solo per i comandi locali del
  CLI (`supabase start`, `db diff`, `db reset`) e deve coincidere con il database remoto: al deploy
  controllare con `show server_version;` nello SQL editor del progetto e, se è diversa da 17,
  **correggere `major_version`** (es. `15`). Le migrazioni sono SQL standard ma non sono mai
  state eseguite su una 17: lo verifica la checklist.
- **`pg_cron` e `pg_net` non esistono in locale.** I blocchi che li usano sono protetti da
  `pg_available_extensions` e non fanno nulla senza: i job e l'invio HTTP non sono mai stati provati qui.
- **Fuso orario dei dispositivi.** Il database ragiona in `Europe/Rome`; il pannello usa l'ora
  locale del dispositivo per orari ed etichette: **i tablet dello staff devono essere impostati su
  `Europe/Rome`**. I test Flutter girano in qualunque fuso.

## Segreti

Mai nel repository: `FIREBASE_SERVICE_ACCOUNT`, `WEBHOOK_SECRET`, la service role key, la chiave del
service account Firebase (`service-account*.json` è nel `.gitignore`). Vivono solo come secrets di
Supabase e come impostazioni del database. Nel pannello web va **solo** la chiave anon.

## Notifiche push (FCM): come funzionano

1. `place_order` crea l'ordine; a fine transazione un trigger accoda in `notifications_outbox` un
   messaggio `new_order` per ogni admin e per ogni staff della sede che abbia almeno un token
   `app = 'staff'` (payload senza dati personali: sede, tipo, numero di voci, orario, totale).
2. Il database sveglia `send-push` con una POST via `pg_net` (trigger sull'inserimento in coda e job
   `push-outbox-drain` ogni minuto per i ritenti). Il job `enqueue-unseen-order-reminders` (ogni
   minuto) accoda `order_unseen` per gli ordini `nuovo` non visti da più della soglia, solo a sede aperta.
3. `send-push` prende i messaggi con `claim_outbox_batch`, compone il testo italiano
   (`supabase/functions/_shared/push_templates.ts`), li invia con FCM HTTP v1, cancella i token non
   validi e chiude ogni messaggio con `finish_outbox` (ritenti con backoff, abbandono dopo 5 tentativi).
   Gli avvisi per lo staff (`new_order`, `order_unseen`) non si inviano se l'ordine non è più `nuovo`
   né se la riga ha più di 10 minuti (chiusa come "saltata"). **Interruttore di sicurezza:** i token
   non validi si cancellano a fine lotto, ma se in un lotto almeno 4 token sono stati tentati e più
   della metà risulta non valida, non si cancella nulla, i messaggi si ritentano dopo 300 s e la
   risposta riporta `circuitOpen: true` (tipico di un progetto Firebase sbagliato); siccome la risposta
   chiamata da `pg_net` non la legge nessuno, la funzione scrive anche un `console.warn` (solo
   conteggi, mai token) visibile nei log della funzione (*Edge Functions → send-push → Logs*).
   **I lotti con meno di 4 token tentati non sono protetti dall'interruttore**: lì i token non validi si
   cancellano sempre (si ri-registrano al successivo avvio dell'app). `SENDER_ID_MISMATCH`
   non cancella mai i token.
4. **Autenticazione della funzione:** non usa JWT (`verify_jwt = false` è fissato in
   `supabase/config.toml`, sezione `[functions.send-push]`, perché il database non ha un JWT da
   mandare). Accetta solo `POST` (altrimenti 405) con l'header `x-webhook-secret` uguale al secret
   `WEBHOOK_SECRET` (confronto a tempo costante); **header sbagliato, mancante o secret non impostato =
   sempre 401**. Se `FIREBASE_SERVICE_ACCOUNT` manca o non è un JSON valido risponde 500
   `server_misconfigured`. Il corpo della richiesta non viene letto. Chi conosce `WEBHOOK_SECRET` può
   solo far svuotare la coda: non può leggere né scrivere dati.

---

# Guida alla pubblicazione (deploy)

Tempo indicativo: mezza giornata. Ordine consigliato: 1 → 11. Tutto ciò che segue è **da provare prima
su un progetto di staging** (creane uno separato, uguale al definitivo) e solo dopo la checklist
(sezione 11) sul progetto vero.

## 1. Progetto Supabase in regione UE

Dashboard Supabase → *New project* → regione **UE** (es. *West EU (Ireland)* o *Central EU
(Frankfurt)*), password del database forte (conservala: serve a `supabase db push`). Annota:

- *Project ref* (l'identificativo nell'URL) e *Project URL* `https://<ref>.supabase.co`;
- chiave **anon/public** (*Settings → API*): è l'unica che va nel pannello web. La **service role
  key non va mai in un'app client né nel repository**.

Strumenti sul proprio computer: Node, `npm i -g supabase@2` (la 3.x scrive `config.jsonc` al posto di
`config.toml`), `supabase login`.

## 2. Estensioni, migrazioni e seed

**Prima** di caricare le migrazioni, dalla Dashboard → *Database → Extensions* attiva **`pg_cron`** e
**`pg_net`**. La migrazione `0007_push.sql` pianifica i job solo se `pg_cron` è già disponibile in quel
momento (se te ne accorgi dopo: `select public.schedule_push_jobs();` dallo SQL editor, vedi punto 5).

```
supabase link --project-ref <ref>
supabase db push            # chiede la password del database; applica 0001…0008 in ordine
```

Poi il **seed, una volta sola**, dallo SQL editor della Dashboard (incolla il contenuto di
`supabase/seed.sql` ed esegui). È idempotente (rieseguirlo non duplica nulla), ma **non usare mai
`supabase db reset` su un progetto con dati veri: cancella tutto**. Il seed crea Lecce (ordini non
supportati), Lequile (ordini attivi, consegna 2,00 €, preavviso 30 minuti), categorie, quattro prodotti
di esempio, la regola fedeltà 1 punto/euro e il premio «Bibita in omaggio» (100 punti). Non crea utenti.
Prezzi e prodotti sono segnaposto: si cambiano dal pannello (admin → Menu).

## 3. Secrets della funzione

```
supabase secrets set FIREBASE_SERVICE_ACCOUNT="$(cat service-account.json)"   # JSON del punto 6
supabase secrets set WEBHOOK_SECRET="<stringa-casuale-lunga>"                  # es. `openssl rand -hex 32`
```

`SUPABASE_URL` e `SUPABASE_SERVICE_ROLE_KEY` sono già forniti da Supabase alle Edge Function. Tieni
`WEBHOOK_SECRET` a portata di mano: lo stesso valore va nel punto 5.

## 4. Deploy di `send-push`

```
supabase functions deploy send-push
```

`verify_jwt = false` è fissato in `supabase/config.toml` e il CLI lo applica al deploy (aggiungere
`--no-verify-jwt` è ridondante ma innocuo). Dopo il deploy la funzione risponde 401 a qualunque
chiamata senza `x-webhook-secret` corretto (vedi checklist).

## 5. Impostazioni del database e job

Il database legge l'URL delle funzioni e il segreto da impostazioni (`app.settings.*`). Dallo SQL editor:

```sql
alter database postgres set "app.settings.functions_url" = 'https://<ref>.supabase.co/functions/v1';
alter database postgres set "app.settings.webhook_secret" = '<stesso valore di WEBHOOK_SECRET>';
alter database postgres set "app.settings.unseen_reminder_minutes" = '5';   -- facoltativa: 1..1440, predefinita 5
select public.schedule_push_jobs();
```

- Le impostazioni si leggono a ogni esecuzione dei job e valgono per le **nuove connessioni**: i job
  di `pg_cron` aprono una connessione a ogni giro, mentre il trigger che sveglia `send-push` dopo un
  ordine gira nella connessione di chi lo crea (pool di PostgREST), che può usare i valori vecchi finché
  non viene riciclata; il job del minuto recupera comunque. `schedule_push_jobs()` serve la prima volta e **dopo aver attivato `pg_cron`/`pg_net` in un
  secondo momento**; è idempotente (ripianifica i quattro job `enqueue-unseen-order-reminders`,
  `push-outbox-drain`, `cron-run-details-cleanup`, `push-outbox-cleanup`) e restituisce `job pianificati: 4`.
- Senza `functions_url` o `webhook_secret` non succede nulla e non c'è alcun errore: le notifiche
  restano in coda finché non li imposti.
- **Se `alter database` non è consentito** (progetti recenti: *permission denied to set parameter*)
  usa **Supabase Vault**, che salva i valori cifrati, e ridefinisci la funzione interna che li legge
  (stessa firma, attributi e permessi restano):

```sql
select vault.create_secret('<stesso valore di WEBHOOK_SECRET>', 'webhook_secret');
select vault.create_secret('https://<ref>.supabase.co/functions/v1', 'functions_url');

create or replace function public.request_push_drain(p_reason text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_url text := nullif(btrim((select s.decrypted_secret from vault.decrypted_secrets s where s.name = 'functions_url')), '');
  v_secret text := nullif(btrim((select s.decrypted_secret from vault.decrypted_secrets s where s.name = 'webhook_secret')), '');
begin
  if v_url is null or v_secret is null then return false; end if;
  if to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is null then return false; end if;
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := $4)'
    using rtrim(v_url, '/') || '/send-push',
          jsonb_build_object('reason', p_reason),
          jsonb_build_object('Content-Type', 'application/json', 'x-webhook-secret', v_secret),
          5000;
  return true;
end $$;

-- soglia dei rinvii senza impostazioni del database (esempio: 5 minuti)
create or replace function public.unseen_reminder_minutes() returns int
language sql stable security definer set search_path = '' as $$ select 5 $$;
```

  La variante Vault compila (provata su uno schema `vault` simulato) ma non è mai stata eseguita su
  Supabase: verificala su staging.

## 6. Firebase (gratuito)

1. <https://console.firebase.google.com> → *Add project* (Google Analytics non serve).
2. *Add app → Android*: il **package name** deve coincidere con l'`applicationId` dell'app Android che
   creerà il Task 14 (decidilo lì e usa lo stesso valore qui). Scarica **`google-services.json`**: serve
   al Task 14. **Scelta:** `google-services.json` contiene solo la configurazione pubblica del client
   (non è un segreto) ed è necessario per compilare l'app Android: il Task 14 lo metterà in
   `apps/admin/android/app/` **e lo committerà** (così la build è riproducibile), quindi non è nel
   `.gitignore`. Finché il Task 14 non esiste non va aggiunto alcun file reale; `service-account*.json`
   resta invece ignorato.
3. *Project settings → Service accounts → Generate new private key*: il JSON scaricato è
   `service-account.json` del punto 3. **È un segreto**: non committarlo, non incollarlo in chat.
4. Nessuna chiave APNs: iOS non è in programma (il dispositivo dello staff è un tablet Android).

## 7. Realtime

La migrazione `0004` aggiunge `public.orders` alla pubblicazione `supabase_realtime` in modo idempotente
(se la pubblicazione fosse `FOR ALL TABLES` non fa nulla). Verifica nella Dashboard (*Database →
Publications → supabase_realtime*: `orders` deve avere il segno di spunta) oppure:

```sql
select schemaname, tablename from pg_publication_tables where pubname = 'supabase_realtime';
```

Se `orders` manca, `select public.add_orders_to_realtime_publication();` (con ruolo postgres). Il
pannello ha comunque un polling di riserva ogni 30 secondi.

## 8. Utenti staff e admin

Nessuno diventa staff o admin dall'app. Dashboard → *Authentication → Users → Add user → Create new
user* (email e password; spunta *Auto Confirm User*). Il trigger `handle_new_user` crea il profilo
come `customer`. Poi, dallo **SQL editor** (gira come ruolo `postgres`, equivalente al service role: i
client non possono cambiare il proprio ruolo):

```sql
-- l'admin (vede tutto, gestisce menu, fedeltà e novità)
update public.profiles set role = 'admin' where email = 'titolare@esempio.it';

-- staff della sede di Lequile: servono ruolo E sede (un CHECK rifiuta staff senza sede)
update public.profiles
   set role = 'staff', location_id = (select id from public.locations where name = 'Lequile')
 where email = 'staff.lequile@esempio.it';

select email, role, location_id from public.profiles where role <> 'customer';   -- controllo
```

Cambiando ruolo a qualcuno, i suoi token push `staff` vengono cancellati automaticamente.

## 9. Pannello web: build e hosting

```
cd apps/admin
flutter build web --release \
  --dart-define=SUPABASE_URL=https://<ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<chiave-anon>
```

**Solo la chiave anon**, mai la service role key (il pannello è codice pubblico: chiunque può leggerla).
Senza i due `--dart-define` il pannello mostra una pagina di errore di configurazione in italiano.
Pubblica il contenuto di `apps/admin/build/web/` su un hosting statico **HTTPS** (Netlify, Cloudflare
Pages, Firebase Hosting, un nginx…) con **fallback a `index.html`** per i percorsi sconosciuti.
Registra l'indirizzo del pannello in Supabase (*Authentication → URL Configuration*: Site URL e
Redirect URLs). Le registrazioni libere (`enable_signup`) creano solo clienti, che il pannello respinge
con «Accesso non autorizzato».

## 10. Note operative

- **Tablet:** fuso orario `Europe/Rome`; finché non c'è l'app Android (Task 14) si usa il pannello web
  in Chrome con la scheda sempre aperta e un clic su «Attiva audio» dopo ogni apertura (i browser
  bloccano l'audio automatico). Senza app nativa le push FCM non arrivano al tablet.
- **Orari, costo di consegna, preavviso:** non c'è ancora una schermata: si modificano via SQL. Le
  chiavi sono `mon…sun`; ogni giorno è un array di fasce `["HH:MM","HH:MM"]` (24 ore, ora di Roma,
  inizio < fine, `"24:00"` ammesso come fine); `[]` o chiave assente = chiuso; **le fasce a cavallo
  della mezzanotte non esistono**: si spezzano (`["19:00","24:00"]` e, il giorno dopo, `["00:00","02:00"]`).
  Un valore non valido è rifiutato dal vincolo `locations_opening_hours_valid`.

```sql
update public.locations set opening_hours = '{
  "mon": [],
  "tue": [["12:00","15:00"], ["19:00","23:30"]],
  "wed": [["12:00","15:00"], ["19:00","23:30"]],
  "thu": [["12:00","15:00"], ["19:00","23:30"]],
  "fri": [["12:00","15:00"], ["19:00","24:00"]],
  "sat": [["12:00","15:00"], ["19:00","24:00"]],
  "sun": [["12:00","15:00"], ["19:00","23:30"]]
}'::jsonb where name = 'Lequile';

update public.locations set delivery_fee = 2.50, min_lead_minutes = 45 where name = 'Lequile';
```

- **`orders_supported` e `orders_enabled`:** `orders_supported` = «la sede prende ordini in assoluto»
  (solo admin/SQL); `orders_enabled` = «aperti/sospesi» (interruttore «Ordini aperti» dello staff, funzione
  `set_orders_enabled`, che rifiuta con `orders_not_supported` le sedi non supportate, anche all'admin).
  Per far partire Lecce: `update public.locations set orders_supported = true, orders_enabled = true where name = 'Lecce';`.
  Per spegnere una sede del tutto: `… set orders_supported = false, orders_enabled = false …`.
- **Limiti applicati dal database:** 3 ordini `nuovo` aperti per utente; 50 righe per ordine; quantità
  1..20 per riga; nota ≤ 500 caratteri; indirizzo ≤ 300; telefono ≤ 30; email ≤ 254; ordine programmato
  tra preavviso e 7 giorni, dentro gli orari; totale ≤ 999.999,99.
- **Coda notifiche:** i messaggi inviati o falliti si cancellano dopo 30 giorni; `cron.job_run_details`
  dopo 7. Per controllare lo stato: `select kind, count(*) from public.notifications_outbox where sent_at is null and failed_at is null group by 1;`

## 11. Checklist di prova su STAGING (da superare prima di andare online)

Niente di questo è stato eseguito: l'ambiente di sviluppo non ha Supabase, Docker, Firebase né Android.

**Database e API**
- [ ] `supabase db push` termina senza errori su **Postgres 17 hosted** (le migrazioni sono state provate solo sulla 16) e `major_version` in `config.toml` coincide con `show server_version;`.
- [ ] Il filtro `.or(...)` di PostgREST usato dal pannello sugli ordini (non finali o creati nelle ultime 24 h) restituisce le righe giuste, sia come staff sia come admin.
- [ ] RLS con **JWT veri** (accedi come utenti reali nella web app o via REST): lo staff di Lequile non vede gli ordini di Lecce; un cliente vede solo i propri; un cliente che chiama `accept_order`, `save_product` o `set_orders_enabled` riceve `forbidden`; `anon` non legge ordini né profili.
- [ ] Grant di `service_role`: con la service role key `claim_outbox_batch`, `finish_outbox`, `enqueue_unseen_order_reminders` e le `select` su `orders`/`profiles`/`push_tokens` funzionano (sui progetti nuovi l'auto-esposizione delle tabelle può essere disattivata).
- [ ] `handle_new_user`: un utente creato dalla Dashboard (*Add user*) ottiene il profilo `customer` con email e nome.
- [ ] Due sessioni che riscattano **lo stesso premio** nello stesso istante (due client con lo stesso utente e punti per uno solo): una sola riesce, l'altra riceve `insufficient_points`.
- [ ] Il seed non fa danni se rieseguito (`select count(*) from public.products;` invariato).

**Pannello**
- [ ] Realtime: un ordine creato da un client compare nel pannello entro pochi secondi, senza ricaricare.
- [ ] Audio: dopo il clic su «Attiva audio» l'avviso suona ogni 10 s finché c'è un ordine `nuovo`, anche se si è nella sezione Menu.
- [ ] Il rinnovo automatico del token di accesso (attendi oltre `jwt_expiry`, 1 ora) **non** ricarica né azzera il pannello.
- [ ] Orario promesso dopo la mezzanotte (accettazione alle 23:50 con orario 00:20 → «Pronto domani alle 00:20») e per ordini programmati nei giorni successivi (si risolve sul giorno dell'ordine).
- [ ] Tablet condiviso: accedere con due utenti staff sullo stesso dispositivo sposta il token e i destinatari dei nuovi ordini seguono chi ha acceduto per ultimo; il cambio account non lascia messaggi al vecchio utente.

**Push e job**
- [ ] `select jobname, schedule, active from cron.job;` mostra i quattro job; dopo qualche minuto `select status, return_message from cron.job_run_details order by start_time desc limit 10;` non mostra errori.
- [ ] `send-push` risponde **401** con `curl -X POST https://<ref>.supabase.co/functions/v1/send-push` (senza header) e con un header sbagliato, 405 con GET, e **401 anche con il secret `WEBHOOK_SECRET` non impostato** (provalo su un progetto di prova o rimuovendolo temporaneamente).
- [ ] Con header corretto e senza messaggi in coda risponde 200 `{"claimed":0,...}`; con `FIREBASE_SERVICE_ACCOUNT` assente risponde 500 `server_misconfigured`.
- [ ] Le push **arrivano davvero su un tablet Android** (dopo il Task 14): nuovo ordine, rinvio «ordine non visto» dopo la soglia a sede aperta, tocco sulla notifica che apre l'ordine.
- [ ] Un token non valido viene cancellato da `send-push` (`UNREGISTERED`) e un guasto transitorio di FCM porta a un ritento (`attempts`, `next_attempt_at` in `notifications_outbox`).
- [ ] Un ordine creato con `app.settings.*` vuote non dà errori e il messaggio resta in coda fino alla configurazione.

## 12. Limiti noti e passi successivi

- **Nessuna schermata per le impostazioni di sede** (orari, consegna, preavviso, `orders_supported`): si usa SQL (sezione 10).
- **Nessuna app per clienti né per rider** e nessuna promozione: Fase 2+ (spec §12). Le notifiche ai clienti (`order_accepted`, `order_time_changed`, `order_status`) sono già accodate e hanno i testi, ma nessuna app le riceve ancora.
- **App Android per i tablet (Task 14):** stesso progetto `apps/admin` con registrazione del token FCM (`register_push_token`) e apertura dell'ordine dalla notifica. **Nessuna build Android è stata verificata in questo ambiente**; se l'SDK non è installabile, `flutter build apk` va fatto sul computer del committente.
- **Cancellazione dell'account:** deve anonimizzare gli ordini (Fase 2); oggi cancellare un utente in `auth.users` lascia gli ordini con `user_id` nullo ma **cancella a cascata il suo storico punti** (`loyalty_ledger` e `push_tokens`).
- **Elementi della specifica non modellati:** rettifica manuale dei punti, sovrapprezzo delle opzioni per sede, indirizzi salvati.
- **Fedeltà:** la regola non è leggibile dall'app cliente (servirà una vista o una RPC); `loyalty_balance` restituisce `int`; i punti usano la categoria **attuale** del prodotto al completamento; un `p_reward_id` malformato fallisce nel client (22P02) prima di arrivare alla funzione.
- **Zona di consegna non modellata:** il costo di consegna è fisso per sede, senza zone o distanze.
- **Verifica in due passaggi (2FA) per il pannello:** consigliata; si attiva in Supabase Auth (MFA), non è imposta dal codice.
- **Rinvii `order_unseen`:** si fermano dopo 6 per ordine (poi nessun altro avviso per quell'ordine). Gli ordini programmati con sede chiusa notificano `new_order` all'arrivo. Gli admin con un token staff ricevono gli avvisi di **tutte** le sedi.
- **Interruttore dei token push:** vedi la sezione sulle notifiche; i token cancellati per errore si ri-registrano al primo avvio dell'app (decisions §13).
- **Token push:** il token è del dispositivo e passa a chi lo registra per ultimo; chi conosce il token del tablet di un collega può spostarlo a sé (rischio accettato, decisions §9.1). Se l'uscita dall'app avviene con la sessione già scaduta, il token resta legato all'ultimo utente finché qualcuno non accede sul dispositivo.
- **Altro:** nessuna integrazione iPratico; i rinvii non sono raggruppati; il test di concorrenza sul riscatto dello stesso premio è solo manuale (checklist).
