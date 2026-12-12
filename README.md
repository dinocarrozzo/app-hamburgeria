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
                     # (location_riders: solo id, nome e sede) (Fase 1b)
  seed.sql           # dati iniziali (sedi, menu, regola fedeltà, premio): idempotente
  tests/             # test pgTAP (support/bootstrap.sql = stub di Supabase, solo per i test)
  functions/         # Edge Function send-push (Deno) + _shared
apps/admin/          # pannello Flutter (web + app Android dei tablet, apps/admin/android): ordini,
                     # menu, fedeltà, novità, promozioni, rider e report, mappa consegne
scripts/             # setup-env.sh, test-db.sh, e2e-sql.sh, lib/pg-local.sh, gen-new-order-sound.py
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
`0016_push_rider_cron.sql` per l'invio delle campagne (se te ne accorgi dopo:
`select public.schedule_push_jobs(); select public.schedule_rider_location_jobs(); select public.schedule_campaign_jobs();`
dallo SQL editor, vedi punto 5). `0015_campaigns.sql` crea anche il bucket Storage `promo-images`
(pubblico in lettura, caricamento solo admin); se lo schema `storage` non c'era ancora:
`select public.setup_promo_images_storage();`.

```
supabase link --project-ref <ref>
supabase db push            # chiede la password del database; applica 0001…0017 in ordine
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
alter database postgres set "app.settings.unseen_reminder_minutes" = '5';   -- facoltativa: 1..1440, predefinita 5
alter database postgres set "app.settings.promo_images_base_url" = 'https://<ref>.supabase.co/storage/v1/object/public/promo-images'; -- obbligatoria per le immagini delle campagne
alter database postgres set "app.settings.marketing_policy_version" = 'informativa-2026-12'; -- da impostare prima di attivare l'app clienti
select public.schedule_push_jobs();
select public.schedule_rider_location_jobs();
select public.schedule_campaign_jobs();
```

- Le impostazioni si leggono a ogni esecuzione dei job e valgono per le **nuove connessioni**: i job
  di `pg_cron` aprono una connessione a ogni giro, mentre il trigger che sveglia `send-push` dopo un
  ordine gira nella connessione di chi lo crea (pool di PostgREST), che può usare i valori vecchi finché
  non viene riciclata; il job del minuto recupera comunque. `schedule_push_jobs()` serve la prima volta e **dopo aver attivato `pg_cron`/`pg_net` in un
  secondo momento**; è idempotente (ripianifica i quattro job `enqueue-unseen-order-reminders`,
  `push-outbox-drain`, `cron-run-details-cleanup`, `push-outbox-cleanup`) e restituisce `job pianificati: 4`.
  `schedule_rider_location_jobs()` (0013) fa lo stesso per il job `rider-locations-cleanup` (ogni 15
  minuti cancella le posizioni dei rider più vecchie di 6 ore e quelle rimaste orfane) e restituisce
  `job pianificati: 1`. `schedule_campaign_jobs()` (0016) pianifica `campaign-batches` (ogni minuto:
  avvia le campagne programmate e accoda i lotti oltre i primi 500 destinatari) e restituisce
  `job pianificati: 1`. **Senza questo job le campagne programmate non partono e quelle con più di 500
  destinatari restano `sending` dopo il primo lotto.**
- `promo_images_base_url` (**obbligatoria per le immagini**, `https`): le campagne accettano solo
  immagini sotto quel prefisso; **senza, nessuna immagine è accettata** (le campagne senza immagine
  funzionano). Lo stesso valore va nel secret `PROMO_IMAGES_BASE_URL` di `send-push` (sezione 3).
  `marketing_policy_version` viene copiata in `consent_log` a ogni concessione/ritiro del consenso:
  impostala **prima di attivare l'app clienti**, altrimenti il registro ha la versione vuota.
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

La migrazione `0013` aggiunge allo stesso modo `public.rider_locations` (posizione del rider, una riga
per consegna in corso; il cliente si abbona filtrando per `order_id`, la RLS decide chi riceve gli
eventi). Se manca: `select public.add_rider_locations_to_realtime_publication();`. Su staging verificare
che il cliente riceva gli aggiornamenti della propria consegna e nessun altro (RLS con JWT veri) e che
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

## 9b. App Android per i tablet

