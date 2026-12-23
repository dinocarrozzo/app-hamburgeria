# Hamburgeria

App per una hamburgeria con più sedi (Lecce, Lequile). **Fase 1** (questo repository): backend
Supabase (menu, ordini, fedeltà, novità, notifiche push FCM) e **pannello di gestione Flutter** per
staff e admin (web e **app Android per i tablet**, sezione 9b). Le app per clienti e rider e le
promozioni sono Fase 2+ (vedi `docs/superpowers/specs/2026-10-20-hamburgeria-app-design.md`, §12).

Cosa fa oggi, in breve: i clienti (futura app) creano ordini con la funzione SQL `place_order`, che
ricalcola tutto sui prezzi del database; lo staff della sede vede gli ordini nel pannello, li accetta
indicando l'orario promesso e ne avanza lo stato; l'admin gestisce menu, fedeltà e novità; ogni nuovo
ordine mette in coda una notifica push per lo staff, che la Edge Function `send-push` consegna via FCM.

> Cosa **non** è stato verificato in questo ambiente di sviluppo: nessun Supabase reale, nessun Docker,
> nessun Firebase, nessun dispositivo Android (le APK si compilano qui, ma non sono mai state installate
> né hanno mai ricevuto una push). Tutto ciò che dipende da questi pezzi si verifica su staging
> con la checklist in fondo (sezione 11).

## Struttura

```
supabase/
  config.toml        # configurazione Supabase (CLI 2.x)
  migrations/        # 0001 menu, 0002 profili/ruoli, 0003 ordini + place_order, 0004 workflow ordini
                     # + set_orders_enabled + realtime, 0005 fedeltà, 0006 novità e token push,
                     # 0007 coda notifiche, cron e funzioni del mittente, 0008 amministrazione menu,
                     # 0009 ruolo rider, 0010 turni dei rider, 0011 consegne dei rider,
                     # 0012 percorso staff delle consegne, 0013 posizione del rider in tempo reale,
                     # 0014 report di fine turno, 0015 promozioni/avvisi e registro dei consensi,
                     # 0016 notifiche ai rider, chiusura definitiva in coda, cron delle campagne,
                     # privilegi minimi di service_role, 0017 elenco dei rider per il pannello
                     # (location_riders: solo id, nome e sede), 0018 impostazioni da app_setting
                     # (con ripiego su Vault), chiusura del turno per id (Fase 1b),
                     # 0019 letture per l'app clienti (my_orders, my_order, my_order_tracking,
                     # loyalty_program, public_campaigns/public_campaign; rider_locations non più
                     # leggibile dal cliente), 0020 consenso con versione (set_marketing_consent),
                     # export_my_data, delete_my_account (Fase 2), 0021 zone di consegna
                     # (delivery_zones: tariffa e ordine minimo per sede, «fuori zona») e
                     # orario di consegna (locations.delivery_hours) usati da place_order,
                     # 0024–0025 app rider (consegne minimizzate, rinvii, turni dimenticati),
                     # 0026 tracciamento minimo per il cliente (senza coordinate del rider),
                     # 0030 report clienti e segmenti (customer_*, preview_audience; solo admin),
                     # 0031 notifica di prova dell'app clienti (send_test_push),
                     # 0032 ordini a sede chiusa (orders.opens_at, avviso allo staff all'apertura)
  menu/              # dati reali delle sedi (menu, zone di Lequile): NON applicati in automatico
  seed.sql           # dati iniziali (sedi, menu, regola fedeltà, premio): idempotente
  tests/             # test pgTAP (support/bootstrap.sql = stub di Supabase, solo per i test)
  functions/         # Edge Function send-push (Deno) + _shared
apps/admin/          # pannello Flutter (web + app Android dei tablet, apps/admin/android): ordini,
                     # menu, fedeltà, novità, promozioni, clienti, rider e report, mappa consegne
apps/customer/       # app clienti «Mister D BigBurgers» (Android it.hamburgeria.app, iOS, web solo
                     # per sviluppo): Fase 2, vedi «9c. App clienti»
apps/rider/          # app rider «Mister D Rider» (solo Android, it.hamburgeria.rider): Fase 3,
                     # vedi «9g. App rider»
scripts/             # setup-env.sh, test-db.sh, e2e-sql.sh, lib/pg-local.sh, gen-new-order-sound.py, gen-new-order-alarm.py
docs/superpowers/    # specifiche, piano, progress.md e decisions.md (decisions.md è vincolante)
```

## Comandi di sviluppo

```
bash scripts/setup-env.sh          # installa Postgres 16, pgTAP, deno, supabase CLI, Flutter, Android SDK (idempotente)
bash scripts/test-db.sh            # test pgTAP su Postgres locale (opzionale: file specifici)
bash scripts/e2e-sql.sh            # scenario end-to-end SQL (seed + vere RPC), exit != 0 se qualcosa non torna
deno test supabase/functions       # test dell'Edge Function
deno check supabase/functions/send-push/index.ts && deno lint supabase/functions
cd apps/admin && flutter analyze && flutter test
cd apps/admin && flutter build web --release \
  --dart-define=SUPABASE_URL=https://<ref>.supabase.co --dart-define=SUPABASE_ANON_KEY=<anon-key>
cd apps/admin && flutter build apk --release \
  --dart-define=SUPABASE_URL=https://<ref>.supabase.co --dart-define=SUPABASE_ANON_KEY=<anon-key>
cd apps/customer && flutter analyze && flutter test   # app clienti (vedi «9c. App clienti»)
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
service account Firebase (`service-account*.json` è nel `.gitignore`), la chiave di firma dell'app
Android (`apps/admin/android/key.properties`, `*.jks`, `*.keystore`, anch'essi ignorati: restano sul computer
di chi firma). I segreti del backend vivono solo come secrets di
Supabase e come impostazioni del database. Nel pannello web va **solo** la chiave anon.

## Notifiche push (FCM): come funzionano

1. `place_order` crea l'ordine; a fine transazione un trigger accoda in `notifications_outbox` un
   messaggio `new_order` per ogni admin e per ogni staff della sede che abbia almeno un token
   `app = 'staff'` (payload senza dati personali: sede, tipo, numero di voci, orario, totale).
2. Il database sveglia `send-push` con una POST via `pg_net` (trigger sull'inserimento in coda e job
   `push-outbox-drain` **ogni 10 secondi** per i ritenti). Il job `enqueue-unseen-order-reminders` (**ogni
   10 secondi**) accoda `order_unseen` come **rete di sicurezza** per gli ordini `nuovo` non visti da più
   della soglia (impostazione `unseen_reminder_seconds`, **consigliata 45**; senza impostazione il ripiego
   è 10), solo a sede aperta, **fino all'accettazione** (tetto di sicurezza: 360 rinvii per ordine,
   migrazione 0023). Il suono principale è la sirena continua di ~45 s del primo avviso (decisions §29).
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
4. **Altri tipi (Fase 1b):** `rider_near` («Il rider è vicino», canale `orders`); per l'app dei rider
   (canale `deliveries`) `delivery_available` (si salta se l'ordine non è più `pronto` o se ha più di
   10 minuti), `delivery_cancelled` (consegna annullata) e `delivery_released` («Consegna
   riassegnata»: lo staff o l'admin ha rilasciato la consegna che il rider stava portando);
   `campaign_promotion` (canale `promotions`) e `campaign_info` (canale `info`, distinto: chi spegne le
   promozioni in Android riceve ancora gli avvisi di servizio), con titolo e testo scritti dall'admin e
   collegamento diretto nei dati. Le **promozioni vanno solo ai dispositivi con consenso marketing**.
   L'immagine va solo nella notifica e solo se sta sotto il secret `PROMO_IMAGES_BASE_URL` (stessa
   regola del database; senza il secret le campagne partono senza immagine); se il messaggio
   supererebbe i 4 KB di FCM parte senza immagine. Un messaggio che non potrà mai essere consegnato
   (tipo sconosciuto, app o payload incoerenti) **non** viene segnato come inviato: `send-push` lo
   chiude subito come fallito con `fail_outbox` e il motivo in `last_error`
   (`permanent: unknown kind …`), visibile con
   `select kind, last_error, count(*) from public.notifications_outbox where failed_at is not null group by 1, 2;`.
   Per questo **`send-push` si aggiorna sempre prima delle migrazioni** (sezione 2). Se è successo il
   contrario, dopo aver aggiornato la funzione le righe si rimettono in coda dallo SQL editor (ruolo
   `postgres`), per esempio per quelle dell'ultimo giorno:
   `update public.notifications_outbox set failed_at = null, attempts = 0, next_attempt_at = now(), locked_until = null, last_error = null where failed_at > now() - interval '1 day' and last_error like 'permanent: unknown kind%';`
   (le righe di tipo `delivery_available` più vecchie di 10 minuti vengono comunque saltate).
5. **Autenticazione della funzione:** non usa JWT (`verify_jwt = false` è fissato in
   `supabase/config.toml`, sezione `[functions.send-push]`, perché il database non ha un JWT da
   mandare). Accetta solo `POST` (altrimenti 405) con l'header `x-webhook-secret` uguale al secret
   `WEBHOOK_SECRET` (confronto a tempo costante); **header sbagliato, mancante o secret non impostato =
   sempre 401**. Se `FIREBASE_SERVICE_ACCOUNT` manca o non è un JSON valido risponde 500
   `server_misconfigured`. Il corpo della richiesta non viene letto. Chi conosce `WEBHOOK_SECRET` può
   solo far svuotare la coda: non può leggere né scrivere dati.

---

# Guida alla pubblicazione (deploy)

Tempo indicativo: mezza giornata. Ordine consigliato: 1, 3, 4, 2, 5 → 11 (**prima la funzione
`send-push`, poi le migrazioni**: vedi sezione 2). Tutto ciò che segue è **da provare prima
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

**Ordine di rilascio: prima `supabase functions deploy send-push` (sezioni 3 e 4), poi
`supabase db push`**, alla prima installazione e a ogni aggiornamento. La `send-push` nuova funziona
anche con lo schema vecchio; una `send-push` vecchia con le migrazioni nuove chiuderebbe come
*inviate*, senza spedirle, le righe dei tipi nuovi (perdita silenziosa). Se si sbaglia l'ordine vedi
la query di recupero in «Notifiche push», punto 4.

**Prima** di caricare le migrazioni, dalla Dashboard → *Database → Extensions* attiva **`pg_cron`** e
**`pg_net`**. La migrazione `0007_push.sql` pianifica i job solo se `pg_cron` è già disponibile in quel
momento, e così `0013_rider_location.sql` per la pulizia delle posizioni dei rider e
`0016_push_rider_cron.sql` per l'invio delle campagne e `0025_rider_alerts.sql` per i rinvii ai rider e i
turni dimenticati (se te ne accorgi dopo:
`select public.schedule_push_jobs(); select public.schedule_rider_location_jobs(); select public.schedule_campaign_jobs(); select public.schedule_rider_alert_jobs();`
dallo SQL editor, vedi punto 5). `0015_campaigns.sql` crea anche il bucket Storage `promo-images`
(pubblico in lettura, caricamento solo admin); se lo schema `storage` non c'era ancora:
`select public.setup_promo_images_storage();`.

```
supabase link --project-ref <ref>
supabase db push            # chiede la password del database; applica 0001…0023 in ordine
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
supabase secrets set PROMO_IMAGES_BASE_URL="https://<ref>.supabase.co/storage/v1/object/public/promo-images"  # uguale a app.settings.promo_images_base_url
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
alter database postgres set "app.settings.unseen_reminder_seconds" = '45';  -- CONSIGLIATA 45 (10..3600; ripiego 10 se manca: con 10 la sirena di 45 s verrebbe riavviata ogni 10 s); sostituisce unseen_reminder_minutes, che i job non leggono più
alter database postgres set "app.settings.promo_images_base_url" = 'https://<ref>.supabase.co/storage/v1/object/public/promo-images'; -- obbligatoria per le immagini delle campagne
alter database postgres set "app.settings.marketing_policy_version" = 'marketing-2026-12-v1'; -- uguale alla prima riga di apps/customer/assets/legal/informativa_marketing.md
alter database postgres set "app.settings.unclaimed_reminder_seconds" = '40'; -- facoltativa (0025): rinvio ai rider per una consegna pronta e libera; 10..3600, ripiego 40 (con tolleranza 2 e giri a 10 s il rinvio arriva ogni 40 s e riavvia la sirena di ~45 s prima che finisca: NON portarla a 45 o più, si sentirebbero ~5 s di silenzio)
alter database postgres set "app.settings.shift_auto_close_hours" = '14';     -- facoltativa (0025): chiusura dei turni dimenticati; 4..48 ore, ripiego 14
select public.schedule_push_jobs();
select public.schedule_rider_location_jobs();
select public.schedule_campaign_jobs();
select public.schedule_rider_alert_jobs();
```

- Le impostazioni si leggono a ogni esecuzione dei job e valgono per le **nuove connessioni**: i job
  di `pg_cron` aprono una connessione a ogni giro, mentre il trigger che sveglia `send-push` dopo un
  ordine gira nella connessione di chi lo crea (pool di PostgREST), che può usare i valori vecchi finché
  non viene riciclata; il job (ogni 10 secondi dalla 0023) recupera comunque. `schedule_push_jobs()` serve la prima volta e **dopo aver attivato `pg_cron`/`pg_net` in un
  secondo momento**; è idempotente (ripianifica i quattro job `enqueue-unseen-order-reminders`,
  `push-outbox-drain`, `cron-run-details-cleanup`, `push-outbox-cleanup`) e restituisce `job pianificati: 4`.
  `schedule_rider_location_jobs()` (0013) fa lo stesso per il job `rider-locations-cleanup` (ogni 15
  minuti cancella le posizioni dei rider più vecchie di 6 ore e quelle rimaste orfane) e restituisce
  `job pianificati: 1`. `schedule_campaign_jobs()` (0016) pianifica `campaign-batches` (ogni minuto:
  avvia le campagne programmate e accoda i lotti oltre i primi 500 destinatari) e restituisce
  `job pianificati: 1`. **Senza questo job le campagne programmate non partono e quelle con più di 500
  destinatari restano `sending` dopo il primo lotto.**
- `schedule_rider_alert_jobs()` (0025, Fase 3) pianifica `enqueue-unclaimed-delivery-reminders` (ogni
  10 s, ripiego al minuto se `pg_cron` non accetta i secondi: accoda `delivery_waiting` a ogni rider in
  turno nella sede, con token dell'app rider, per le consegne `pronto` senza rider da almeno
  `unclaimed_reminder_seconds` (ripiego 40), pronte da meno di 3 ore e solo con la sede aperta; mai a
  chi ha già una consegna in corso, né per 10 minuti a chi ha appena perso quella consegna; tetto 120
  rinvii per rider e ordine, ~80 minuti) e `rider-stale-shifts` (ogni 15 minuti: chiude i turni aperti
  da oltre `shift_auto_close_hours` senza consegne in corso e, oltre 24 ore, anche con una consegna
  dimenticata, che resta `in_consegna` e assegnata: il rider può ancora concluderla, lo staff la vede
  in «In consegna» e la conclude o la rilascia) e restituisce `job pianificati: 2`. Idempotente. Dalla
  0024 `orders.ready_at` registra il primo passaggio a `pronto` di una consegna (un rilascio del rider
  la conserva; gli ordini precedenti hanno `ready_at` nulla e non suonano mai) e il rider legge le
  consegne **solo** da `available_deliveries()` (nome del cliente e indirizzo, senza telefono, note,
  email né coordinate) e `my_deliveries()` (telefono, note dell'indirizzo e coordinate solo finché la
  consegna è in corso): le policy di lettura diretta di `orders`/`order_items` per il rider non ci sono più.
  **Controllo prima del rilascio di 0024/0025:** consegne rimaste `pronto` senza rider da tempo
  (ordini mai chiusi) non suonano (`ready_at` nulla), ma conviene chiuderle comunque:
  `select id, created_at from public.orders where type = 'delivery' and status = 'pronto' and rider_id is null and created_at < now() - interval '2 hours';`
  → annullarle o concluderle dal pannello.
  **Rilascio: prima `supabase functions deploy send-push`, poi `supabase db push`** (una `send-push`
  vecchia chiuderebbe le righe `delivery_waiting` come `unknown kind`).
- `promo_images_base_url` (**obbligatoria per le immagini**, `https`): le campagne accettano solo
  immagini sotto quel prefisso; **senza, nessuna immagine è accettata** (le campagne senza immagine
  funzionano). Lo stesso valore va nel secret `PROMO_IMAGES_BASE_URL` di `send-push` (sezione 3).
  `marketing_policy_version` viene copiata in `consent_log` a ogni concessione/ritiro del consenso:
  impostala **prima di attivare l'app clienti**, altrimenti il registro ha la versione vuota.
- Senza `functions_url` o `webhook_secret` non succede nulla e non c'è alcun errore: le notifiche
  restano in coda finché non li imposti.
- **Se `alter database` non è consentito** (progetti recenti: *permission denied to set parameter*)
  usa **Supabase Vault**, che salva i valori cifrati. Dalla 0018 tutte le funzioni leggono le
  impostazioni da `public.app_setting(nome)`: prima `app.settings.<nome>`, poi, se manca o è vuota, il
  segreto Vault **con lo stesso nome**. Non serve ridefinire nessuna funzione: basta creare i segreti.

```sql
select vault.create_secret('https://<ref>.supabase.co/functions/v1', 'functions_url');
select vault.create_secret('<stesso valore di WEBHOOK_SECRET>', 'webhook_secret');
select vault.create_secret('https://<ref>.supabase.co/storage/v1/object/public/promo-images', 'promo_images_base_url');
select vault.create_secret('marketing-2026-12-v1', 'marketing_policy_version');
select vault.create_secret('45', 'unseen_reminder_seconds');   -- CONSIGLIATA 45 (10..3600; ripiego 10 se manca)
-- per cambiare un valore: select vault.update_secret(id, '<nuovo valore>') con l'id letto da vault.secrets
```

  Coperti: `functions_url`, `webhook_secret` (sveglia di `send-push`), `unseen_reminder_seconds`
  (rinvii; `unseen_reminder_minutes` non è più letta), `promo_images_base_url` (immagini delle campagne: **senza, il pannello risponde «Le
  immagini delle promozioni non sono configurate»** e le campagne con immagine non si salvano),
  `marketing_policy_version` (versione dell'informativa in `consent_log`). I segreti Vault si leggono a
  ogni chiamata: non serve riavviare. Controllo (solo i nomi, mai i valori):
  `select name from vault.secrets order by name;`. `app_setting` non è eseguibile dai client né da
  `service_role`. Il ripiego è provato con uno schema `vault` simulato (pgTAP `16_app_setting.sql`),
  non ancora su Supabase: verificalo su staging (checklist «Prima e dopo il db push»).

## 6. Firebase (gratuito)

1. <https://console.firebase.google.com> → *Add project* (Google Analytics non serve).
2. *Add app → Android*: **package name `it.hamburgeria.staff`** (l'`applicationId` dell'app dei
   tablet; nome facoltativo, per esempio «Hamburgeria Gestione»; la SHA-1 non serve per le sole push).
   Scarica **`google-services.json`** e mettilo in `apps/admin/android/app/google-services.json`
   (accanto a `google-services.json.example`), poi ricompila l'APK (sezione 9b). **Scelta:** il file
   contiene solo la configurazione pubblica del client (non è un segreto) e non è nel `.gitignore`:
   puoi committarlo così la build resta riproducibile. Nel repository oggi **non c'è** (il progetto
   Firebase non esiste ancora): senza il file l'APK si compila lo stesso e l'app funziona **senza
   push**. `service-account*.json` resta invece ignorato.
3. *Project settings → Service accounts → Generate new private key*: il JSON scaricato è
   `service-account.json` del punto 3. **È un segreto**: non committarlo, non incollarlo in chat.
4. Nessuna chiave APNs per l'app di gestione: è solo per tablet Android. La chiave APNs serve
   all'app clienti per iPhone (sezione 9e).

## 7. Realtime

La migrazione `0004` aggiunge `public.orders` alla pubblicazione `supabase_realtime` in modo idempotente
(se la pubblicazione fosse `FOR ALL TABLES` non fa nulla). Verifica nella Dashboard (*Database →
Publications → supabase_realtime*: `orders` deve avere il segno di spunta) oppure:

```sql
select schemaname, tablename from pg_publication_tables where pubname = 'supabase_realtime';
```

Se `orders` manca, `select public.add_orders_to_realtime_publication();` (con ruolo postgres). Il
pannello ha comunque un polling di riserva ogni 30 secondi.

La migrazione `0013` aggiunge allo stesso modo `public.rider_locations` (posizione del rider, una riga
per consegna in corso; dalla `0019` la leggono solo il rider della riga, lo staff della sede e l'admin:
il cliente **non** riceve più questi eventi e legge la posizione con la RPC `my_order_tracking`, senza
`rider_id`). Se manca: `select public.add_rider_locations_to_realtime_publication();`. Su staging verificare
che lo staff riceva gli aggiornamenti delle consegne della propria sede, che un cliente con JWT vero non
riceva nulla da `rider_locations`, e che
la cancellazione della riga a consegna conclusa arrivi come evento DELETE. Attenzione: gli eventi DELETE
della Realtime **non sono filtrati dalla RLS** (contengono solo la chiave, `order_id`, nessuna posizione);
l'app clienti deve dedurre la fine della consegna dall'UPDATE di `orders`, non dal DELETE di
`rider_locations`.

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

Per i **rider** (ruolo `rider`, sede obbligatoria) la procedura è nella sezione 9g.

## 9. Pannello web: build e hosting

```
cd apps/admin
flutter build web --release \
  --dart-define=SUPABASE_URL=https://<ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<chiave-anon>