Stesso codice del pannello (`apps/admin`), compilato come app nativa **«Hamburgeria Gestione»**
(package `it.hamburgeria.staff`, Android 7.0+/API 24, verticale e orizzontale). In più rispetto al web:
push FCM con canale **«Nuovi ordini»** (`new_orders`, importanza massima, suono dedicato
`res/raw/new_order.wav`, vibrazione, visibile sul blocco schermo), il tocco sulla notifica apre l'ordine
con la finestra di accettazione (anche ad app chiusa: l'ordine si apre dopo l'accesso, se entro 2
minuti), schermo sempre acceso dalla prima apertura della sezione Ordini fino all'uscita (la shell
tiene montate le sezioni già visitate, anche passando a Menu), nessun backup cloud dei dati
dell'app, solo HTTPS. Con l'app in primo piano non compare una notifica di sistema: il pannello si
aggiorna in tempo reale e suona il proprio avviso.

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
- [ ] Dopo 5 minuti senza accettazione (sede aperta) arriva «Ordine non ancora visto».
- [ ] Con l'app aperta nessuna notifica di sistema: suona l'avviso in-app.
- [ ] Lo schermo non si spegne dopo la prima apertura della sezione Ordini, anche passando a Menu, fino a «Esci»; sulla schermata di accesso si spegne normalmente.
- [ ] «Esci» e accesso di un collega: le notifiche seguono chi ha acceduto per ultimo.
- [ ] Tablet senza rete all'avvio, poi rete: entro pochi minuti il token risulta registrato (ritenti a
      30 s, 2 min, 10 min, 10 min). Dopo il 5° tentativo fallito l'app smette di ritentare da sola: riprova
      quando torna in primo piano (riaccendere lo schermo o riaprire l'app), a un nuovo accesso o al
      riavvio. Verifica: tieni il tablet offline più di 23 minuti, ridai la rete, riapri l'app → token registrato.
- [ ] Notte con schermo spento e ottimizzazione batteria disattivata: le push del mattino arrivano.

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
- [ ] Promozioni: anteprima e invio di una promozione di prova a due dispositivi (uno con consenso e uno senza: arriva solo al primo), seconda promozione nello stesso giorno → avviso «già raggiunti» e «Invia comunque»; un avviso informativo arriva a entrambi (canale `info`); una campagna programmata parte all'orario (job `campaign-batches`); una promozione con immagine la mostra (secret `PROMO_IMAGES_BASE_URL` e `app.settings.promo_images_base_url` uguali).
- [ ] Privilegi di default: `select defaclrole::regrole, defaclobjtype, defaclacl from pg_default_acl where defaclnamespace = 'public'::regnamespace;` non mostra `service_role` (se compare per `supabase_admin` il ruolo delle migrazioni non ha potuto toglierlo: le migrazioni future revocano a mano, vedi 0016).
- [ ] Rilascio forzato: lo staff rilascia una consegna presa da un rider → il rider riceve «Consegna riassegnata»; il rilascio fatto dal rider stesso non manda nulla.
- [ ] `supabase db push` applica **ogni file in una transazione propria**: `0009_rider_role.sql` aggiunge il valore `rider` all'enum e `0010` lo usa (in un'unica transazione fallirebbe con `unsafe use of new value`).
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
- [ ] `select jobname, schedule, active from cron.job;` mostra i quattro job di 0007 più `rider-locations-cleanup` e `campaign-batches`; dopo qualche minuto `select status, return_message from cron.job_run_details order by start_time desc limit 10;` non mostra errori.
- [ ] `send-push` risponde **401** con `curl -X POST https://<ref>.supabase.co/functions/v1/send-push` (senza header) e con un header sbagliato, 405 con GET, e **401 anche con il secret `WEBHOOK_SECRET` non impostato** (provalo su un progetto di prova o rimuovendolo temporaneamente).
- [ ] Con header corretto e senza messaggi in coda risponde 200 `{"claimed":0,...}`; con `FIREBASE_SERVICE_ACCOUNT` assente risponde 500 `server_misconfigured`.
- [ ] Le push **arrivano davvero su un tablet Android**: nuovo ordine, rinvio «ordine non visto» dopo la soglia a sede aperta, tocco sulla notifica che apre l'ordine (vedi anche la checklist del tablet nella sezione 9b).
- [ ] Se nei log di `send-push` compare `circuit breaker open`, controlla progetto Firebase e `FIREBASE_SERVICE_ACCOUNT` (deve essere lo stesso progetto del `google-services.json` dell'app).
- [ ] Un token non valido viene cancellato da `send-push` (`UNREGISTERED`) e un guasto transitorio di FCM porta a un ritento (`attempts`, `next_attempt_at` in `notifications_outbox`).
- [ ] Un ordine creato con `app.settings.*` vuote non dà errori e il messaggio resta in coda fino alla configurazione.

## 12. Limiti noti e passi successivi

- **Nessuna schermata per le impostazioni di sede** (orari, consegna, preavviso, `orders_supported`): si usa SQL (sezione 10).
- **Nessuna app per clienti né per rider**: Fase 2 e 3. Le notifiche ai clienti (`order_accepted`, `order_time_changed`, `order_status`, `rider_near`, campagne) e ai rider (`delivery_available`, `delivery_cancelled`, `delivery_released`) sono già accodate e hanno i testi, ma nessuna app le riceve ancora. **Promemoria Fase 2 (app clienti):** creare i canali Android `orders`, `promotions` e `info` con gli stessi id di `push_templates.ts` (finché mancano Android usa il canale di riserva di FCM); per iOS aggiungere in `send-push` la configurazione APNs (`apns-expiration` per la scadenza, oggi `android.ttl` vale solo su Android; `mutable-content` ed estensione Notification Service per l'immagine); la versione dell'informativa mostrata dovrà arrivare dall'app. **Promemoria Fase 3 (app rider):** canale `deliveries`. Il pannello (Blocco D) ha le sezioni **Promozioni** (solo admin), **Rider** e **Mappa** (staff della propria sede e admin): vedi «Pannello: promozioni, rider e mappa» più sotto.
- **App Android per i tablet:** le APK (debug e release) si compilano in questo ambiente, ma **nulla è stato provato su un dispositivo** (consegna reale delle push, suono del canale, tocco ad app chiusa, permesso di Android 13, firma con la chiave definitiva): vedi la checklist della sezione 9b. Un tocco su una notifica arrivato a pannello chiuso o prima dell'accesso apre l'ordine al **prossimo accesso di qualunque utente staff/admin entro 2 minuti** (l'avviso è del tablet, non della persona); se l'ordine è di un'altra sede il pannello mostra «Ordine non trovato». Registrazione del token: dopo 5 tentativi falliti (circa 23 minuti) l'app non ritenta più in background; riprova solo quando torna in primo piano, a un nuovo accesso o al riavvio dell'app. Il canale `new_orders` non si può modificare dopo la prima installazione: per cambiare suono serve un nuovo id di canale (app e `push_templates.ts`). L'app usa ancora il token di registrazione FCM (`getToken`, deprecato in `firebase_messaging` 17 a favore degli «installation ID»): `send-push` invia a quel token; il passaggio al nuovo modello richiederà di cambiare insieme app e funzione.
- **Cancellazione dell'account:** deve anonimizzare gli ordini (Fase 2); oggi cancellare un utente in `auth.users` lascia gli ordini con `user_id` nullo ma **cancella a cascata il suo storico punti** (`loyalty_ledger` e `push_tokens`).
- **Elementi della specifica non modellati:** rettifica manuale dei punti, sovrapprezzo delle opzioni per sede, indirizzi salvati.
- **Fedeltà:** la regola non è leggibile dall'app cliente (servirà una vista o una RPC); `loyalty_balance` restituisce `int`; i punti usano la categoria **attuale** del prodotto al completamento; un `p_reward_id` malformato fallisce nel client (22P02) prima di arrivare alla funzione.
- **Zona di consegna non modellata:** il costo di consegna è fisso per sede, senza zone o distanze.
- **Verifica in due passaggi (2FA) per il pannello:** consigliata; si attiva in Supabase Auth (MFA), non è imposta dal codice.
- **Rinvii `order_unseen`:** si fermano dopo 6 per ordine (poi nessun altro avviso per quell'ordine). Gli ordini programmati con sede chiusa notificano `new_order` all'arrivo. Gli admin con un token staff ricevono gli avvisi di **tutte** le sedi.
- **Interruttore dei token push:** vedi la sezione sulle notifiche; i token cancellati per errore si ri-registrano al primo avvio dell'app (decisions §13).
- **Token push:** il token è del dispositivo e passa a chi lo registra per ultimo; chi conosce il token del tablet di un collega può spostarlo a sé (rischio accettato, decisions §9.1). Se l'uscita dall'app avviene con la sessione già scaduta, il token resta legato all'ultimo utente finché qualcuno non accede sul dispositivo.
- **Posizione dei rider (0013):** si salva solo per una consegna `in_consegna` del rider assegnato, con il turno aperto, al massimo ogni 3 secondi (gli invii più rapidi sono ignorati senza errore); la riga sparisce a consegna conclusa, annullata o rilasciata. L'avviso «il rider è vicino» (`rider_near`, sotto 300 m) parte una sola volta per presa in carico e solo se l'ordine ha le coordinate di destinazione; dopo un rilascio e una nuova presa può ripartire. Le coordinate (0,0) (GPS che fallisce) sono ignorate senza errore; l'avviso non parte se l'accuratezza dichiarata supera 150 m. Nessuna app la invia ancora (Fase 3).
- **Rilascio insieme, prima la funzione:** le migrazioni 0013–0016 e la nuova versione di `send-push` vanno in produzione insieme, **`send-push` per prima** (`supabase functions deploy send-push`, poi `supabase db push`): una `send-push` vecchia chiuderebbe come inviate, senza spedirle, le righe `rider_near`, delivery e campagne. Query di recupero per le righe chiuse come `unknown kind`: «Notifiche push», punto 4.
- **Promozioni (0015):** solo l'admin crea, modifica (solo le bozze), invia e annulla. Limite morbido: una promozione al giorno per cliente (finestra di 24 ore, conta l'accodamento): se qualche destinatario l'ha già ricevuta `send_campaign` risponde `frequency_limit_exceeded` con i conteggi e si procede solo con «Invia comunque» (`p_force`), registrato in `limit_overridden`; gli avvisi informativi non hanno limite. Una campagna **programmata** non forzata, all'orario d'invio, **salta** i clienti già raggiunti nelle 24 ore precedenti (conteggio in `skipped_recent`); forzata li include. Il consenso è per dispositivo: una promozione va a chi ha almeno un dispositivo con consenso e solo a quei dispositivi. Segmento con sede = clienti che hanno ordinato in quella sede. Il pannello deve mostrare `skipped_recent` (la conferma del committente su questo comportamento è ancora in sospeso). Il conteggio delle 24 ore è sull'accodamento, non sulla consegna (una riga ritentata o non consegnata conta lo stesso). Due invii contemporanei di promozioni diverse (anche con il job) sono serializzati da un lock consultivo, quindi il secondo vede i già raggiunti del primo. I lotti avanzano per id utente: un cliente registrato o che dà il consenso durante un invio in corso può restarne fuori (miglioria futura: fotografare i destinatari al primo lotto). Annullare una campagna in corso ferma i lotti successivi, non quelli già accodati. Un errore su una campagna nel job non blocca le altre (WARNING nel log, si ritenta al giro dopo); una programmata la cui immagine non è più valida all'orario viene annullata. Titolo ≤ 80 caratteri, testo ≤ 500, URL dell'immagine ≤ 2048.
- **Pannello: promozioni, rider e mappa (Blocco D):**
  - *Promozioni* (solo admin): bozza con tipo «Promozione» / «Avviso informativo» (con avvertenza: gli avvisi sono solo comunicazioni di servizio), titolo ≤ 80, testo ≤ 500, immagine facoltativa caricata nel bucket `promo-images` (JPG/PNG/WEBP ≤ 2 MB; serve `app.settings.promo_images_base_url` = URL pubblico del bucket, altrimenti il database rifiuta l'immagine), collegamento diretto scelto da un elenco chiuso (menu, menu di una sede, una novità, un prodotto, una promozione), destinatari «Tutti» / «Chi ha dato il consenso» con sede facoltativa, invio subito o programmato. «Invia» mostra prima il numero di destinatari (`preview_campaign`); se il server segnala il limite giornaliero compare «N clienti hanno già ricevuto una promozione nelle ultime 24 ore» con «Annulla» / «Invia comunque» (`send_campaign` con `p_force=true`). Per le programmate la stessa scelta si fa in anticipo (casella «Invia anche a chi…»); lo storico mostra destinatari, `skipped_recent`, «inviata comunque oltre il limite» e segnala un invio fermo da oltre 15 minuti.
  - *Rider*: turni aperti con le consegne in corso, «Rilascia consegna» (`release_delivery`, il rider riceve `delivery_released`) e «Chiudi turno» (`close_shift`) con conferma, consegne senza rider o senza turno aperto, turni chiusi degli ultimi 7 giorni, report di turno (cliente, indirizzo, orari, durata, totale, contanti/POS/non indicato, annullate/in corso) ed **esportazione CSV** (separatore `;`, UTF-8 con BOM, celle che iniziano con `= + - @` precedute da apostrofo contro la formula injection). Il file si salva con la finestra «Salva come» del sistema: sul web è un download, su Android il selettore di documenti di sistema (nessun permesso di archiviazione).
  - **Nomi dei rider (0017):** il pannello li legge con `location_riders()`, che restituisce solo id, nome e sede: lo staff riceve i rider della propria sede, l'admin quelli di tutte. Se la funzione manca o la chiamata fallisce (per esempio un pannello nuovo su un database senza 0017), la pagina funziona lo stesso e mostra un codice breve («Rider 1a2b3c») al posto del nome.
  - *Mappa*: consegne in corso con marker di destinazione (`dest_lat/dest_lng`) e del rider (`rider_locations`), aggiornamento in tempo reale (Realtime su `orders` e `rider_locations`) con polling di riserva ogni 15 s, collegamenti a Google Maps; senza `MAP_TILE_URL` solo l'elenco (sezione 9).
- **Registro dei consensi (`consent_log`):** registra ogni concessione/ritiro del consenso marketing su un dispositivo dell'app clienti (anche con `register_push_token`), con la versione dell'informativa da `app.settings.marketing_policy_version`; non registra il passaggio del dispositivo a un altro utente né la cancellazione del token (logout), che non sono ritiri; con l'account cancellato si cancella anche il registro. Per un audit lo **stato attuale** del consenso si legge da `push_tokens.marketing_consent`, non dall'ultima riga del registro (dopo logout e nuovo accesso senza consenso il registro resta a «concesso» ma il nuovo token non ha consenso).
- **Avvisi ai rider (0016):** `delivery_available` va ai rider con turno aperto nella sede dell'ordine e un token dell'app rider, una sola volta per rider e ordine (dopo un rilascio lo riceve solo chi entra in turno dopo); i rider già avvisati vedono la consegna di nuovo libera solo nell'elenco dell'app. `delivery_cancelled` avvisa il rider quando lo staff annulla la consegna che sta portando; `delivery_released` lo avvisa quando lo staff o l'admin gliela rilascia (il rilascio fatto dal rider stesso non manda nulla). Un avviso `delivery_available` già mostrato resta sul telefono anche se nel frattempo un altro rider ha preso l'ordine, e un rider che apre il turno dopo il passaggio a `pronto` non viene avvisato: l'elenco dell'app è la fonte di verità (Fase 3; rimedio possibile: una notifica con lo stesso tag che sostituisce la precedente).
- **Consegne simultanee (giri):** non sono limitate, per scelta. Rischio residuo: se l'app del rider inviasse la posizione per tutte le consegne in corso, il cliente A vedrebbe il rider mentre consegna a B. Mitigazione prevista: in Fase 3 l'app rider invia la posizione solo per la consegna corrente (la prossima in navigazione); in Fase 2 l'app clienti mostra la mappa solo quando il rider è in consegna per quell'ordine.
- **Report di turno (0014):** le consegne annullate sono elencate ma escluse dai totali; quelle completate dallo staff dal pannello finiscono in «non indicato»; una consegna rilasciata non compare nel turno di chi l'aveva presa. Il rider legge l'elenco (nomi e indirizzi) solo fino a 12 ore dalla fine del turno e, riga per riga, solo le consegne in corso o prese da meno di 12 ore (come la RLS di `orders`), i totali sempre. Una consegna completata o annullata dallo staff dopo la cancellazione del rider resta nel turno.
- **Altro:** nessuna integrazione iPratico; i rinvii non sono raggruppati; il test di concorrenza sul riscatto dello stesso premio è solo manuale (checklist).