```

**Solo la chiave anon**, mai la service role key (il pannello è codice pubblico: chiunque può leggerla).
Senza i due `--dart-define` il pannello mostra una pagina di errore di configurazione in italiano.

**Mappa delle consegne (facoltativa):** aggiungere `--dart-define=MAP_TILE_URL=https://…/{z}/{x}/{y}.png?key=…`
(e, se il fornitore la chiede, `--dart-define=MAP_TILE_ATTRIBUTION=© NomeFornitore`) sia alla build web sia
all'APK. **Il fornitore delle tessere è ancora da scegliere** (es. MapTiler, Stadia Maps, Thunderforest o
tessere proprie: verificare piano gratuito/costo e condizioni per uso commerciale). Non c'è un valore
predefinito: il server pubblico `tile.openstreetmap.org` non è adatto a un'app commerciale e il pannello
lo rifiuta. Senza la variabile (o con un valore non valido) la sezione «Mappa» mostra un avviso e l'elenco
delle consegne con i collegamenti a Google Maps. La chiave del fornitore finisce nell'app (come la chiave
anon): limitarla dal pannello del fornitore ai domini del pannello e all'app Android. L'attribuzione
«© OpenStreetMap contributors» è sempre visibile sulla mappa.
Pubblica il contenuto di `apps/admin/build/web/` su un hosting statico **HTTPS** (Netlify, Cloudflare
Pages, Firebase Hosting, un nginx…) con **fallback a `index.html`** per i percorsi sconosciuti.
Registra l'indirizzo del pannello in Supabase (*Authentication → URL Configuration*: Site URL e
Redirect URLs). Le registrazioni libere (`enable_signup`) creano solo clienti, che il pannello respinge
con «Accesso non autorizzato».

### Recupero e cambio password del pannello (staff e admin)

Nella pagina di accesso c'è «Password dimenticata?»: email → codice di 6 cifre ricevuto per email →
nuova password (almeno 8 caratteri, scritta due volte). Dopo l'accesso, in alto a destra, «Cambia password»
(non chiede quella attuale). Perché funzioni davvero, in Supabase:

1. **Il template email «Reset password» deve contenere `{{ .Token }}`** (*Authentication → Emails →
   Templates → Reset password*). Senza, la mail arriva con il solo collegamento e **nessun codice**: il
   pannello chiede il codice, quindi chi non lo trova non può proseguire. Esempio di corpo:
   `<p>Il tuo codice per scegliere la nuova password:</p><p style="font-size:28px;font-weight:bold;letter-spacing:4px">{{ .Token }}</p>`.
   La lunghezza del codice (*Authentication → Providers → Email → OTP length*) resta a **6 cifre**.
2. **Serve un SMTP personalizzato** (*Authentication → Emails → SMTP Settings*). Il servizio email
   predefinito di Supabase ha un limite molto basso di invii all'ora per tutto il progetto e consegna solo a
   indirizzi del team: oltre il limite le richieste di codice **falliscono o vengono bloccate** (il pannello
   in quel caso dice «Troppi tentativi: riprova tra qualche minuto»). Vale la stessa configurazione dell'app
   clienti (sezione 9f, punto 3); mittente e dominio con SPF/DKIM.
3. Il recupero vale per qualunque account del progetto, ma il pannello fa entrare solo staff e admin
   (gli altri vedono «Accesso non autorizzato»).
4. Se *Secure password change* è attivo, «Cambia password» può chiedere un accesso recente: il pannello in
   quel caso dice di uscire e accedere di nuovo.

## 9b. App Android per i tablet

Stesso codice del pannello (`apps/admin`), compilato come app nativa **«Hamburgeria Gestione»**
(package `it.hamburgeria.staff`, Android 7.0+/API 24, verticale e orizzontale). In più rispetto al web:
push FCM con canale **«Nuovi ordini»** (`new_orders_v4`, importanza massima, **sirena continua** di ~45 s
`res/raw/new_order_alarm_v4.wav` sul volume **sveglia**, vibrazione lunga e ripetitiva, visibile sul blocco schermo), il tocco sulla notifica apre l'ordine
con la finestra di accettazione (anche ad app chiusa: l'ordine si apre dopo l'accesso, se entro 2
minuti), schermo sempre acceso dalla prima apertura della sezione Ordini fino all'uscita (la shell
tiene montate le sezioni già visitate, anche passando a Menu), nessun backup cloud dei dati
dell'app, solo HTTPS. Con l'app in primo piano non compare una notifica di sistema: il pannello si
aggiorna in tempo reale e suona il proprio avviso.

**Allarme dei nuovi ordini: volume e ripetizione (per il titolare).**

- **Suono:** una sirena a due toni alternati (2,4 e 3 kHz, ogni quarto di secondo), **continua per ~45 secondi** senza pause. Un nuovo ordine fa partire la sirena; il tablet vibra a lungo.
- **Rinvii di sicurezza:** se l'ordine non è accettato, ogni `unseen_reminder_seconds` (**imposta 45**, sezione 5; senza l'impostazione il ripiego è 10 s e la sirena verrebbe riavviata ogni 10 s) il tablet riceve un nuovo avviso e la sirena riparte. Le notifiche dello
  stesso ordine si **sostituiscono** a vista (sul tablet ne vedi una sola, con «In attesa da N min»), ma
  **il suono riparte a ogni rinvio**: l'app non usa «avvisa una sola volta». Chi accetta l'ordine ferma i rinvii (tetto 360 per ordine).
- **Volume:** il suono è già al massimo del file (picco -1 dBFS, energia alta a 2-3 kHz, dove l'orecchio sente
  meglio) e usa il canale **sveglia**; ma il volume vero lo decide il **tablet**. Porta il **volume della
  sveglia al massimo** (Impostazioni → Suoni; oppure i tasti del volume mentre suona la sveglia). Se non basta
  ancora, serve un **altoparlante** (cavo o Bluetooth) collegato al tablet: nessuna app può superare il volume
  massimo dell'hardware. «Non disturbare» e un volume sveglia a zero silenziano comunque l'allarme.
- **Rischi da conoscere:** (1) **Android può fermare il suono se la notifica viene toccata, fatta scorrere via o scartata**; riparte al rinvio successivo. (2) **Il suono finisce con la durata del file** (45 s): per ripetersi serve il rinvio. (3) **Se l'ordine viene accettato da un altro dispositivo**, il suono già in corso **finisce da solo** (fino a 45 s); i rinvii si fermano subito. (4) Non provato su un tablet: fai la prova (checklist sotto) e controlla che la sirena parta per intero e riparta al rinvio.

### Requisiti dell'allarme dello staff da mantenere nelle versioni future

**Ogni modifica futura all'app staff (`apps/admin`) o alla funzione `send-push` deve conservare questi requisiti** (elenco completo e motivazioni: `docs/superpowers/decisions.md` §29):

1. **Suono continuo di ~45 s** (40–50 s), senza silenzi lunghi, picco ≈ -1 dBFS, nessun clipping, generato da `scripts/gen-new-order-alarm.py`.
2. **Ripetuto fino all'accettazione** dell'ordine.
3. **Canale con volume sveglia** (`USAGE_ALARM`, importanza massima, vibrazione lunga e ripetitiva); per cambiarlo serve un nuovo id di canale e i vecchi suoni restano nel pacchetto.
4. **Notifica sempre visibile** (`VISIBILITY_PUBLIC`).
5. **Rinvio di sicurezza**: `unseen_reminder_seconds` = 45, stesso **tag per ordine** (il rinvio sostituisce la notifica senza accumularne), nessun «avvisa una sola volta».
6. **Canale e suono coincidenti** in `StaffApplication.kt`, `AndroidManifest.xml` e `push_templates.ts`.
7. **Nessun materiale con copyright.**

Li verificano `apps/admin/test/android_channel_consistency_test.dart` e `supabase/functions/_shared/push_templates_test.ts`.

### Possibili miglioramenti (non implementati)

Per una sirena che continua davvero finché l'ordine è `nuovo` (e si ferma da sola se lo accetta un altro dispositivo) serve un **servizio in primo piano** sul tablet che riproduce il suono in loop, oppure **`FLAG_INSISTENT`** sulla notifica. Entrambi richiedono codice Kotlin che costruisce la notifica da un messaggio FCM **dati** (oggi `send-push` invia un blocco `notification` mostrato dal sistema) e le autorizzazioni dei servizi in primo piano di Android 14+. Dettagli in decisions §29.

**Strumenti (una volta per computer):** `bash scripts/setup-env.sh` installa anche l'Android SDK in
`/opt/android-sdk` (scaricato da `dl.google.com`, licenze dell'SDK accettate dallo script) e configura
Flutter; serve un JDK 17+ (provato con OpenJDK 21). Controllo: `flutter doctor -v` → «Android toolchain» ✓.
Su Windows/macOS si può usare Android Studio al posto dello script.

**Build:**

```
cd apps/admin
flutter build apk --release \
  --dart-define=SUPABASE_URL=https://<ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<chiave-anon>
```

**Solo la chiave anon** (come per il web). L'APK è in
`apps/admin/build/app/outputs/flutter-apk/app-release.apk` (circa 57 MB, un'unica APK universale per
tutte le architetture: è la strada consigliata). In alternativa `flutter build apk --release
--split-per-abi …` produce APK più piccole, una per architettura (`app-arm64-v8a-release.apk`,
`app-armeabi-v7a-release.apk`, `app-x86_64-release.apk`): sui tablet recenti va quella `arm64-v8a`. Senza
`android/key.properties` la build di rilascio è firmata con la **chiave di debug** (si vede con
`apksigner verify --print-certs …`: `CN=Android Debug`; con `flutter build apk -v` Gradle lo scrive): va bene per provare, **non** per i tablet del negozio (vedi «Firma» sotto: un'app firmata con un'altra
chiave non si aggiorna, va disinstallata).

**Firebase (gratuito, per le push).** Finché non c'è `google-services.json` l'app si avvia lo stesso e
scrive «Firebase non configurato…» nel log: niente push, ma pannello in tempo reale e avviso in-app.
1. <https://console.firebase.google.com> → *Aggiungi progetto* (Analytics non serve).
2. *Aggiungi app → Android* → package name **`it.hamburgeria.staff`** → *Registra app* → scarica
   **`google-services.json`** e copialo in `apps/admin/android/app/` (vedi
   `google-services.json.example` per il ruolo del file). Saltare i passi sull'SDK: sono già nel progetto.
3. Ricompila l'APK: Gradle applica il plugin Google Services solo se il file esiste.
4. Backend: *Impostazioni progetto → Account di servizio → Genera nuova chiave privata* → il JSON va nel
   secret `FIREBASE_SERVICE_ACCOUNT` di Supabase (sezione 3). **È un segreto**: mai nel repository.
   Progetto dell'app e del service account devono essere lo stesso.

**Installazione sul tablet (sideload).** Copia l'APK sul tablet (cavo USB, Drive, email) e aprilo; alla
prima volta Android chiede di consentire l'installazione da **«origini sconosciute»** per l'app usata
per aprirlo (*Impostazioni → App → Accesso speciale → Installa app sconosciute*). In alternativa:
`adb install -r app-release.apk`. Per aggiornare: stessa procedura, stessa chiave di firma.

**Impostazioni del tablet (una volta):**
- **Fuso orario `Europe/Rome`** e ora automatica (gli orari del pannello usano l'ora del tablet).
- **Notifiche:** dopo il primo accesso l'app chiede il permesso (Android 13+): **Consenti**. Se è stato
  negato, il pannello mostra «Le notifiche sono disattivate…» con il pulsante *Apri impostazioni*.
  Controlla che il canale «Nuovi ordini» abbia suono e popup attivi, e che il volume delle notifiche sia alto.
- **Batteria:** escludi l'app dall'ottimizzazione, altrimenti le push possono arrivare in ritardo a
  schermo spento: *Impostazioni → App → Hamburgeria Gestione → Batteria → Senza restrizioni*. Sui
  Samsung anche *Assistenza dispositivo → Batteria → Limiti di utilizzo in background*: togli l'app
  dalle «App in sospensione», e in *Ottimizzazione batteria* scegli «Non ottimizzare».
- «Non disturbare» spento negli orari di apertura (o l'app tra le eccezioni).

**Firma di rilascio (una volta, sul computer del committente).** La chiave non va mai nel repository
(`key.properties`, `*.jks`, `*.keystore` sono nel `.gitignore`); conservane una copia sicura: senza, le
nuove versioni non si installano sopra quelle vecchie.

```
keytool -genkeypair -v -keystore ~/hamburgeria-upload.jks -storetype JKS \
  -keyalg RSA -keysize 2048 -validity 10000 -alias upload
# crea apps/admin/android/key.properties con (valori tuoi, nessuna virgoletta):
#   storePassword=…
#   keyPassword=…
#   keyAlias=upload
#   storeFile=/percorso/assoluto/hamburgeria-upload.jks
cd apps/admin && flutter build apk --release --dart-define=SUPABASE_URL=… --dart-define=SUPABASE_ANON_KEY=…
$ANDROID_HOME/build-tools/36.0.0/apksigner verify --print-certs build/app/outputs/flutter-apk/app-release.apk
```

**Cosa è stato verificato qui:** `flutter doctor` (Android toolchain OK, JDK 21), `flutter build apk
--debug` e `--release`, l'APK ispezionato con `aapt2`/`apkanalyzer` (package, etichetta, permessi
`INTERNET` e `POST_NOTIFICATIONS`, `allowBackup=false`, `usesCleartextTraffic=false`, canale FCM
predefinito, suono `raw/new_order` presente anche nella build ridotta), la build con un
`google-services.json` **finto** (il plugin si applica e genera le risorse Firebase), la firma con un
`key.properties` di prova, i test Dart (permesso, tocco sulla notifica, ritenti, avvio senza Firebase).
**Non verificato** (nessun dispositivo né progetto Firebase): consegna reale delle push, suono e
importanza del canale su un tablet, tocco ad app chiusa, flusso del permesso di Android 13, firma con
la chiave definitiva, comportamento con l'ottimizzazione batteria.

**Checklist sul tablet (staging):**
- [ ] L'APK firmato con la chiave definitiva si installa; l'icona si chiama «Hamburgeria Gestione».
- [ ] Al primo accesso compare la richiesta del permesso di notifica; dopo «Consenti» in
      `push_tokens` c'è una riga `platform='android'`, `app='staff'` per l'utente.
- [ ] Negando il permesso compare il banner; *Apri impostazioni* apre le notifiche dell'app; riattivate
      e tornati all'app, il banner sparisce.
- [ ] App in background / schermo spento: un ordine nuovo fa arrivare la notifica «Nuovo ordine — <sede>»
      con il **suono dedicato** (arpeggio di 3 note) e la vibrazione, anche sul blocco schermo.
- [ ] Tocco sulla notifica con app in background: si apre l'ordine con «Accetta ordine».
- [ ] App chiusa del tutto (scorrendola via) e **tablet riavviato**: la notifica arriva; il tocco apre
      l'app e, dopo l'accesso (se richiesto), l'ordine.
- [ ] **Impostazione `unseen_reminder_seconds` = 45 presente** (sezione 5; senza, il ripiego è 10 s e la sirena si riavvia ogni 10 s). Un ordine nuovo fa partire la **sirena continua di ~45 s** senza pause; senza accettazione (sede aperta) dopo ~45 s arriva «Ordine non ancora visto» e la sirena riparte, fino all'accettazione (prova almeno 5 minuti; volume sveglia al massimo). Prova anche: tocco/scarto della notifica (il suono si ferma?) e accettazione da un altro dispositivo.
- [ ] Con l'app aperta nessuna notifica di sistema: suona l'avviso in-app.
- [ ] Lo schermo non si spegne dopo la prima apertura della sezione Ordini, anche passando a Menu, fino a «Esci»; sulla schermata di accesso si spegne normalmente.
- [ ] «Esci» e accesso di un collega: le notifiche seguono chi ha acceduto per ultimo.
- [ ] Tablet senza rete all'avvio, poi rete: entro pochi minuti il token risulta registrato (ritenti a
      30 s, 2 min, 10 min, 10 min). Dopo il 5° tentativo fallito l'app smette di ritentare da sola: riprova
      quando torna in primo piano (riaccendere lo schermo o riaprire l'app), a un nuovo accesso o al
      riavvio. Verifica: tieni il tablet offline più di 23 minuti, ridai la rete, riapri l'app → token registrato.
- [ ] Notte con schermo spento e ottimizzazione batteria disattivata: le push del mattino arrivano.

## 9c. App clienti («Mister D BigBurgers», Fase 2)

App Flutter in `apps/customer` per i clienti: Android (`it.hamburgeria.app`), iOS (bundle
`it.hamburgeria.app`) e web **solo per sviluppo e prova**. Nome mostrato: «Mister D BigBurgers».
Stato: Blocco B (scheletro, accesso, tema, navigazione, collegamenti `hamburgeria://`, registrazione
del token push), Blocco C (home con sede, stato aperto/chiuso e orari, menu per sede, scheda
prodotto, novità, promozioni, punti e premi) e Blocco D (carrello, cassa per Lequile con consegna o
asporto, ordini e dettaglio in tempo reale), Blocco E (tracciamento del rider, notifiche, consenso
alle promozioni, profilo, esportazione dei dati ed eliminazione dell'account) e Blocco F (build
Android, workflow iOS, guide 9d–9f e modelli legali in `docs/legal/`; piano
`docs/superpowers/plans/2026-12-18-fase2-app-clienti.md`, scelte in decisions §22–§26).

**Configurazione (solo `--dart-define`, mai la service role key):**

| Nome | Obbligatoria | Cosa |
|---|---|---|
| `SUPABASE_URL` | sì | `https://<ref>.supabase.co` |
| `SUPABASE_ANON_KEY` | sì | chiave anon/pubblicabile |

Senza le due obbligatorie (o con un indirizzo non valido) l'app mostra «L'app non è configurata».

**Eseguire e costruire:**

```bash
export PATH=/opt/flutter/bin:$PATH
cd apps/customer
flutter analyze && flutter test                       # anche: TZ=Europe/Rome flutter test
flutter run -d chrome \
  --dart-define=SUPABASE_URL=https://<ref>.supabase.co --dart-define=SUPABASE_ANON_KEY=<anon-key>
flutter build web --release --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
flutter build apk --debug   --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
flutter build apk --release --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
```

- **Firebase (push):** come per i tablet (§6), ma nella console Firebase si aggiunge una **nuova app
  Android** `it.hamburgeria.app` nello **stesso progetto**; il suo `google-services.json` va in
  `apps/customer/android/app/` (ignorato da git; c'è `google-services.json.example` con valori finti).
  Senza il file l'app si compila e funziona **senza push**. iOS: `GoogleService-Info.plist` va
  **aggiunto al progetto in Xcode** (copiarlo soltanto nella cartella **non** basta: senza il
  passaggio in Xcode l'app parte «senza push» e non avvisa), più la chiave APNs in Firebase (guide
  passo per passo: 9d per Android, 9e per iOS). Il file è ignorato da git.
- **Firma Android di rilascio:** come §9b, con `apps/customer/android/key.properties` (senza, l'APK di
  rilascio è firmato con la chiave di debug e **non** va distribuito). Usare una chiave diversa da
  quella dell'app di gestione è consigliato.
- **iOS:** la cartella `ios/` è pronta (bundle `it.hamburgeria.app`, schema `hamburgeria`, notifiche in
  background, `Runner.entitlements` con `aps-environment`, testo del permesso di posizione) ma
  **senza firma**: la compilazione per iPhone richiede un Mac con Xcode o un servizio di build. Il
  workflow `.github/workflows/ios-build.yml` (solo avvio manuale) prova che compili senza firma.
  Non è stato eseguito qui (nessun Mac): la prima esecuzione va fatta dal titolare o da chi
  amministra il repository (guida 9e).
- **Canali delle notifiche Android** creati all'avvio: «Ordini» (`orders`, importanza alta),
  «Promozioni» (`promotions`) e «Avvisi del locale» (`info`, predefinito di FCM), con il suono di
  sistema; gli id coincidono con `push_templates.ts`.
- **Accesso con codice di 6 cifre (D11):** in Supabase → Authentication → **Email Templates** i modelli
  «Confirm signup» e «Reset password» devono contenere il codice `{{ .Token }}` (non solo il link),
  per esempio: «Il tuo codice per Mister D BigBurgers è {{ .Token }}. Scade tra un'ora.». Senza questa
  modifica arrivano solo link che l'app non usa. Conferma email attiva, password minima 8 caratteri.
  Per i clienti veri serve un **SMTP personalizzato** (il servizio integrato invia pochissime email).
- **Menu e sedi (Blocco C):** l'app legge sedi, menu, novità, promozioni e regola punti direttamente
  dal database (tabelle pubbliche e RPC `loyalty_program`, `public_campaigns`, `public_campaign`):
  **nome, indirizzo, orari di apertura e di consegna di ogni sede vengono da `locations`** (per
  Lequile: `supabase/menu/lequile_sede.sql`; al cambio di stagione si aggiorna l'indirizzo, decisions
  §21), il menu da `location_products` (prezzo della sede = `price_override` se c'è, altrimenti il
  prezzo base). Una sede con `orders_supported = false` (Lecce) mostra «Solo consultazione» e nessun
  pulsante d'ordine; con `orders_enabled = false` «Ordini sospesi». Stato aperto/chiuso e orari sono
  calcolati sempre nell'ora di Roma. L'ultima copia di sedi e menu resta sul telefono: senza rete
  l'app la mostra con «Sei offline: il menu potrebbe non essere aggiornato». Le **foto** dei prodotti
  si caricano dall'indirizzo `image_url`: conviene usare immagini già ridimensionate (circa 800 px di
  lato), senza foto compare un segnaposto. Gli **allergeni** non sono ancora nel menu: la scheda
  prodotto mostra «Per allergie e intolleranze avvisa il personale».
- **Carrello, cassa e ordini (Blocco D):** il carrello resta sul telefono (anche per gli ospiti, che
  alla cassa devono accedere o registrarsi senza perderlo) e contiene prodotti di **una sola sede**
  (aggiungere da un'altra sede chiede di svuotarlo). Alla cassa di Lequile: consegna o asporto; per la
  consegna il cliente sceglie il **comune** da `delivery_zones` (le zone attive, in fondo «Altro comune
  (consegna fuori zona)»), vede tariffa e ordine minimo **prima** di inviare e l'orario delle consegne
  da `locations.delivery_hours` come orario di **arrivo** («Consegne dalle 19:30 alle 23:15 · ordini a
  domicilio entro le 22:45»); orario «Prima possibile» o a fasce di 15 minuti calcolate nell'ora di
  Roma; posizione facoltativa del telefono (permesso «mentre usi l'app»); premio fedeltà facoltativo;
  pagamento **alla consegna o al ritiro** (contanti o POS, nessun pagamento online: è solo
  un'informazione, il metodo non si sceglie nell'app). Senza zone attive visibili l'app usa la tariffa
  unica `locations.delivery_fee`; se le zone sono tutte sospese il server risponde
  `delivery_unavailable` e l'app nasconde la consegna. Ogni invio ha una chiave di idempotenza
  conservata sul telefono: doppio tocco, rete persa o «Riprova» non creano due ordini. Gli ordini si
  leggono solo con `my_orders`/`my_order`; il dettaglio si aggiorna con la Realtime di `orders`
  (abilitata in 0004, vedi §7) più un controllo ogni 12 secondi a schermata aperta; «Annulla ordine»
  c'è solo finché l'ordine è «Ricevuto» (`cancel_order`). **Ordine di rilascio delle zone** (§11
  passo 6): migrazione 0021, poi questa app, poi `supabase/menu/lequile_zone_consegna.sql`.
- **Ordini a sede chiusa (decisions §54, migrazione 0032):** se la sede è chiusa ma gli ordini non sono
  sospesi, il cliente può inviare l'ordine per la **prossima apertura**: un orario almeno
  `min_lead_minutes` dopo l'apertura, oppure «Appena aprite» (l'orario lo indica poi lo staff). Alla
  cassa e nell'ordine compare «L'ordine verrà ricevuto e confermato in orario di apertura della sede.
  Apriamo alle 18:00.». Lo staff **non riceve nulla a sede chiusa**: la sirena parte entro circa 10
  secondi dall'apertura (stesso job dei rinvii); nel pannello l'ordine è già visibile con l'etichetta
  «Prenotato fuori orario». Per non ricevere ordini neanche a sede chiusa si sospendono gli ordini con
  l'interruttore «Ordini aperti». *Rilascio:* prima `send-push`, poi la migrazione 0032, poi pannello e
  app clienti.
- **Tracciamento, notifiche, consenso e profilo (Blocco E):**
  - Nel dettaglio di un ordine «Consegnato al rider» compare il riquadro del rider, letto **solo** da
    `my_order_tracking` ogni 15 secondi mentre la schermata è visibile: riquadro solo testuale, **senza mappa** (decisions §30/§35): «Il rider ha un'altra consegna prima della tua» (il rider porta
    anche altri ordini: la sua posizione non si mostra), «Posizione non aggiornata», «Il rider è
    partito: la posizione apparirà a breve», «Posizione non aggiornata da N minuti» (oltre 2 minuti).
    Nessuna richiesta di tessere né chiave di mappe nell'app clienti.
  - **Notifiche:** il permesso si chiede al **primo avvio** (anche da ospite) e poi, finché manca, a
    **ogni avvio e a ogni accesso** di un utente registrato (una volta per avvio o accesso, mai a ogni
    schermata). Una pagina spiega «Le notifiche sono necessarie per ricevere aggiornamenti sui tuoi
    ordini» («Attiva le notifiche» / «Non ora»); se il telefono non mostra più la richiesta il pulsante
    è «Apri impostazioni». Dal profilo si vede lo stato. Toccando una notifica (anche ad app chiusa) si apre
    l'ordine o la promozione; con l'app aperta compare **solo** un banner interno (nulla nell'elenco notifiche del telefono) e
    l'ordine si aggiorna subito.
  - **Se le notifiche non arrivano:** *Altro → «Problemi con le notifiche?»* apre «Stato notifiche», con
    una riga verde o rossa per ogni passaggio (Firebase, permesso, codice del telefono, accesso,
    registrazione sul server, canali, promozioni accettate) e il codice dell'errore. «Riprova
    registrazione ora» ripete tutto; «Invia notifica di prova a me» (una al minuto) parte dopo 10
    secondi: esci dall'app e guarda l'elenco. **Il telefono riceve notifiche solo con un accesso
    eseguito**, e le **promozioni** solo se accettate su quel telefono (gli avvisi del locale no).
    *Rilascio della prova:* prima `send-push`, poi la migrazione 0031; senza, il pulsante dice «non è
    ancora disponibile».
  - **Promozioni (consenso):** il testo è in `apps/customer/assets/legal/informativa_marketing.md`
    (**segnaposto da confermare** con un professionista) e la prima riga ne dà la versione
    (`versione: marketing-2026-12-v1`). **Sul server `app.settings.marketing_policy_version` deve
    avere esattamente lo stesso valore** (sezione 5): `set_marketing_consent` accetta un «sì» solo con
    la versione in vigore, altrimenti l'app dice «L'informativa sulle promozioni è cambiata: aggiorna
    l'app…». Quando cambia il testo: nuova versione nel file, nuova build dell'app, poi lo stesso
    valore sul server. **Quando si sceglie** (§52): la schermata iniziale delle notifiche ha un interruttore
    separato «Voglio ricevere promozioni e offerte», **spento** e mai condizione per usare l'app o per le
    notifiche degli ordini; se è acceso, il consenso si registra dopo il permesso di sistema e dopo la
    registrazione del token (da ospite, al primo accesso). La scelta si propone **una sola volta** per
    telefono. Poi: nel menu *Altro* un pulsante giallo «Attiva le promo» compare **solo se le promozioni non
    sono attive** (apre la finestra con informativa e conferma esplicita; da ospite porta prima all'accesso);
    il **ritiro** sta nella riga discreta «Promozioni» in fondo al *Profilo*. **Concedere** richiede le
    notifiche attive, il **ritiro** è sempre possibile purché l'app legga il token del telefono.
    *Prova a mano:* telefono nuovo → primo avvio → interruttore spento + «Attiva le notifiche» (nessun
    consenso) / acceso (consenso dopo il permesso; controlla `consent_log` e `push_tokens.marketing_consent`).
  - **Profilo:** nome e telefono modificabili (email in sola lettura), «Scarica i miei dati» (file
    `i-miei-dati-hamburgeria.json` da `export_my_data`, con il foglio di condivisione; sul web si
    scarica), «Elimina account» solo per i clienti (si conferma scrivendo ELIMINA; il token push si
    ferma solo sul telefono, senza toccare il server: lo toglie la cascata dell'eliminazione, e se questa
    viene rifiutata il consenso resta; poi `delete_my_account`, uscita e pulizia di tutto ciò che l'app ha salvato sul
    telefono).
  - **iOS e `send-push` (A3, non fatto):** perché le notifiche arrivino sugli iPhone servono la
    chiave APNs (.p8) caricata in Firebase (app iOS `it.hamburgeria.app` nello stesso progetto),
    la capability Push Notifications e `Runner.entitlements` con `aps-environment` (Blocco F) e, in
    `send-push`, il blocco `apns` del piano A3 (`apns-expiration` = ora + scadenza del tipo,
    `apns-priority` 10/5, `apns-collapse-id` = tag, `apns-push-type: alert`, `aps.sound` per i tipi
    d'ordine, `thread-id` = canale, conteggio dei 4000 byte con `apns`). Senza, sugli iPhone le
    notifiche possono arrivare ma senza scadenza e priorità corrette.
- **Logo e colori provvisori:** il logo è un segnaposto testuale (`lib/brand.dart`, `BrandWordmark`),
  la palette è carbone e arancio (`lib/theme.dart`, `BrandColors`): si sostituiscono in un punto solo.

## 9d. App clienti: Firebase per Android

Serve perché le notifiche («Ordine accettato», «Il rider è vicino», le promozioni) arrivino sul
telefono dei clienti. **Senza questo passaggio l'app funziona lo stesso, ma senza notifiche.**
È gratis e si fa una volta sola, nello **stesso progetto Firebase** dell'app di gestione (sezione 6).

1. Apri <https://console.firebase.google.com> e scegli il progetto che usi già per l'app di gestione.
2. Clicca **Aggiungi app** e scegli l'icona di **Android**.
3. Come *nome del pacchetto* scrivi esattamente **`it.hamburgeria.app`** (è diverso da quello
   dell'app di gestione: non confonderli). Come soprannome scrivi «Hamburgeria Clienti». Gli altri
   campi si lasciano vuoti.
4. Scarica il file **`google-services.json`** e mettilo nella cartella `apps/customer/android/app/`.
   Il file **non va nel repository** (è già escluso da git): resta sul computer che costruisce l'app.
5. Ricostruisci l'app (comandi qui sotto). Finito: non serve nessuna nuova chiave per `send-push`,
   perché usa la stessa chiave dell'app di gestione (sezione 3).

**Come ricostruire l'app per Android** (con i due indirizzi del tuo Supabase, che sono pubblici):

```bash
export PATH=/opt/flutter/bin:$PATH
cd apps/customer
# prova su telefono collegato al computer
flutter build apk --debug --dart-define=SUPABASE_URL=https://<ref>.supabase.co --dart-define=SUPABASE_ANON_KEY=<anon-key>
# app da distribuire (serve la chiave di firma, sezione 9b e 9c)
flutter build apk --release --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
# pacchetto per il Play Store
flutter build appbundle --release --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
```

I file escono in `apps/customer/build/app/outputs/` (`flutter-apk/app-release.apk` e
`bundle/release/app-release.aab`). Senza la chiave di firma (`android/key.properties`, vedi 9b) la
costruzione «release» **si ferma con un messaggio**: è voluto, perché un'app firmata male non si
potrebbe più aggiornare. Solo per una prova sul tuo telefono, mai da distribuire, si può aggiungere
`--android-project-arg=allowDebugSigning=true`.

**Come capire se funziona:** dopo l'accesso dall'app compare una riga nella tabella `push_tokens` di
Supabase con `app = customer`; poi fai un ordine di prova e accettalo dal pannello: sul telefono
arriva «Ordine accettato».

## 9e. App clienti: iOS (cosa serve da te)

**Cosa c'è già:** la cartella `apps/customer/ios` è configurata (nome dell'app, identificativo
`it.hamburgeria.app`, collegamenti `hamburgeria://`, testo del permesso di posizione, notifiche in
background, capacità «Notifiche push»). Il workflow GitHub **«iOS build (prova senza firma)»**
(`.github/workflows/ios-build.yml`) si avvia **solo a mano** (GitHub → *Actions* → *iOS build* →
*Run workflow*) e controlla che l'app compili per iPhone. **Attenzione:** non produce un'app
installabile, e i minuti sui computer Mac di GitHub costano 10 volte quelli normali: avvialo solo
quando serve.

**Cosa serve da te** (nell'ordine in cui conviene farlo):

1. **Account Apple Developer**: 99 € l'anno, a nome tuo o della società. Per una società serve il
   **numero D-U-N-S** (gratuito, lo richiedi a Dun & Bradstreet tramite Apple) e l'approvazione di
   Apple può richiedere alcuni giorni.
2. **Identificativo dell'app** (*App ID*): sul sito Apple Developer → *Certificates, Identifiers &
   Profiles* → *Identifiers* → «+» → *App IDs* → identificativo **`it.hamburgeria.app`**, con la
   capacità **Push Notifications** attiva.
3. **Chiave per le notifiche (APNs)**: stesso sito → *Keys* → «+» → spunta *Apple Push Notifications
   service (APNs)* → scarica il file **`.p8`** (si scarica **una sola volta**: conservalo) e annota il
   *Key ID* e il *Team ID*.
4. **Firebase**: nello stesso progetto (sezione 9d) *Aggiungi app → iOS*, identificativo del pacchetto
   `it.hamburgeria.app`; scarica **`GoogleService-Info.plist`** e tienilo da parte (non va nel
   repository, è già escluso da git). Poi *Impostazioni progetto → Cloud Messaging → app iOS →
   Chiave di autenticazione APNs*: carica il file `.p8` con Key ID e Team ID.
5. **Chi compila e firma l'app per iPhone**: serve **o** un Mac con Xcode **o** un servizio in cloud
   (per esempio Codemagic, a pagamento a consumo). Da scegliere insieme: è la decisione che cambia
   di più i costi e i tempi. Chi compila deve poter **aggiungere
   `GoogleService-Info.plist` al progetto in Xcode** (passi qui sotto) e collegare l'account Apple per la
   firma.

   **Come si aggiunge `GoogleService-Info.plist` (chi ha il Mac, una volta sola):**
   1. Apri `apps/customer/ios/Runner.xcworkspace` con Xcode (il file `.xcworkspace`, non `.xcodeproj`).
   2. Nella colonna a sinistra clicca con il tasto destro sulla cartella **Runner** (quella con
      l'icona gialla) → **Add Files to "Runner"…**
   3. Scegli `GoogleService-Info.plist`. Nella finestra spunta **Copy items if needed** e, sotto
      «Add to targets», tieni la spunta su **Runner**. Premi **Add**.
   4. Controllo: clicca il progetto **Runner** in alto a sinistra → target **Runner** → scheda
      **Build Phases** → apri **Copy Bundle Resources**: nell'elenco deve esserci
      `GoogleService-Info.plist`. Se manca, premi «+» e aggiungilo.
   5. Il file resta fuori da git (è già escluso): va aggiunto in questo modo su ogni Mac o servizio di
      compilazione, che deve averlo prima di compilare.
   6. **Prova:** avvia l'app su un iPhone: nel registro (la console di Xcode) **non** deve comparire
      «Firebase non configurato o non disponibile». Se compare, il file non è nel progetto.
6. **TestFlight**: l'app firmata si carica su App Store Connect e si prova su iPhone veri con
   TestFlight, prima di pubblicarla.
7. **Scheda dell'App Store** (da confermare con un professionista dove indicato): nome, ID dell'app,
   descrizione, schermate, categoria, **indirizzo web dell'informativa privacy** (modello in
   `docs/legal/informativa-privacy.modello.html`) e le risposte della **«etichetta della privacy»**
   (*App Privacy*: dati raccolti come nome, telefono, email, indirizzo, posizione facoltativa,
   identificativi del dispositivo per le notifiche).

**Da sapere:** le notifiche sugli iPhone arrivano in modo corretto solo dopo due cose che oggi **non
sono ancora fatte**: la chiave APNs in Firebase (punto 4) e il blocco `apns` in `send-push` (scadenza,
priorità, suono: vedi l'ultimo punto di 9c). Fino ad allora, su iPhone, le notifiche possono arrivare ma
senza scadenza e priorità corrette. Nessuna di queste cose è stata provata su un iPhone vero: la prova
completa è nella lista di controllo qui sotto (sezione 11, «Blocco F»).

## 9f. Configurazione Supabase per l'app clienti

Va fatta nel progetto Supabase **prima** di dare l'app ai primi clienti veri. Si lavora dal sito
<https://supabase.com/dashboard> → il tuo progetto.

1. **Email di conferma e di recupero password** (*Authentication → Email* o *Sign In / Providers →
   Email*): **Confirm email** attivo; **lunghezza minima della password: 8**; protezione contro le
   password già finite in elenchi di furti di dati (*Prevent use of leaked passwords*) attiva, se il
   tuo piano la offre.
2. **Testi delle email** (*Authentication → Email Templates*): l'app chiede al cliente un **codice di
   6 cifre**, non un link. Quindi in «Confirm signup» e in «Reset password» il testo deve contenere
   `{{ .Token }}`. Esempio per **Confirm signup** (oggetto: «Il tuo codice per Mister D BigBurgers»):

   ```html
   <h2>Benvenuto da Mister D BigBurgers</h2>
   <p>Il tuo codice di conferma è:</p>
   <p style="font-size:28px;font-weight:bold;letter-spacing:4px">{{ .Token }}</p>
   <p>Scrivilo nell'app. Il codice scade tra un'ora. Se non hai chiesto tu di registrarti, ignora questa email.</p>
   ```

   Esempio per **Reset password** (oggetto: «Recupero password Mister D BigBurgers»):

   ```html
   <h2>Recupero della password</h2>
   <p>Il tuo codice è:</p>
   <p style="font-size:28px;font-weight:bold;letter-spacing:4px">{{ .Token }}</p>
   <p>Scrivilo nell'app per scegliere una nuova password. Scade tra un'ora. Se non l'hai chiesto tu, ignora questa email: la tua password non è cambiata.</p>
   ```

3. **Servizio di invio email (SMTP) — obbligatorio per i clienti veri.** Il servizio incluso in Supabase
   manda pochissime email l'ora e **solo agli indirizzi della tua squadra**: con quello nessun
   cliente riceverebbe il codice. Serve un fornitore (Resend, Brevo, Mailgun, Amazon SES… alcuni hanno
   un piano gratuito) e un indirizzo mittente del tuo dominio (per esempio `noreply@tuodominio.it`).
   Si inserisce in *Authentication → Emails → SMTP Settings* (*Enable custom SMTP*): mittente, nome
   del mittente («Mister D BigBurgers»), indirizzo del server, porta, utente e password che ti dà il
   fornitore. Il fornitore ti chiede anche di aggiungere alcuni record (SPF, DKIM) al tuo dominio:
   senza, le email finiscono nello spam. Dopo averlo attivato, in *Authentication → Rate Limits*
   alza il limite di email l'ora a un valore adatto al locale.
4. **Versione dell'informativa sulle promozioni.** Il valore sul server deve essere **identico** alla
   prima riga del file `apps/customer/assets/legal/informativa_marketing.md` (oggi
   `marketing-2026-12-v1`). Dal *SQL Editor* (o con Vault, sezione 5):

   ```sql
   alter database postgres set "app.settings.marketing_policy_version" = 'marketing-2026-12-v1';
   ```

   Se non coincide, l'app dice «L'informativa sulle promozioni è cambiata» e nessun consenso si
   registra. Quando il testo cambia: nuova versione nel file, nuova app, poi lo stesso valore qui.
5. **Aggiornamenti in tempo reale degli ordini** (Realtime su `orders`): è già attivo dalla
   migrazione 0004 (sezione 7); non devi fare nulla. L'app controlla comunque ogni 12 secondi.
6. **Due pagine pubbliche sul sito del locale**, richieste da Google Play e App Store: l'**informativa
   privacy** e la pagina **«come cancellare il tuo account»**. In `docs/legal/` ci sono due modelli
   (`informativa-privacy.modello.html` e `cancellazione-account.modello.html`) con i punti da
   completare evidenziati in giallo e un riquadro rosso in alto. **Sono bozze da far rivedere a un
   professionista**: non pubblicarle così come sono. Gli indirizzi finali vanno nelle schede dei due
   negozi di app.

## 9g. App rider («Mister D Rider», Fase 3)

App Android per i rider in `apps/rider` (package `it.hamburgeria.rider`, Android 7.0+/API 24, solo Android). **Stato:** accesso, controllo del ruolo, notifiche push e allarme «nuova consegna» (Blocco B); turno, consegne libere, presa, dettaglio con «Chiama il cliente» e «Apri in Google Maps», «Rilascia» (Blocco C); **consegna in corso con «Consegnata» (contanti o POS), «Segna come prossima» e condivisione della posizione col locale durante la consegna** (Blocco D). **Blocchi E, F e G fatti:** report di fine turno (nomi dei clienti, contanti e POS, condivisione come testo, ultimi 7 giorni), uscita e chiusura turno bloccate con una consegna in corso, profilo con informativa (segnaposto da far rivedere) e guida batteria; **niente «Scarica i miei dati»** (la RPC `export_my_data` non copre i rider), cancellazione dati = richiesta al locale (decisions §35). **Nessuna mappa** (decisions §30). Dalla migrazione **0026** il cliente non riceve **mai** le coordinate del rider né la direzione, solo «il rider è in viaggio» con l'ora dell'ultimo aggiornamento (decisions §36). **Nulla è stato provato su un telefono vero**: la checklist completa è nella sezione 11, blocco «App rider (Fase 3, Blocco F)», con il Passo 0 su Android 14. **Non unire in `main` e non distribuire l'APK ai rider prima dell'approvazione del titolare.**

**Creare un rider (Dashboard + SQL).** Nessuno diventa rider dall'app e **non c'è registrazione**. Dashboard → *Authentication → Users → Add user → Create new user* (email e password provvisoria; *Auto Confirm User*). Poi dal **SQL editor**:

```sql
update public.profiles
   set role = 'rider',
       location_id = (select id from public.locations where name = 'Lequile')
 where email = 'rider@esempio.it';

select email, role, location_id from public.profiles where role = 'rider';   -- controllo
```

**Primo accesso:** il rider apre l'app e tocca «Primo accesso o password dimenticata?»: riceve per email un **codice di 6 cifre** e sceglie la propria password (serve l'SMTP personalizzato della sezione 9f, altrimenti il limite di email di Supabase blocca l'invio). Un account con un ruolo diverso da `rider` vede «Questo account non è abilitato come rider», può solo uscire e **non registra alcun token push**.

**Firebase.** Nello **stesso progetto Firebase** delle altre app: *Impostazioni progetto → Le tue app → Aggiungi app → Android*, nome pacchetto **`it.hamburgeria.rider`** (nessuna chiave SHA obbligatoria per le push). Scarica `google-services.json` e mettilo in `apps/rider/android/app/`: **non va mai committato** (è nel `.gitignore`; `google-services.json.example` mostra il formato). Senza il file l'app si compila ma mostra «Notifiche non attive: non sentirai le nuove consegne».

**Compilare e firmare** (da `apps/rider`, con Flutter 3.50):

```bash
flutter pub get
flutter build apk --release \
  --dart-define=SUPABASE_URL=https://xxxx.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=...
```

La build di rilascio **si ferma senza `android/key.properties`** (nuovo keystore, diverso da quelli delle altre app; mai nel repository); solo per una prova locale: `--android-project-arg=allowDebugSigning=true`. Per la prova in debug: `flutter build apk --debug` con le stesse `--dart-define`.

**Impostazioni del telefono del rider:** consentire le notifiche (Android 13+), alzare il **volume della sveglia** (il canale «Nuove consegne» usa quel volume), togliere «Non disturbare» o consentire l'app, non attivare il risparmio batteria per l'app (*Impostazioni → App → Mister D Rider → Batteria → Nessuna limitazione*: su Xiaomi, Huawei, Samsung e simili è indispensabile, altrimenti Android può chiudere l'app anche durante una consegna). Posizione: **«Consenti solo mentre l'app è in uso»** e **«Posizione precisa»** attiva. Consigliato il caricatore in auto (il GPS consuma: stima da misurare, ordine del 5–10 % di batteria all'ora con schermo spento).

**Consegna in corso e posizione (Blocco D, decisions §34).**
- **«Consegnata»** apre una scheda con «Da incassare € X» e due pulsanti grandi **Contanti** / **POS**, nessuno già scelto; poi «Conferma». Non si scrive nessun importo: il server usa il totale dell'ordine (`complete_delivery(p_order_id, p_paid_with)`, 0011). Se la rete cade dopo l'invio l'app rilegge le consegne e dice com'è finita (registrata, annullata o riassegnata dal locale, già chiusa); ripetere è sicuro.
- **«Segna come prossima»**: con più consegne in corso la posizione si invia **solo** per quella corrente (la prima presa, o quella scelta); gli altri clienti non ricevono nulla (il server, §20.1, non dà comunque la posizione a un cliente se il rider ha altre consegne).
- **Posizione:** solo con **turno aperto e una consegna in corso**, al massimo **una ogni 5 s**, almeno **una ogni 30 s anche da fermo**, mai posizioni più vecchie di 60 s, nessuna coda (senza rete si scarta e, dopo 5 tentativi falliti, si riprova ogni 30 s con l'avviso «Posizione non inviata»). Parte **solo da un tocco** con l'app aperta (la presa, o «Condividi la posizione» nel riquadro) e **si ferma** a consegna conclusa, rilasciata o annullata, a turno chiuso, all'uscita o al cambio di account, se il permesso viene tolto o la posizione spenta. Mentre condivide c'è la notifica fissa **«Consegna in corso — La tua posizione è condivisa con il locale»** (servizio in primo piano di tipo `location`, plugin `geolocator`). Permesso chiesto: solo «mentre usi l'app»; **mai** `ACCESS_BACKGROUND_LOCATION`. Sul telefono non si salva nessuna posizione e nei log non compaiono coordinate.
- **Prima volta:** informativa breve sulla posizione (**testo provvisorio da confermare**, una volta per account e a ogni nuova versione), poi la spiegazione e la richiesta di Android. Chi sceglie «Non ora» o nega il permesso **può consegnare lo stesso**: resta il riquadro «Posizione non condivisa: il locale non vede dove sei» e il cliente non riceve nessuna posizione.
- **Se Android chiude l'app** (batteria, memoria) la condivisione si ferma: alla riapertura il riquadro dice «Condivisione ferma: tocca per riprendere» (Android 14 non permette di farla ripartire da sola).
- **Passo 0 (da fare sul telefono, prima di usarla sul serio):** procedura in `apps/rider/README.md`, «Passo 0». Se fallisce si passa al ripiego `flutter_foreground_task` (decisions §34), **non** al permesso «sempre».

**Allarme:** canale `new_deliveries_v1`, sirena di 45 s a tre toni (1,8 / 2,4 / 3 kHz) diversa da quella dello staff, `res/raw/new_delivery_alarm_v1.wav` generato da `scripts/gen-delivery-alarm.py`. Con l'app aperta suona un allarme equivalente (ciclo, banner «Vedi» / «Silenzia», al massimo 45 s). Il server rinvia ogni `unclaimed_reminder_seconds` (**imposta 40**, ripiego 40; deve restare sotto la durata della sirena) finché la consegna è libera.

**Cosa vede il cliente (migrazione 0026, decisions §36).** `my_order_tracking` restituisce stato, tipo, orario promesso, destinazione (l'indirizzo del cliente stesso), `reason` e, quando il rider ha **solo** quella consegna e una posizione recente (≤ 5 minuti), `rider: {recorded_at}`: **nessuna** latitudine, longitudine, accuratezza o direzione. Un cliente che chiamasse la RPC a mano non può quindi seguire il rider. L'app clienti mostra il riquadro testuale («Il rider è in viaggio verso di te», «Ultimo aggiornamento alle 20:14»). Le coordinate del rider restano leggibili solo da lui, dallo staff della sede e dall'admin. La 0019 era già installata sul progetto vero: la 0026 la ridefinisce (`create or replace`, stessa firma e stessi privilegi) senza toccarla. **L'informativa e l'avviso breve dei rider dicono «il server non manda mai le coordinate al cliente»: è vero solo dopo `db push` di 0026, quindi 0026 va installata prima di distribuire l'APK.**

**Limite noto: la sirena non si ferma sugli altri telefoni (decisions §36, MD-2).** Quando un rider prende la consegna, gli altri non ricevono nulla che tolga la notifica: la sirena finisce da sola (45 s al massimo), i rinvii smettono perché il server li ferma quando l'ordine non è più `pronto`, ma **«Nuova consegna disponibile» resta nella tendina** finché non si tocca o si scorre via, anche per chi l'ha presa. Scelta del titolare: nessun avviso «consegna presa» (richiederebbe un messaggio dati con cancellazione per tag, codice Kotlin e un nuovo tipo di avviso: vedi «Possibili miglioramenti»). Se un rider tocca la notifica di una consegna già presa, l'app mostra l'elenco aggiornato e il tentativo di presa riceve «già presa».

**Cancellare un rider (cosa fa l'admin).** Nessuna schermata: si usa la Dashboard e, se serve, l'SQL editor.
1. **Prima di cancellare:** nel pannello (pagina Rider) *chiudi il turno* del rider e *rilascia* le sue consegne in corso (tornano `pronto`; le prende un altro rider). Se non lo fai il sistema chiude comunque il turno al momento della cancellazione, ma le consegne in corso restano `in_consegna` senza rider finché lo staff non le rilascia.
2. **Se il rider chiede una copia dei suoi dati**, estraila **prima** (dopo il suo nome non c'è più). Modello di query, **senza nomi dei clienti**:
```sql
select s.id as turno, s.started_at, s.ended_at, l.name as sede
  from public.rider_shifts s join public.locations l on l.id = s.location_id
 where s.rider_id = (select id from public.profiles where email = 'rider@esempio.it')
 order by s.started_at;
select o.id as ordine, o.rider_claimed_at as presa, o.delivered_at as consegnata, o.status, o.total, o.paid_with
  from public.orders o
 where o.rider_id = (select id from public.profiles where email = 'rider@esempio.it')
 order by o.rider_claimed_at;
select e.kind, e.at, e.order_id from public.rider_events e
 where e.rider_id = (select id from public.profiles where email = 'rider@esempio.it') order by e.at;
```
3. **Cancella:** Dashboard → *Authentication → Users* → i tre puntini del rider → *Delete user*. (Non basta cambiargli il ruolo: cambiare ruolo o sede cancella solo i suoi token push.)
4. **Cosa viene cancellato** (provato in `20_rider_app.sql`, che scandisce tutte le tabelle di `public` e `auth`): account, profilo (nome, telefono, email), token push, posizioni, coda delle notifiche e registro dei consensi. **Cosa resta, senza il suo nome:** i turni (`rider_shifts.rider_id` nullo), le consegne (`orders.rider_id` nullo) e gli eventi (`rider_events`), perché servono alla contabilità e ai report del locale. **Cosa il test non vede:** `auth.audit_log_entries` (id ed email nel payload), i log di autenticazione, delle API e di Postgres della piattaforma e i backup/PITR conservano i dati per la loro durata: va scritto nell'informativa dei rider (già nel modello).
5. **Controlla** dopo: `select count(*) from auth.users where email = 'rider@esempio.it';` → 0; il turno non risulta più aperto nella pagina Rider.

**Distribuzione dell'APK e Google Play.** Per ora l'app **non** va su Google Play: si manda il file `app-release.apk` ai rider (WhatsApp, link privato, chiavetta). Il rider deve abilitare «Installa app sconosciute» per l'app da cui lo apre, e la prima volta Google Play Protect può chiedere una conferma («Installa comunque»). Per **aggiornare** basta installare il nuovo APK sopra il vecchio: deve avere la **stessa chiave di firma** (la copia di sicurezza del keystore è indispensabile: se si perde, i rider devono disinstallare e reinstallare) e un `versionCode` più alto. L'APK debug (circa 200 MB) è solo per le prove. Se un giorno servirà Google Play: account sviluppatore, dichiarazione del **servizio in primo piano di tipo posizione** e video dimostrativo, scheda «Sicurezza dei dati» (posizione precisa, raccolta e condivisione con il locale, cancellazione), indirizzo pubblico dell'informativa (modello `docs/legal/informativa-rider.modello.html`, riletto da un professionista) e della pagina di cancellazione account, test chiuso prima della produzione. È un lavoro a parte, non fatto.

### Requisiti dell'allarme del rider da mantenere nelle versioni future

**Ogni modifica all'app rider (`apps/rider`) o a `send-push` deve conservare questi requisiti** (motivazioni: `docs/superpowers/decisions.md` §31.2 e §32):

1. **Sirena continua di ~45 s** (40–50 s), mono 22,05 kHz 16 bit, picco ≈ -1 dBFS, senza silenzi lunghi, generata da `scripts/gen-delivery-alarm.py`, **diversa** da quella dello staff.
2. **Ripetuta finché la consegna è libera:** `unclaimed_reminder_seconds` = 40, minore della durata del suono; stesso tag `delivery_<id>`, mai «avvisa una sola volta» né notifica silenziosa.
3. **Canale d'allarme** (`USAGE_ALARM`, importanza massima, vibrazione lunga e ripetitiva, luci); nuovo suono o nuova importanza = **nuovo id di canale**, i vecchi suoni restano in `keep.xml`.
4. **Notifica sempre visibile** (`VISIBILITY_PUBLIC`), priorità FCM alta.
5. **Canale e suono coincidenti** in `RiderApplication.kt`, `AndroidManifest.xml` e `push_templates.ts`.
6. **Allarme equivalente con l'app aperta** (ciclo, banner, massimo 45 s, «Silenzia»).
7. **Nessun materiale con copyright.**

Li verificano `apps/rider/test/android_channel_consistency_test.dart` e `supabase/functions/_shared/push_templates_test.ts`.

### Possibili miglioramenti (non implementati)

- **«Consegna presa» sugli altri telefoni** (decisions §36, MD-2): oggi la notifica resta nella tendina anche dopo che un altro rider ha preso la consegna e la sirena finisce da sola. Per toglierla servirebbe un messaggio **solo dati** con lo stesso tag `delivery_<id>`, gestito da codice Kotlin (`FirebaseMessagingService`) che cancella la notifica e ferma il suono, oppure un avviso `delivery_taken` sul canale `deliveries` che la sostituisce. Decisione del titolare: per ora no.
- **Scelta del civico dopo la presa** (domanda aperta 5 del piano): nome e via prima, civico dopo.
- **«Scarica i miei dati» per i rider:** serve una RPC lato server (la `export_my_data` copre solo i clienti).
- **Pagina delle licenze** nell'app rider (come per le altre app, punto aperto mn-5 della Fase 2).
- **Comportamento offline voluto** (decisions §35): senza rete l'app non salva nulla sul telefono; con la rete assente all'avvio non si può leggere il profilo e quindi l'uscita non è bloccata dalla guardia «consegna in corso» (il rider non resta mai intrappolato; la posizione non era comunque partita).

## 9h. Email vere con la casella Tophost (SMTP personalizzato)

**Perché:** senza un SMTP proprio Supabase manda poche email e solo a certi indirizzi: i codici di conferma di clienti, rider e il recupero password dello staff non arrivano. Scelta del titolare (2026-12-22): usare la casella del dominio su Tophost, con un **alias dedicato** per le email dell'app (es. `ordini@misterdlecce.it`). Ripiego se i limiti di Tophost sono stretti: Brevo, piano gratuito da 300 email al giorno, con verifica del dominio (record SPF/DKIM nel DNS).

1. **Tophost:** crea l'alias (es. `ordini@misterdlecce.it`) che inoltra alla casella `info@misterdlecce.it`. Chiedi al supporto quante email **in uscita all'ora** permette la casella e se si può inviare **con un alias come mittente** (altrimenti crea una vera casella `ordini@`). Server in uscita secondo la guida Tophost: `mail.tophost.it`, SSL, porta **587** (se non va, prova 465).
2. **Supabase** → *Authentication → Emails → SMTP Settings* → attiva *Enable custom SMTP*: *Sender email* = l'alias; *Sender name* = «Mister D BigBurgers»; *Host* = `mail.tophost.it`; *Port* = 587; *Username* = l'indirizzo completo della casella che si autentica; *Password* = la password di quella casella (**la inserisci solo tu, nel pannello di Supabase: mai in chat né nel repository**).
3. **Modelli email** (*Authentication → Emails → Templates*): in *Confirm signup*, *Magic link* e *Reset password* il corpo deve contenere **`{{ .Token }}`** (il codice di 6 cifre), non solo il link.
4. **Limite di Supabase** (*Authentication → Rate Limits*): alza «Rate limit for sending emails» a un valore sotto il limite orario di Tophost.
5. **Prova:** dall'app clienti registra un indirizzo tuo (anche Gmail) e controlla che il codice arrivi **e non finisca nello spam**; poi prova «Password dimenticata?» dell'app staff e il primo accesso del rider.
6. **Se finisce nello spam:** chiedi a Tophost di controllare SPF e DKIM del dominio.

## 10. Note operative

- **Tablet:** fuso orario `Europe/Rome`; si usa l'app Android (sezione 9b). In alternativa resta il
  pannello web in Chrome con la scheda sempre aperta e un clic su «Attiva audio» dopo ogni apertura (i
  browser bloccano l'audio automatico): senza app nativa le push FCM non arrivano al tablet.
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

Niente di questo è stato eseguito: l'ambiente di sviluppo non ha Supabase, Docker, Firebase né un dispositivo Android (le APK sono state solo compilate).

**Database e API**
- [ ] `supabase db push` termina senza errori su **Postgres 17 hosted** (le migrazioni sono state provate solo sulla 16) e `major_version` in `config.toml` coincide con `show server_version;`.
- [ ] Il filtro `.or(...)` di PostgREST usato dal pannello sugli ordini (non finali o creati nelle ultime 24 h) restituisce le righe giuste, sia come staff sia come admin.
- [ ] RLS con **JWT veri** (accedi come utenti reali nella web app o via REST): lo staff di Lequile non vede gli ordini di Lecce; un cliente vede solo i propri; un cliente che chiama `accept_order`, `save_product` o `set_orders_enabled` riceve `forbidden`; `anon` non legge ordini né profili.
- [ ] Grant di `service_role` (ridotti al minimo in 0016): con la service role key `claim_outbox_batch`, `finish_outbox`, `fail_outbox`, `enqueue_unseen_order_reminders`, `select token … from push_tokens` (anche con il filtro `marketing_consent`) e `select status from orders` funzionano; `select phone from orders` e `select * from profiles` danno *permission denied*. Nessun altro strumento usa la service role key (Dashboard e SQL editor usano `postgres`).
- [ ] Bucket `promo-images`: esiste, è pubblico (l'URL pubblico di un'immagine si apre senza accesso), l'admin carica dal pannello, uno staff o un cliente riceve un errore di permesso; dimensione massima 2 MB, solo jpeg/png/webp.
- [ ] Foto dal tablet (app staff, account admin): in «Nuova novità» e «Nuova promozione» il riquadro «Scegli foto» apre la galleria; una foto sotto 2 MB si carica e compare in anteprima (dritta, anche se verticale); una foto grande della fotocamera dà «Immagine troppo grande»; annullando la galleria non cambia nulla.
- [ ] Foto grande dal tablet (§48): scegli una foto appena scattata con la fotocamera (> 2 MB, anche verticale): compare «Sto preparando la foto…», poi si carica e l'anteprima è dritta (non ruotata); una foto piccola resta com'è; un file danneggiato dà «Non riesco a leggere la foto».
- [ ] Foto prodotto dal tablet (§50, account admin): Menu → modifica prodotto → «Scegli foto» apre la galleria (non c'è più il campo «URL immagine»); dopo la scelta compare l'anteprima con «Cambia foto» e «Rimuovi», **Salva** resta spento durante «Sto preparando la foto…»/«Caricamento…»; dopo il salvataggio la foto si vede nell'app clienti (menu e scheda). Un prodotto con vecchio indirizzo web mostra l'anteprima e lo conserva finché non si cambia o toglie la foto.
- [ ] Novità con foto → «Invia come notifica»: arriva al dispositivo con consenso, con la foto, e il tocco apre la novità.
- [ ] Promozione con prodotto (§49, app staff + app clienti): in «Nuova promozione» → «Al tocco apre: Un prodotto» → scrivi «big» nel campo di ricerca: l'elenco mostra «Nome — Categoria (Sede)»; scegli un prodotto di Lecce → compare «A Lecce non si può ordinare dall'app…»; salva e invia: nella riga si legge «Apre: <nome prodotto>». Sul telefono cliente la promozione ha il pulsante «Ordina ora» (prodotto di Lequile) o «Vedi il prodotto» (Lecce); con un carrello di un'altra sede compare «Svuotare il carrello?».
- [ ] Promozioni: anteprima e invio di una promozione di prova a due dispositivi (uno con consenso e uno senza: arriva solo al primo), seconda promozione nello stesso giorno → avviso «già raggiunti» e «Invia comunque»; un avviso informativo arriva a entrambi (canale `info`); una campagna programmata parte all'orario (job `campaign-batches`); una promozione con immagine la mostra (secret `PROMO_IMAGES_BASE_URL` e `app.settings.promo_images_base_url` uguali).
- [ ] Clienti: da admin il cruscotto si apre e i numeri tornano con gli ordini di prova; da staff la voce «Clienti» non c'è. Promozione a un segmento con due clienti di prova, uno con consenso e uno senza: «Destinatari: 1 (con consenso)» e arriva solo al primo.
- [ ] Privilegi di default: `select defaclrole::regrole, defaclobjtype, defaclacl from pg_default_acl where defaclnamespace = 'public'::regnamespace;` non mostra `service_role` (se compare per `supabase_admin` il ruolo delle migrazioni non ha potuto toglierlo: le migrazioni future revocano a mano, vedi 0016).
- [ ] Rilascio forzato: lo staff rilascia una consegna presa da un rider → il rider riceve «Consegna riassegnata»; il rilascio fatto dal rider stesso non manda nulla.
- [ ] `supabase db push` applica **ogni file in una transazione propria**: `0009_rider_role.sql` aggiunge il valore `rider` all'enum e `0010` lo usa (in un'unica transazione fallirebbe con `unsafe use of new value`).
- [ ] `handle_new_user`: un utente creato dalla Dashboard (*Add user*) ottiene il profilo `customer` con email e nome.
- [ ] Due sessioni che riscattano **lo stesso premio** nello stesso istante (due client con lo stesso utente e punti per uno solo): una sola riesce, l'altra riceve `insufficient_points`.
- [ ] Il seed non fa danni se rieseguito (`select count(*) from public.products;` invariato).

**Prima e dopo il `db push` (sequenza di rilascio)**
1. [ ] Prerequisiti: progetto UE, password del database custodita, `supabase@2`, `supabase link --project-ref <ref>`; `select version();` e `major_version` di `config.toml` allineati (le migrazioni sono provate solo sulla 16).
2. [ ] **Backup prima di toccare lo schema**, anche sul progetto di prova se ha già dati: `supabase db dump -f backup-schema.sql` e `supabase db dump --data-only -f backup-data.sql` (conservali fuori dal repository: contengono dati personali), oppure verifica che il backup giornaliero del piano copra la data.
3. [ ] Estensioni: `pg_cron`, `pg_net` (e Vault, di solito già attivo) dalla Dashboard; `select extname, extversion from pg_extension;`.
4. [ ] Secrets della funzione: `FIREBASE_SERVICE_ACCOUNT`, `WEBHOOK_SECRET`, `PROMO_IMAGES_BASE_URL` (sezione 3).
5. [ ] `supabase functions deploy send-push` **prima** delle migrazioni (anche per 0024–0026: la nuova `send-push` conosce i rinvii e i tag dei rider); subito dopo `curl -X POST https://<ref>.supabase.co/functions/v1/send-push` senza header deve rispondere 401.
6. [ ] `supabase db push` (applica 0001…0026, ciascuna nella propria transazione), poi `supabase migration list`: locale e remoto coincidono fino a 0026 (prima di 0024/0025 il controllo delle consegne `pronto` vecchie, sezione 5; 0026 ridefinisce `my_order_tracking` senza coordinate del rider e **non** va saltata: l'informativa dei rider la dà per installata). **Ordine di rilascio delle zone:** prima 0021, poi un'app clienti che invia `p_zone_id`, solo dopo `supabase/menu/lequile_zone_consegna.sql` (con le zone attive una consegna senza zona riceve `invalid_zone`; lo script va eseguito una volta: rieseguirlo cancella le zone create a mano e riattiva quelle sospese). Dal SQL editor, `supabase/menu/lequile_zone_consegna.sql` (zone e orario di consegna di Lequile) e controllare con un ordine di prova: Lequile 8 € → `below_minimum`, 10 € → consegna 3 €, «Altro comune» → 5 € con minimo 20 €, consegna programmata alle 19:15 → `delivery_closed`, «prima possibile» alle 19:00 → accettato (arrivo 19:30), alle 22:50 → `delivery_closed`, asporto alle 19:00 → accettato.
7. [ ] Impostazioni (sezione 5): `functions_url`, `webhook_secret`, `promo_images_base_url`, `marketing_policy_version` (ed eventualmente `unseen_reminder_seconds`) con `alter database`; se è negato, gli stessi nomi in **Vault**. Con `alter database` i valori valgono per le nuove connessioni: riavvia il progetto (*Settings → General → Restart*) prima di provare le immagini delle campagne.
8. [ ] Job: `select public.schedule_push_jobs(); select public.schedule_rider_location_jobs(); select public.schedule_campaign_jobs(); select public.schedule_rider_alert_jobs();` (idempotenti).
9. [ ] Seed, una volta sola; poi utenti admin, staff e un rider di prova con i ruoli assegnati via SQL (sezione 8).
10. [ ] Pannello (web e APK) compilato con `SUPABASE_URL`, `SUPABASE_ANON_KEY` ed eventualmente `MAP_TILE_URL`/`MAP_TILE_ATTRIBUTION`, **dopo** il `db push` (un pannello nuovo su un database vecchio non ha le pagine Promozioni e Rider funzionanti).
11. [ ] **App rider e app clienti, per ultime:** l'APK del rider (`apps/rider`, sezione 9g, firmato con la sua chiave) si compila e si distribuisce **solo dopo** `send-push` (passo 5), `db push` fino a 0026 (passo 6), le impostazioni e i job (passi 7–8) e un rider di prova (passo 9). Ordine completo: **`send-push` → `db push` (0024, 0025, 0026) → app** (pannello, app clienti, app rider). L'app clienti già in uso continua a funzionare con la 0026 (legge solo `reason` e l'ora dell'ultimo aggiornamento).
- [ ] **Se `db push` si ferma a metà:** ogni file riuscito resta applicato (registrato in `supabase_migrations.schema_migrations`), quello fallito è annullato per intero. Leggi l'errore, correggi la causa (o il file, se non è mai stato applicato altrove) e rilancia `supabase db push`, che riprende dal file fallito. **Mai `supabase db reset` su un progetto con dati: si corregge in avanti.** Punti dove un errore è plausibile sul progetto reale: 0010 (`drop constraint profiles_check`, se il vincolo è stato toccato a mano), 0015 (bucket e policy su `storage.objects`: se il ruolo delle migrazioni non può crearli, creali dalla Dashboard e rendi tollerante la chiamata prima di rilanciare), 0004/0013 (`alter publication supabase_realtime`). Finché `migration list` non arriva a 0018 **non usare la pagina Promozioni** (fra 0015 e 0016 manca `fail_outbox`). Per tornare davvero indietro (non ci sono migrazioni «down»): progetto di prova → ricrealo; con dati → ripristina il dump del passo 2 (o il backup giornaliero/PITR) in un progetto nuovo e ridistribuisci la `send-push` della versione precedente. Il valore `rider` dell'enum (0009) non si toglie ed è innocuo.
- [ ] Dopo l'installazione: `select jobname, schedule, active from cron.job;` → 6 job; dopo 2–3 minuti `select status, return_message from cron.job_run_details order by start_time desc limit 20;` senza errori.
- [ ] pg_net: dopo un ordine di prova `select id, status_code, error_msg from net._http_response order by id desc limit 5;` mostra 200 da `send-push` (non 401/404).
- [ ] Vault (se usato): `select name from vault.secrets order by name;` (solo i nomi), poi `select public.request_push_drain('test');` dallo SQL editor restituisce `true`.
- [ ] Storage: `select id, public, file_size_limit, allowed_mime_types from storage.buckets where id = 'promo-images';` → `true`, 2097152, i 3 tipi; `select policyname from pg_policies where tablename = 'objects' and policyname like 'promo_images%';` → 4 righe.
- [ ] Realtime: `select tablename from pg_publication_tables where pubname = 'supabase_realtime';` contiene `orders` e `rider_locations`.
- [ ] **`delete_my_account` cancella davvero da `auth.users`** (Fase 2): con un cliente di prova senza ordini aperti, chiamare la RPC con il suo JWT; poi da SQL editor `select count(*) from auth.users where id = '<id>'` → 0, profilo, token, punti e consensi spariti, ordini con nome/telefono/indirizzo/note vuoti. Se la chiamata risponde `account_deletion_unavailable` (il ruolo `postgres` del progetto ospitato non può cancellare da `auth.users`: il 42501 viene tradotto) **nulla è stato modificato** (una sola transazione): si costruisce il ripiego del piano (Edge Function `delete-account` che chiama `anonymize_customer_orders`, ripetibile, e poi `auth.admin.deleteUser`). Verificare anche che `export_my_data` riporti `registered_at` (lettura di `auth.users.created_at`; se non leggibile vale null).
- [ ] **Realtime `orders` per il cliente** (Fase 2): un cliente con JWT vero abbonato a `orders` con filtro `user_id=eq.<id>` riceve gli UPDATE dei propri ordini e nessun evento di altri; l'evento contiene la riga intera (anche `rider_id`, rischio accettato: l'app lo scarta e rilegge con `my_order`).
- [ ] `set_marketing_consent` dall'app (o via REST con JWT vero) con la versione uguale a `marketing_policy_version` scrive in `consent_log` la versione passata; con un'altra versione risponde `invalid_policy_version`; `register_push_token(..., true)` risponde `invalid_request` e un `PATCH /rest/v1/push_tokens` su `marketing_consent` è negato (42501).
- [ ] RPC con JWT veri: `location_riders()` come staff di Lequile restituisce solo i rider di Lequile (solo id, nome e sede), come cliente `forbidden`; `close_rider_shift` come staff di un'altra sede `forbidden`.

**Pannello Fase 1b (promozioni, rider, mappa)**
- [ ] Pagina **Rider** con utenti reali: lo staff di Lequile vede solo turni, consegne e **nomi** (`location_riders()`) dei rider di Lequile; l'admin vede tutte le sedi e filtra per sede; i turni chiusi degli ultimi 7 giorni compaiono (filtro `.or(ended_at.is.null,started_at.gte."…Z")`); «Rilascia consegna» e «Chiudi turno» funzionano con la conferma e il turno chiuso è quello mostrato.
- [ ] Realtime su `rider_locations` e `orders` ricevuto dallo staff (posizione inserita via SQL o con l'app rider quando ci sarà → marker spostato sulla Mappa entro pochi secondi); spegnendo la rete il polling di riserva aggiorna; passando a un'altra sezione e tornando non si accumulano richieste (pannello del browser → Rete).
- [ ] **CSV** del report aperto davvero in **Excel e LibreOffice in italiano**: colonne separate da `;`, accenti e `€` corretti, una cella `=1+1` (nome cliente di prova) mostrata come testo.
- [ ] Salvataggio del file: sul **web** parte un download; sul **tablet Android** si apre «Salva come» di sistema e il file finisce nella cartella scelta, senza richieste di permessi; l'esito compare nella finestra del report.
- [ ] **Mappa** con un `MAP_TILE_URL` reale (chiave limitata al dominio del pannello o all'app): tessere, marker, attribuzione «© OpenStreetMap contributors» e quella del fornitore; con una chiave sbagliata compare «La mappa non si carica…»; senza variabile compare l'avviso con l'elenco e i link a Google Maps.
- [ ] **Immagine dal pannello web**: caricamento nel bucket (CORS e Storage) come admin, anteprima nella finestra, salvataggio della bozza, immagine visibile nella notifica su un dispositivo; senza `promo_images_base_url` compare «Le immagini delle promozioni non sono configurate».
- [ ] Promozioni: un invio con più di 500 destinatari (o una programmata) passa da «In invio»/«Programmata» a «Inviata» senza ricaricare la pagina (ricarico ogni 20 s) e senza falsi «sembra fermo».

**Pannello**
- [ ] Realtime: un ordine creato da un client compare nel pannello entro pochi secondi, senza ricaricare.
- [ ] Audio: dopo il clic su «Attiva audio» l'avviso suona ogni 10 s finché c'è un ordine `nuovo`, anche se si è nella sezione Menu.
- [ ] Il rinnovo automatico del token di accesso (attendi oltre `jwt_expiry`, 1 ora) **non** ricarica né azzera il pannello.
- [ ] Orario promesso dopo la mezzanotte (accettazione alle 23:50 con orario 00:20 → «Pronto domani alle 00:20») e per ordini programmati nei giorni successivi (si risolve sul giorno dell'ordine).
- [ ] Tablet condiviso: accedere con due utenti staff sullo stesso dispositivo sposta il token e i destinatari dei nuovi ordini seguono chi ha acceduto per ultimo; il cambio account non lascia messaggi al vecchio utente.

**Push e job**
- [ ] `select jobname, schedule, active from cron.job;` mostra i quattro job di 0007 più `rider-locations-cleanup` e `campaign-batches`; dopo qualche minuto `select status, return_message from cron.job_run_details order by start_time desc limit 10;` non mostra errori.
- [ ] `send-push` risponde **401** con `curl -X POST https://<ref>.supabase.co/functions/v1/send-push` (senza header) e con un header sbagliato, 405 con GET, e **401 anche con il secret `WEBHOOK_SECRET` non impostato** (provalo su un progetto di prova o rimuovendolo temporaneamente).
- [ ] Con header corretto e senza messaggi in coda risponde 200 `{"claimed":0,...}`; con `FIREBASE_SERVICE_ACCOUNT` assente risponde 500 `server_misconfigured`.
- [ ] Le push **arrivano davvero su un tablet Android**: nuovo ordine, rinvio «ordine non visto» dopo la soglia a sede aperta, tocco sulla notifica che apre l'ordine (vedi anche la checklist del tablet nella sezione 9b).
- [ ] Se nei log di `send-push` compare `circuit breaker open`, controlla progetto Firebase e `FIREBASE_SERVICE_ACCOUNT` (deve essere lo stesso progetto del `google-services.json` dell'app).
- [ ] Un token non valido viene cancellato da `send-push` (`UNREGISTERED`) e un guasto transitorio di FCM porta a un ritento (`attempts`, `next_attempt_at` in `notifications_outbox`).
- [ ] Un ordine creato con `app.settings.*` vuote non dà errori e il messaggio resta in coda fino alla configurazione.

**App rider (Fase 3, Blocco D): consegna in corso e posizione, da fare con il titolare su un telefono Android 14**
- [ ] **Passo 0** (`apps/rider/README.md`): con Google Maps davanti e lo schermo spento per 15 minuti, la posizione continua ad arrivare in `rider_locations` (pannello → Mappa, o `select order_id, recorded_at from public.rider_locations;` ogni minuto: `recorded_at` avanza, mai più di ~30 s fra due righe). Se si ferma: annotare marca e modello, dopo quanti minuti, impostazione della batteria; ripiego `flutter_foreground_task` (decisions §34).
- [ ] La notifica fissa «Consegna in corso — La tua posizione è condivisa con il locale» compare alla presa e **sparisce** a «Consegnata», a «Rilascia», quando lo staff annulla o riassegna la consegna, a turno chiuso dal pannello e all'uscita dall'account.
- [ ] Permesso: alla prima presa compaiono l'informativa breve e la richiesta di Android con **solo** «Mentre usi l'app» / «Solo questa volta» / «Non consentire» (mai «Consenti sempre»). Con «Non consentire» si può comunque chiudere la consegna e il riquadro lo dice; nel pannello non compare la posizione. Con «Posizione approssimata» compare l'avviso.
- [ ] «Consegnata» con **Contanti** e con **POS**: nel report di turno del pannello compare il pagamento giusto; doppio tocco su «Conferma» = una sola consegna chiusa; in modalità aereo dopo il tocco l'app non dice «registrata» se non lo è.
- [ ] Due consegne insieme: nel pannello la posizione arriva solo per la «Prossima»; «Segna come prossima» sull'altra sposta l'invio; il cliente della seconda vede «Il rider ha un'altra consegna prima della tua».
- [ ] Manifesto dell'APK installato (`aapt2 dump xmltree --file AndroidManifest.xml app-release.apk`): niente `ACCESS_BACKGROUND_LOCATION`; servizio `com.baseflow.geolocator.GeolocatorLocationService` con `foregroundServiceType` `location`.
- [ ] Batteria: 2 ore con una consegna di prova in corso, schermo spento e Google Maps davanti: annotare la percentuale prima e dopo.

**App clienti (Fase 2, Blocco B)**
- [ ] Modelli email «Confirm signup» e «Reset password» con `{{ .Token }}` (§9c): la registrazione dall'app riceve un codice di 6 cifre, lo accetta e l'utente risulta collegato; il recupero password con codice imposta la nuova password.
- [ ] Registrazione con un'email già confermata → «Questa email è già registrata…»; recupero con un'email inesistente → stesso messaggio neutro di un'email esistente.
- [ ] `profiles.full_name` e `profiles.phone` del nuovo cliente valorizzati dai metadati (`handle_new_user`).
- [ ] App clienti Android con il `google-services.json` di `it.hamburgeria.app`: dopo l'accesso compare una riga in `push_tokens` con `app = 'customer'` e `marketing_consent = false`; «Esci» la cancella prima dell'uscita.
- [ ] Impostazioni di Android → app «Mister D BigBurgers» → Notifiche: canali «Ordini», «Promozioni», «Avvisi del locale».
- [ ] Un collegamento `hamburgeria://menu` aperto da un'altra app (es. `adb shell am start -a android.intent.action.VIEW -d "hamburgeria://menu"`) apre il menu; un collegamento non valido apre la home.

**App clienti (Fase 2, Blocco C)**
- [ ] Home da ospite: banner «Registrati…», sede Lequile scelta la prima volta con indirizzo e stato giusti per l'ora di Roma (es. alle 20:00 «Aperto ora · chiude alle 00:30», alle 15:00 «Chiuso: apre alle 18:00»); «Orari» mostra 18:00–00:30 e le consegne 19:30–23:15. Scelta Lecce, chiudendo e riaprendo l'app resta Lecce.
- [ ] Lecce: «Solo consultazione» in home, nel menu e nella scheda prodotto, nessun pulsante «Aggiungi»; Lequile con `orders_enabled = false` (UPDATE di prova, poi ripristino): «Ordini sospesi».
- [ ] Menu di Lequile con le categorie reali (Special Burgers, Panini fai da te, …) e i prezzi del PDF; un prodotto reso non disponibile dal pannello sparisce dopo «trascina per aggiornare».
- [ ] Panino fai da te: «Condimenti a pagamento» con i prezzi extra, «Pane senza glutine +3 €», «Salse» senza limite; il prezzo indicativo cambia con aggiunte e quantità; con un gruppo obbligatorio non scelto il pulsante resta disattivato.
- [ ] Modalità aereo dopo aver aperto il menu una volta: il menu resta visibile con «Sei offline… (aggiornato al gg/mm)»; una copia più vecchia di 7 giorni non si usa.
- [ ] «Ordina a Lequile», poi Home, scelta Lecce, scheda Menu: mostra Lecce. Lasciando l'app aperta oltre l'orario di chiusura (o tornandoci dopo), lo stato «Aperto/Chiuso» cambia entro il minuto.
- [ ] `adb … -d "hamburgeria://product/<id>"` ad app chiusa: la scheda ha il pulsante «Torna alla home» (su iOS è l'unica via d'uscita) e il tasto Indietro di Android porta alla home; da una promozione «Vedi il prodotto» e poi indietro si torna alla promozione.
- [ ] Novità pubblicata dal pannello per Lequile: compare nella home di Lequile e non in quella di Lecce; promozione inviata: compare in «Promozioni e avvisi» e il tocco sulla notifica (o `adb … -d "hamburgeria://promo/<id>"`) apre la pagina con il pulsante del suo collegamento.
- [ ] Punti e premi: regola e premi visibili anche da ospite; da registrato saldo, barra verso il premio e movimenti dopo un ordine completato.

**App clienti (Fase 2, Blocco D)**
- [ ] Ospite: aggiunge al carrello, «Vai alla cassa» porta all'accesso; dopo l'accesso torna alla cassa con il carrello intatto. Chiudendo e riaprendo l'app il carrello c'è ancora.
- [ ] Prodotto di Lecce non aggiungibile; con il carrello di Lequile pieno, un tentativo da un'altra sede (se abilitata) chiede di svuotarlo.
- [ ] Consegna a Lequile (dopo lo script delle zone): elenco dei comuni con «Consegna 3 € · minimo 10 €» e «Altro comune (consegna fuori zona)» in fondo; con 8 € di prodotti il pulsante resta disattivato con «Mancano 2 €…»; con 10 € l'ordine parte con consegna 3 € e compare nel pannello con l'indirizzo e le note; «Altro comune» → 5 €.
- [ ] Orari nell'ora di Roma anche con il telefono in un altro fuso: alle 22:50 «Prima possibile» per la consegna è disattivato, per l'asporto no; le fasce di consegna vanno dalle 19:30 alle 23:00, quelle d'asporto fino alle 00:15.
- [ ] Doppio tocco veloce su «Invia ordine» e modalità aereo subito dopo il tocco: al ritorno della rete «Riprova» restituisce lo **stesso** ordine (una sola riga in `orders`).
- [ ] Dettaglio dell'ordine aperto sul telefono: accettando dal pannello con un orario, lo stato diventa «Accettato, in lavorazione» e compare «Consegna prevista: …» entro pochi secondi (Realtime) o al massimo 12 s (controllo di riserva); «Annulla ordine» scompare dopo l'accettazione.
- [ ] «Annulla ordine» su un ordine appena inviato: lo stato diventa «Annullato» e il pannello lo vede annullato; un premio usato torna nei punti.
- [ ] «Usa la mia posizione» chiede il permesso solo «mentre usi l'app»; negato → messaggio e ordine possibile con il solo indirizzo; le coordinate arrivano sull'ordine (`dest_lat`, `dest_lng`).
- [ ] «I miei ordini» con più di 20 ordini (utente di prova): «Carica altri» mostra i successivi senza doppioni né buchi.

**Ordini a sede chiusa (0032)**
- [ ] Sede chiusa: dalla cassa si invia un ordine «Appena aprite» (asporto) e uno con orario; nota e «Apriamo alle…» in cassa e nell'ordine; push al cliente «…lo confermeremo all'apertura»; **tablet dello staff muto**, sia bloccato sia con il pannello aperto.
- [ ] All'apertura: sirena entro ~10 secondi (pannello aperto: entro ~30), un solo «Nuovo ordine» per ordine e poi i rinvii normali; etichetta «Prenotato fuori orario» e orario richiesto sulla carta; un ordine annullato prima dell'apertura non suona.
- [ ] Con l'interruttore «Ordini aperti» spento e sede chiusa la cassa resta bloccata con «Gli ordini sono sospesi in questo momento».

**App clienti (Fase 2, Blocco E)**
- [ ] Riquadro del rider (senza mappa): ordine di prova «Consegnato al rider» con il rider che invia la posizione: «Il rider è in viaggio verso di te»; con un secondo ordine dello stesso rider in consegna compare «Il rider ha un'altra consegna prima della tua»; senza posizioni per 3 minuti «Posizione non aggiornata da 3 minuti» (entro ~15 s dal cambio); a consegna completata il riquadro sparisce. Nessuna richiesta di tessere nella rete.
- [ ] Dopo la registrazione compare «Vuoi sapere quando il tuo ordine è pronto?»; «Attiva le notifiche» mostra il dialogo di Android 13+/iOS; «Non ora» non lo ripropone. Notifica «Ordine accettato» con orario, «Consegnato al rider», «Il rider è vicino»: arrivano sul canale «Ordini»; toccandole ad app chiusa si apre il dettaglio giusto; con l'app aperta compare il banner e lo stato si aggiorna. Promozione con collegamento diretto toccata ad app chiusa: si apre il prodotto/la promozione.
- [ ] Consenso: `app.settings.marketing_policy_version` = `marketing-2026-12-v1`; attivando le promozioni dal profilo nasce una riga in `consent_log` con `granted = true` e quella versione, e `push_tokens.marketing_consent = true` per il token del telefono; disattivandole una riga `false`. Con una versione diversa sul server l'app mostra «L'informativa sulle promozioni è cambiata…» e nulla cambia.
- [ ] «Scarica i miei dati» su Android: si apre il foglio di condivisione con `i-miei-dati-hamburgeria.json` (salvabile in Drive/Download), senza token push né `rider_id`.
- [ ] «Elimina account» con un ordine in corso → «Hai un ordine in corso…»; dopo la consegna → «Account eliminato», l'utente non è più in `auth.users`, il telefono non riceve più notifiche, carrello e indirizzo ricordato sono spariti.
- [ ] TalkBack/VoiceOver sul dettaglio in consegna, sul profilo e sull'eliminazione; testo grande del sistema senza tagli.

**App clienti (Fase 2, Blocco F): prova finale su telefono, da fare con il titolare**

Questa è la prova che si fa **una volta sola, in sequenza, con un telefono vero** (o più d'uno: un Android e, appena possibile, un iPhone). Le voci dei Blocchi B–E qui sopra **non si ripetono**: si spuntano nello stesso giro, nell'ordine indicato nella prima voce. Qui ci sono solo le voci che nei blocchi precedenti non c'erano.

- [ ] **Giro completo, in quest'ordine**, ognuna con le voci del blocco indicato: registrazione con codice e recupero password (B) → menu e sedi (C) → ordine a Lequile **in consegna** e **in asporto**, doppio tocco e modalità aereo (D) → notifiche «Ordine accettato», «Consegnato al rider», «Il rider è vicino» (E; per quest'ultima serve l'app rider o `push_location` da SQL) → promozione con collegamento diretto ad app chiusa (C/E) → consenso e riga in `consent_log` con la versione giusta (E) → «Scarica i miei dati» (E) → «Elimina account» e controllo in `auth.users` (E) → app offline, testo grande del sistema, TalkBack (Android) e VoiceOver (iPhone) sulle schermate principali (D/E).
- [ ] **Prima di cominciare** (sezione 9f): Supabase con SMTP vero, modelli email con `{{ .Token }}`, password minima 8, `marketing_policy_version` uguale al file dell'app; `google-services.json` di `it.hamburgeria.app` nell'app (sezione 9d).
- [ ] **Email vere:** registrandosi con un indirizzo Gmail e uno di un altro fornitore, il codice arriva **in pochi secondi nella posta in arrivo (non nello spam)**, dal mittente e con il nome giusti, e il codice di 6 cifre è nel testo; lo stesso per il recupero password.
- [ ] **App costruita davvero:** `flutter build apk --release` e `flutter build appbundle --release` con la **vera chiave di firma** (non quella di debug) riescono; l'APK si installa **sopra** una versione già installata senza disinstallarla (stessa firma); nelle impostazioni di Android l'app chiede **solo** notifiche e posizione (mai «Foto e file», mai posizione «sempre»).
- [ ] **Ordine in asporto** completo: scelta dell'orario, accettazione dal pannello con un orario, «Pronto», «Ritirato/Consegnato»; sul pannello il nome e il telefono del cliente sono quelli del profilo.
- [ ] **Pagine pubbliche:** l'informativa privacy e la pagina «come cancellare l'account» (da `docs/legal/`, già riviste da un professionista e senza riquadro rosso) si aprono **dal telefono, senza accedere**; i loro indirizzi sono nelle schede di Google Play e App Store; il testo dell'informativa elenca i fornitori davvero usati.
- [ ] **iPhone (solo dopo la sezione 9e):** il workflow «iOS build» termina in verde; `GoogleService-Info.plist` è nel progetto (9e, punto 5) e nel registro di Xcode **non** compare «Firebase non configurato o non disponibile»; l'app firmata si installa da TestFlight; l'accesso con codice funziona; il permesso notifiche appare dopo la pagina di spiegazione e una notifica di prova arriva con l'app chiusa (se non arriva, controllare chiave APNs in Firebase e blocco `apns` di `send-push`); il permesso di posizione mostra il testo italiano «Serve solo a indicare al rider dove consegnare…»; `hamburgeria://menu` aperto da Note o Safari apre l'app.

**App rider (Fase 3, Blocco F): prova completa su telefono, da fare con il titolare**

Una sola prova, in sequenza, con **un telefono Android vero** (meglio due: un Android 14/15 e il telefono che useranno i rider; per «due rider insieme» servono due telefoni o un telefono e un tablet con l'app). Serve un Supabase di prova con 0001–0026, `send-push` pubblicata, `google-services.json` di `it.hamburgeria.rider` nell'app (sezione 9g), un'app clienti di prova, il pannello collegato e due rider di prova (sezione 9g, «Creare un rider»). **Niente di questo è stato provato**: la lista è il piano di prova.

- [ ] **Passo 0 — servizio di posizione su Android 14 (prima di tutto il resto).** Procedura in `apps/rider/README.md`, «Passo 0». Installa l'APK, accedi, apri il turno, prendi una consegna in corso, concedi «Mentre usi l'app» e «Posizione precisa» (mai «Sempre»): compare la notifica fissa «Consegna in corso — La tua posizione è condivisa con il locale»; apri Google Maps, avvia la navigazione e **spegni lo schermo 15 minuti**; ogni minuto `select order_id, recorded_at from public.rider_locations;` deve avanzare, con al massimo ~30 s fra un aggiornamento e l'altro (anche da fermo). Poi «Consegnata»: la notifica sparisce e la riga non c'è più. Ripeti con «Rilascia» e con la consegna annullata dal pannello. **Annota** marca, modello, versione di Android, impostazione della batteria, % di batteria prima e dopo. Se la posizione si ferma anche con la batteria su «Nessuna limitazione», **non** si passa al permesso «sempre»: ripiego `flutter_foreground_task` (decisions §34) **da decidere col titolare**.
- [ ] **Accesso:** primo accesso con codice di 6 cifre (email vera, serve l'SMTP della 9f) e scelta della password; un account **non rider** vede «Questo account non è abilitato come rider», non registra token (`select * from public.push_tokens where app = 'rider';`) e non riceve allarmi.
- [ ] **Notifiche e volume:** permesso notifiche (Android 13+), volume della sveglia al massimo, batteria «Nessuna limitazione», «Non disturbare» spento (poi prova anche con «Non disturbare» acceso per vedere se la sirena passa).
- [ ] **Allarme a telefono bloccato:** turno aperto, schermo spento e bloccato, ordine di prova in consegna dall'app clienti, «pronto» dal pannello → sirena di ~45 s a volume sveglia, vibrazione, notifica visibile sul blocco schermo; **ripresa ogni ~40 s** finché la consegna è libera; **il rinvio si ferma** quando un altro rider la prende (la sirena in corso finisce da sola e la notifica resta nella tendina: limite noto, sezione 9g). Con l'app aperta suona l'allarme interno con banner «Vedi» / «Silenzia» e smette da solo entro 45 s. Con il **turno chiuso** l'app aperta non suona.
- [ ] **Due rider insieme:** due telefoni con turno aperto nella stessa sede; la consegna suona su entrambi; i due toccano «Prendi» quasi insieme: uno la prende, l'altro vede «già presa» e nessuna doppia assegnazione (`select rider_id from public.orders where id = '…';`).
- [ ] **Dettaglio e collegamenti:** telefono e note dell'indirizzo del cliente compaiono **solo** dopo la presa; «Chiama il cliente» apre la tastiera del telefono; «Apri in Google Maps» funziona con indirizzo e con coordinate; l'elenco delle consegne libere **non** mostra telefono né note.
- [ ] **Posizione, staff e cliente:** durante la consegna lo staff vede il rider muoversi nella Mappa del pannello; il cliente (app clienti) vede **solo** il riquadro testuale «Il rider è in viaggio verso di te» con l'ora dell'ultimo aggiornamento, **mai** una mappa o coordinate: `select public.my_order_tracking('<ordine>');` con il JWT del cliente deve mostrare `rider` = `{"recorded_at": …}` e nessun `lat`/`lng`/`heading`.
- [ ] **Più consegne insieme:** il rider ne prende due di clienti diversi: l'invio va solo alla consegna corrente, «Segna come prossima» sposta l'invio; **nessuno dei due clienti** vede il rider («Il rider ha un'altra consegna prima della tua»); a consegna conclusa il secondo vede di nuovo «in viaggio».
- [ ] **«Consegnata»:** con **Contanti** e con **POS** (nessuno preselezionato); il totale non si scrive; nel pannello/report l'incasso è giusto; ripetere il tocco non duplica.
- [ ] **Interventi dello staff:** rilascio dello staff → «Consegna riassegnata»; annullo dello staff → «Consegna annullata»; in entrambi la condivisione si ferma e la notifica fissa sparisce.
- [ ] **Turno:** chiusura con consegna in corso **bloccata**; chiusura normale → si apre il report con i nomi, contanti, POS, orari; «Condividi il report» manda solo testo (nessun indirizzo/telefono); il turno dimenticato viene chiuso da solo (prova abbassando `shift_auto_close_hours` o cambiando l'ora del turno di prova); dopo 12 ore dalla presa i nomi non compaiono più (nota).
- [ ] **Permesso revocato a metà consegna:** togliendo la posizione dalle impostazioni di Android l'app lo dice («Condivisione ferma»), la consegna si può chiudere lo stesso.
- [ ] **Modalità aereo:** durante la presa (esito incerto → l'app rilegge e dice com'è andata, mai due prese), durante «Consegnata» e durante «Rilascia» (nessun messaggio «rilasciata» se nel frattempo è stata annullata); posizioni non inviate: avviso «Posizione non inviata», nessuna coda, riprende da sola.
- [ ] **Uscita:** «Esci» è bloccato con una consegna in corso; con il turno aperto chiede se chiudere; dopo l'uscita il telefono **non riceve più avvisi** (`select * from public.push_tokens where user_id = '…' and app = 'rider';` vuoto) e un altro rider che accede non vede dati del primo; verifica nel pannello che a fine prova **non resti nessuna posizione** (`select count(*) from public.rider_locations;` → 0).
- [ ] **Aspetto:** tablet in orizzontale (elenco e dettaglio affiancati), testo grande del sistema senza tagli, TalkBack sui pulsanti «Prendi», «Consegnata», «Rilascia».
- [ ] **Batteria:** 2 ore di consegne simulate con schermo spento e Google Maps in primo piano: annota la % consumata (stima da verificare: 5–10 % all'ora).
- [ ] **Informativa:** il testo breve letto alla prima consegna e quello nel Profilo sono quelli approvati dal consulente (sono **provvisori**); `docs/legal/informativa-rider.modello.html` compilato e senza riquadro rosso se verrà pubblicato; verificato con il titolare l'accordo con i lavoratori sull'uso della posizione (domanda aperta 2 del piano).
- [ ] **APK:** `flutter build apk --release` firmato con la **vera chiave** riesce; si installa **sopra** una versione precedente senza disinstallare; nelle impostazioni di Android chiede solo notifiche e posizione (mai «sempre», mai file o contatti).

## 12. Limiti noti e passi successivi

- **Nessuna schermata per le impostazioni di sede** (orari, consegna, preavviso, `orders_supported`): si usa SQL (sezione 10).
- **App per i rider:** Fase 3 (`apps/rider`, sezione 9g: Blocchi B–G fatti, **non ancora provata su un telefono**; da fare col titolare la checklist «App rider (Fase 3, Blocco F)» della sezione 11, poi l'approvazione prima di unire in `main`). Riceve `delivery_available`, `delivery_waiting`, `delivery_cancelled` e `delivery_released` sui canali `new_deliveries_v1` e `deliveries`. L'app clienti (Fase 2) esiste e riceve le notifiche ai clienti (canali Android `orders`, `promotions` e `info` creati dall'app, come in `push_templates.ts`). **Ancora da fare per iPhone:** in `send-push` il blocco APNs (`apns-expiration` per la scadenza, oggi `android.ttl` vale solo su Android; `mutable-content` ed estensione Notification Service per l'immagine) e la chiave APNs in Firebase (9e). Il pannello (Blocco D) ha le sezioni **Promozioni** (solo admin), **Rider** e **Mappa** (staff della propria sede e admin): vedi «Pannello: promozioni, rider e mappa» più sotto.
- **App Android per i tablet:** le APK (debug e release) si compilano in questo ambiente, ma **nulla è stato provato su un dispositivo** (consegna reale delle push, suono del canale, tocco ad app chiusa, permesso di Android 13, firma con la chiave definitiva): vedi la checklist della sezione 9b. Un tocco su una notifica arrivato a pannello chiuso o prima dell'accesso apre l'ordine al **prossimo accesso di qualunque utente staff/admin entro 2 minuti** (l'avviso è del tablet, non della persona); se l'ordine è di un'altra sede il pannello mostra «Ordine non trovato». Registrazione del token: dopo 5 tentativi falliti (circa 23 minuti) l'app non ritenta più in background; riprova solo quando torna in primo piano, a un nuovo accesso o al riavvio dell'app. Il canale `new_orders_v4` non si può modificare dopo la prima installazione: per cambiare suono serve un nuovo id di canale (app e `push_templates.ts`), com'è già successo da `new_orders` (§27) e da `new_orders_v3` (§29). L'app usa ancora il token di registrazione FCM (`getToken`, deprecato in `firebase_messaging` 17 a favore degli «installation ID»): `send-push` invia a quel token; il passaggio al nuovo modello richiederà di cambiare insieme app e funzione.
- **Cancellazione dell'account (0020):** `delete_my_account()` (solo ruolo `customer`; staff, admin e rider → `forbidden`, li gestisce l'admin) rifiuta con `open_orders` se c'è un ordine non concluso, poi anonimizza gli ordini (nome, email, indirizzo, note, nota e coordinate a null, telefono vuoto; restano importi, righe, stato, orari, sede e campi del rider per report e contabilità) e cancella l'utente da `auth.users`: le cascate tolgono profilo, token, punti, registro dei consensi e coda. **Limite noto da verificare su staging:** il proprietario delle funzioni deve poter cancellare da `auth.users` (checklist sezione 11); se non può, la chiamata fallisce per intero e serve il ripiego con Edge Function. Cancellare un utente a mano da Dashboard **non** anonimizza gli ordini: usare la RPC (o, da SQL editor, `select public.anonymize_customer_orders('<id>')` prima, ripetibile). Errori: `open_orders`, `forbidden`, `account_deletion_unavailable` (nulla cambiato). **Dati fuori dal database:** log di autenticazione e delle API di Supabase e backup/PITR conservano i dati per la loro durata di conservazione e non vengono toccati: va detto nell'informativa. Il registro dei consensi si cancella con l'account (alternativa «una riga anonima di prova» da confermare con il titolare, decisions §20.1). Dopo l'eliminazione l'app clienti (Blocco E) fa `signOut` e pulisce i dati locali (carrello, cache, preferenze), anche se l'uscita fallisce per la rete.
- **Elementi della specifica non modellati:** rettifica manuale dei punti, sovrapprezzo delle opzioni per sede, indirizzi salvati.
- **Fedeltà:** l'app legge la regola attiva e i premi con `loyalty_program()` (anche da ospite: modalità, valore, nomi delle categorie; mai id o regole inattive), la tabella `loyalty_rules` resta solo dell'admin; `loyalty_balance` restituisce `int`; i punti usano la categoria **attuale** del prodotto al completamento; un `p_reward_id` malformato fallisce nel client (22P02) prima di arrivare alla funzione.
- **Verifica in due passaggi (2FA) per il pannello:** consigliata; si attiva in Supabase Auth (MFA), non è imposta dal codice.
- **Rinvii `order_unseen`:** si fermano dopo 360 per ordine (poi nessun altro avviso per quell'ordine; con soglia 45 secondi sono circa 4,5 ore; con 10 secondi circa un'ora). Per un allarme davvero insistente il titolare deve: (1) impostare `unseen_reminder_seconds` a **45** (sezione 5; il ripiego 10 riavvierebbe la sirena ogni 10 s); (2) sul tablet **alzare il volume della sveglia al massimo**, e se non basta usare un altoparlante/Bluetooth (il canale «Nuovi ordini (allarme forte)» usa quel volume, non quello delle notifiche) e il volume delle notifiche; (3) **togliere «Non disturbare»** o consentire l'app «Hamburgeria Gestione» tra le eccezioni; (4) non attivare il risparmio batteria sull'app. I vecchi canali `new_orders`, `new_orders_v2` e `new_orders_v3` restano sul tablet ma non sono più usati (si può disattivare da Impostazioni → App → Notifiche). Gli ordini programmati con sede chiusa notificano `new_order` all'arrivo. Gli admin con un token staff ricevono gli avvisi di **tutte** le sedi.
- **Interruttore dei token push:** vedi la sezione sulle notifiche; i token cancellati per errore si ri-registrano al primo avvio dell'app (decisions §13).
- **Token push:** il token è del dispositivo e passa a chi lo registra per ultimo; chi conosce il token del tablet di un collega può spostarlo a sé (rischio accettato, decisions §9.1). Se l'uscita dall'app avviene con la sessione già scaduta, il token resta legato all'ultimo utente finché qualcuno non accede sul dispositivo.
- **Zone e orario di consegna (0021):** una sede con zone (`delivery_zones`, gestite per ora dal SQL editor: la pagina del pannello è rimandata) obbliga il cliente a scegliere il comune; tariffa e ordine minimo vengono dalla zona (il minimo conta solo i prodotti; l'asporto non ha tariffa né minimo). Una sola zona «fuori zona» per sede (`is_fallback`). Una sede **senza** zone resta con la tariffa unica `locations.delivery_fee` e nessun minimo; una sede con zone tutte disattivate non accetta consegne (`delivery_unavailable`). `locations.delivery_hours` (stesso formato di `opening_hours`) è l'orario di **arrivo** delle sole consegne (`delivery_closed`): per «prima possibile» conta adesso + `min_lead_minutes`; null = orario di apertura. La zona non si salva sull'ordine (restano tariffa e totale). **Lequile ha due sedi stagionali** (invernale Via Fitto 1, estiva Via 4 Novembre, area mercatale) ma è **un solo record** di sede: al cambio di stagione si aggiorna a mano `locations.address` (ed eventualmente orari e zone) dal pannello o dal SQL editor.
- **Ordini e posizione per il cliente (0019):** il cliente legge ordini e tracciamento solo con le RPC `my_orders`/`my_order`/`my_order_tracking` (mai `rider_id`, solo `rider_assigned`); la policy di `rider_locations` non ha più il ramo del cliente. La lettura diretta della tabella `orders` resta permessa dalla RLS (il pannello e la Realtime la usano) e contiene `rider_id` (UUID opaco, decisions §15.1 M6). Le campagne inviate o in invio negli ultimi 30 giorni sono pubbliche (`public_campaigns`), visibili a tutti, ospiti compresi, anche quelle destinate a una sola sede: non scriverci nulla di riservato. Il tracciamento mostra la posizione solo se il rider ha una sola consegna in corso e la posizione ha al massimo 5 minuti; altrimenti `reason` = `other_delivery_first` / `stale` / `none`. Dalla 0026 `rider` contiene solo `recorded_at` (nessuna coordinata né direzione; decisions §36). L'app la rilegge ogni 15 s solo con la schermata visibile; per `my_orders` passa come cursore `created_at` e `id` dell'ultima riga, insieme, così come li ha ricevuti. `export_my_data` (ogni ruolo, `scope: 'app_clienti'`) contiene profilo, ordini, punti, registro dei consensi, dispositivi e notifiche dell'app clienti (senza testi né token).
- **Posizione dei rider (0013):** si salva solo per una consegna `in_consegna` del rider assegnato, con il turno aperto, al massimo ogni 3 secondi (gli invii più rapidi sono ignorati senza errore); la riga sparisce a consegna conclusa, annullata o rilasciata. L'avviso «il rider è vicino» (`rider_near`, sotto 300 m) parte una sola volta per presa in carico e solo se l'ordine ha le coordinate di destinazione; dopo un rilascio e una nuova presa può ripartire. Le coordinate (0,0) (GPS che fallisce) sono ignorate senza errore; l'avviso non parte se l'accuratezza dichiarata supera 150 m. La invia l'app rider (Fase 3, Blocco D: sezione 9g e decisions §34), solo per la consegna corrente.
- **Rilascio insieme, prima la funzione:** le migrazioni 0013–0016 e la nuova versione di `send-push` vanno in produzione insieme, **`send-push` per prima** (`supabase functions deploy send-push`, poi `supabase db push`): una `send-push` vecchia chiuderebbe come inviate, senza spedirle, le righe `rider_near`, delivery e campagne. Query di recupero per le righe chiuse come `unknown kind`: «Notifiche push», punto 4.
- **Promozioni (0015):** solo l'admin crea, modifica (solo le bozze), invia e annulla. Limite morbido: una promozione al giorno per cliente (finestra di 24 ore, conta l'accodamento): se qualche destinatario l'ha già ricevuta `send_campaign` risponde `frequency_limit_exceeded` con i conteggi e si procede solo con «Invia comunque» (`p_force`), registrato in `limit_overridden`; gli avvisi informativi non hanno limite. Una campagna **programmata** non forzata, all'orario d'invio, **salta** i clienti già raggiunti nelle 24 ore precedenti (conteggio in `skipped_recent`); forzata li include. Il consenso è per dispositivo: una promozione va a chi ha almeno un dispositivo con consenso e solo a quei dispositivi. Segmento con sede = clienti che hanno ordinato in quella sede. Il pannello deve mostrare `skipped_recent` (la conferma del committente su questo comportamento è ancora in sospeso). Il conteggio delle 24 ore è sull'accodamento, non sulla consegna (una riga ritentata o non consegnata conta lo stesso). Due invii contemporanei di promozioni diverse (anche con il job) sono serializzati da un lock consultivo, quindi il secondo vede i già raggiunti del primo. I lotti avanzano per id utente: un cliente registrato o che dà il consenso durante un invio in corso può restarne fuori (miglioria futura: fotografare i destinatari al primo lotto). Annullare una campagna in corso ferma i lotti successivi, non quelli già accodati. Un errore su una campagna nel job non blocca le altre (WARNING nel log, si ritenta al giro dopo); una programmata la cui immagine non è più valida all'orario viene annullata. Titolo ≤ 80 caratteri, testo ≤ 500, URL dell'immagine ≤ 2048.
- **Pannello: promozioni, rider e mappa (Blocco D):**
  - *Promozioni* (solo admin): bozza con tipo «Promozione» / «Avviso informativo» (con avvertenza: gli avvisi sono solo comunicazioni di servizio), titolo ≤ 80, testo ≤ 500, foto facoltativa scelta dalla galleria e caricata nel bucket `promo-images` (JPG/PNG/WEBP, ridotte in automatico a ≤ 1,5 MB e 1600 px, decisions §48; serve `app.settings.promo_images_base_url` = URL pubblico del bucket, altrimenti il database rifiuta l'immagine), collegamento diretto scelto da un elenco chiuso (menu, menu di una sede, una novità, un prodotto, una promozione), destinatari «Tutti» / «Chi ha dato il consenso» con sede facoltativa, invio subito o programmato. «Invia notifica» (sulla riga della bozza) mostra prima il numero di destinatari (`preview_campaign`); se il server segnala il limite giornaliero compare «N clienti hanno già ricevuto una promozione nelle ultime 24 ore» con «Annulla» / «Invia comunque» (`send_campaign` con `p_force=true`). Per ogni promozione con un orario la stessa scelta si fa in anticipo (casella «Invia anche a chi…»), qualunque cosa dica l'orologio del tablet: se parte subito o all'orario lo decide il server. Lo storico mostra destinatari, `skipped_recent`, «inviata comunque oltre il limite» e segnala un invio fermo da oltre 15 minuti (valutato sull'ultima lettura riuscita, non sull'ora attuale). L'elenco ha «Aggiorna» e si rilegge da solo ogni 20 s finché c'è un invio in corso o programmato, solo con la sezione visibile. Senza `promo_images_base_url` (impostazione o Vault) il salvataggio di una promozione con immagine risponde «Le immagini delle promozioni non sono configurate» (`images_not_configured`, 0018); il file già caricato resta nel bucket. Formato e dimensione dell'immagine si controllano prima di leggerla in memoria.
  - *Novità* (solo admin, decisions §47): foto facoltativa con lo stesso campo delle promozioni (stesso bucket e limiti; le novità vecchie con un indirizzo esterno lo mantengono). «Invia come notifica» su una novità pubblicata, o la casella «Invia anche notifica ai clienti» quando la si pubblica subito, apre l'editor delle promozioni già compilato (titolo e testo accorciati a 80 e 500 caratteri, foto, tocco → la novità): si scelgono tipo e destinatari, poi la stessa conferma «Destinatari: N». Parte come **Promozione** (solo chi ha dato il consenso); per una comunicazione di servizio si passa ad «Avviso informativo». Nulla parte senza conferma; se ci si ferma alla conferma la bozza resta in Promozioni.
  - *Clienti* (solo admin; staff e rider non la vedono e il server li rifiuta; 0030, decisions §45): **Cruscotto** per periodo (ultimi 30 o 90 giorni, o date a scelta) e sede; **Elenco clienti** con ricerca (nome, email, telefono), filtri (sede, segmento, consenso), ordinamento e scheda del cliente; **Segmenti** con numero di clienti e quanti hanno dato il consenso (un tocco apre l'elenco filtrato). Contano gli ordini non annullati; gli account eliminati non compaiono, nemmeno nei periodi passati.
    - *Regole dei segmenti:* Nuovi (registrati da ≤ 30 giorni); Mai ordinato; Abituali (≥ 3 ordini in 90 giorni); A rischio / dormienti (ultimo ordine 45–120 giorni fa); Persi (> 120 giorni); Grandi clienti (10% che ha speso di più); Solo ritiro; Solo consegna; Vicini a un premio (dall'80% dei punti del premio meno costoso). Le soglie sono in `customer_segment_config()`: per cambiarle, nuova migrazione con `create or replace` di quella funzione.
    - *Campagne mirate:* in Promozioni si sceglie un segmento come destinatario e si vede subito «Destinatari: N (con consenso)». Una **promozione** arriva **solo** a chi ha dato il consenso, qualunque sia il segmento; un **avviso** arriva anche agli altri, quindi va usato solo per comunicazioni di servizio, mai per offerte.
    - *Nota legale (da far rivedere):* scegliere a chi scrivere in base agli acquisti è **profilazione a fini di marketing**: serve una base giuridica (di norma un consenso specifico) e va detto nell'informativa. I testi attuali non ne parlano: **prima di inviare promozioni mirate fai verificare informativa e consenso dal consulente privacy.**
    - *Rilascio:* prima la migrazione 0030, poi il pannello nuovo. *Miglioria possibile:* esportazione CSV (oggi assente di proposito, per non far uscire i contatti dal pannello).
  - *Zone di consegna* (solo admin, §37): per sede, zone con costo di consegna, ordine minimo, posizione nell'elenco e interruttore attiva/disattiva; aggiunta, modifica ed eliminazione con conferma; «fuori zona» scelta alla creazione (una per sede). Usa le policy di 0021, nessuna migrazione.
  - *Rider*: turni aperti con le consegne in corso, «Rilascia consegna» (`release_delivery`, il rider riceve `delivery_released`) e «Chiudi turno» (`close_rider_shift`, 0018: chiude esattamente il turno mostrato; se nel frattempo il rider l'ha chiuso e ne ha aperto un altro risponde «nessun turno aperto» e il nuovo resta aperto) con conferma, consegne senza rider o senza turno aperto, turni chiusi degli ultimi 7 giorni, report di turno (cliente, indirizzo, orari, durata, totale, contanti/POS/non indicato, annullate/in corso) ed **esportazione CSV** (separatore `;`, UTF-8 con BOM, celle che iniziano, anche dopo spazi, con `= + - @`, tabulazione o ritorno a capo precedute da apostrofo contro la formula injection). Il file si salva con la finestra «Salva come» del sistema: sul web è un download, su Android il selettore di documenti di sistema (nessun permesso di archiviazione); l'esito («Report salvato» / «Impossibile salvare il file») compare nella finestra del report.
  - **Nomi dei rider (0017):** il pannello li legge con `location_riders()`, che restituisce solo id, nome e sede: lo staff riceve i rider della propria sede, l'admin quelli di tutte. Se la funzione manca o la chiamata fallisce (per esempio un pannello nuovo su un database senza 0017), la pagina funziona lo stesso e mostra un codice breve («Rider 1a2b3c») al posto del nome.
  - *Mappa*: consegne in corso con marker di destinazione (`dest_lat/dest_lng`) e del rider (`rider_locations`), aggiornamento in tempo reale (Realtime su `orders` e `rider_locations`) con polling di riserva ogni 15 s, collegamenti a Google Maps; senza `MAP_TILE_URL` solo l'elenco (sezione 9). Sono rifiutati gli URL dei server di OpenStreetMap (ogni host con l'etichetta `openstreetmap`, `osm.org` e sottodomini, anche con porta o punto finale) e quelli con credenziali o caratteri codificati nell'host. Se le tessere non si caricano (chiave errata o scaduta) compare «La mappa non si carica…» e resta l'elenco. L'attribuzione è un link anche per le tecnologie assistive.
  - *Aggiornamenti di Rider e Mappa*: al massimo un caricamento ogni 2,5 s e mai due insieme (i segnali Realtime ravvicinati si raggruppano); con la sezione nascosta niente caricamenti, polling né canale Realtime (si riprende tornando visibile); la Mappa a una posizione nuova rilegge solo `rider_locations`, la pagina Rider non ascolta le posizioni.
- **Registro dei consensi (`consent_log`):** registra ogni concessione/ritiro del consenso marketing su un dispositivo dell'app clienti; si **concede** solo con `set_marketing_consent` (0020) e la versione in vigore `marketing_policy_version` (impostazione o Vault; altrimenti `invalid_policy_version`, e senza impostazione nessuna concessione è possibile); il ritiro anche da `register_push_token(..., false)`, con la versione di ripiego; i client non scrivono più `marketing_consent` direttamente; non registra il passaggio del dispositivo a un altro utente né la cancellazione del token (logout), che non sono ritiri; con l'account cancellato si cancella anche il registro. Per un audit lo **stato attuale** del consenso si legge da `push_tokens.marketing_consent`, non dall'ultima riga del registro (dopo logout e nuovo accesso senza consenso il registro resta a «concesso» ma il nuovo token non ha consenso).
- **Avvisi ai rider (0016):** `delivery_available` va ai rider con turno aperto nella sede dell'ordine e un token dell'app rider, una sola volta per rider e ordine (dopo un rilascio lo riceve solo chi entra in turno dopo); i rider già avvisati vedono la consegna di nuovo libera solo nell'elenco dell'app. `delivery_cancelled` avvisa il rider quando lo staff annulla la consegna che sta portando; `delivery_released` lo avvisa quando lo staff o l'admin gliela rilascia (il rilascio fatto dal rider stesso non manda nulla). Un avviso `delivery_available` già mostrato resta sul telefono anche se nel frattempo un altro rider ha preso l'ordine, e un rider che apre il turno dopo il passaggio a `pronto` non viene avvisato: l'elenco dell'app è la fonte di verità (Fase 3; rimedio possibile: una notifica con lo stesso tag che sostituisce la precedente).
- **Consegne simultanee (giri):** non sono limitate, per scelta. Rischio residuo: se l'app del rider inviasse la posizione per tutte le consegne in corso, il cliente A vedrebbe il rider mentre consegna a B. Mitigazione: l'app rider invia la posizione solo per la consegna corrente (la prima presa o quella scelta con «Segna come prossima», Fase 3 Blocco D); il server non dà comunque la posizione al cliente se il rider ha altre consegne in corso (§20.1).
- **Report di turno (0014):** le consegne annullate sono elencate ma escluse dai totali; quelle completate dallo staff dal pannello finiscono in «non indicato»; una consegna rilasciata non compare nel turno di chi l'aveva presa. Il rider legge l'elenco (nomi e indirizzi) solo fino a 12 ore dalla fine del turno e, riga per riga, solo le consegne in corso o prese da meno di 12 ore (stessa finestra di `my_deliveries`, 0024; dalla 0024 il rider non ha più lettura diretta di `orders`), i totali sempre. Una consegna completata o annullata dallo staff dopo la cancellazione del rider resta nel turno.
- **Cancellazione di un rider** (Dashboard → *Authentication → Delete user*): turno chiuso, `rider_id` nullo su turni, consegne ed eventi; profilo, token, posizioni, coda delle notifiche e registro dei consensi spariscono (provato in `20_rider_app.sql` scandendo tutte le tabelle di `public` e `auth`). **Fuori da quello che il test vede:** `auth.audit_log_entries` (id ed email nel payload, senza chiave esterna), i log di autenticazione, delle API e di Postgres della piattaforma e i backup/PITR conservano i dati per la loro durata di conservazione: va detto nell'informativa dei rider (Blocco F).
- **Altro:** nessuna integrazione iPratico; i rinvii non sono raggruppati; il test di concorrenza sul riscatto dello stesso premio è solo manuale (checklist).

- [ ] **App rider, Blocco E (telefono):** chiudendo il turno si apre il report con nome cliente, contanti, POS e orari; «Condividi il report» apre il foglio di sistema con solo testo (nessun indirizzo/telefono); dopo 12 ore dalla chiusura i nomi non compaiono più (nota); con una consegna in corso «Esci» e «Chiudi il turno» sono bloccati con il messaggio; dopo l'uscita un altro rider non vede dati del primo; Profilo: notifiche negate → «Apri impostazioni»; informativa e guida batteria leggibili; nessun «Scarica i miei dati».
