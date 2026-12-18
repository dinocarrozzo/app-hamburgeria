# Fase 2 — App clienti: piano di implementazione

> **Per chi esegue:** stesso metodo delle Fasi 1 e 1b: per ogni blocco test prima (RED), implementazione, GREEN, verifica per modifica volontaria (mutazione) sui punti critici, revisione indipendente, round di correzioni, commit e `git push` sul ramo `fase2-app-clienti`, aggiornamento di `docs/superpowers/progress.md`. Le regole di `docs/superpowers/decisions.md` §0–§19 valgono tutte; **dove questo piano e `decisions.md` divergono vale `decisions.md`**, e ogni scelta non ovvia presa durante l'esecuzione va scritta in `decisions.md` §20 e seguenti.

**Obiettivo:** l'app per i clienti (Android e iOS, più web solo per sviluppo e test) con cui chiunque consulta il menu delle due sedi, le novità e il programma fedeltà, e i clienti registrati ordinano a Lequile (consegna o asporto, pagamento alla consegna o al ritiro), seguono l'ordine in tempo reale con la mappa del rider, ricevono le notifiche e gestiscono consenso, dati e account.

**Specifiche:** `docs/superpowers/specs/2026-10-20-hamburgeria-app-design.md` (§1, §2, §4.1, §5, §6, §7) e `docs/superpowers/specs/2026-12-10-rider-promozioni-design.md` (§1 cliente, §2.3, §2.5, §4).

**Architettura:** nuova app Flutter `apps/customer` che parla solo con Supabase. Il menu, le sedi, le novità e i premi si leggono dalle tabelle già pubbliche (RLS esistente). Tutto ciò che riguarda gli ordini, la posizione del rider, la regola fedeltà, il consenso e i diritti GDPR passa da **RPC `security definer`** nuove (migrazioni 0019–0020) o esistenti (`place_order`, `cancel_order`, `loyalty_balance`, `register_push_token`, `unregister_push_token`). Le notifiche arrivano dalla coda e da `send-push` già esistenti; `send-push` riceve solo l'aggiunta della configurazione iOS (APNs).

**Tecnologie:** Flutter stable (stessa versione di `apps/admin`), `material_ui` (import `package:material_ui/material_ui.dart`, decisions §6), `supabase_flutter`, `flutter_riverpod` 3, `go_router`, `firebase_core` + `firebase_messaging`, `flutter_map` + `latlong2`, `shared_preferences`, `timezone`, `uuid`, `url_launcher`, `share_plus`, `geolocator`; pgTAP; Deno per `send-push`.

---

## 0. Decisioni prese (il committente ha delegato: «prendi le più idonee»)

| # | Decisione | Motivo |
|---|---|---|
| D1 | **Nuova app `apps/customer`**, nessun pacchetto condiviso `packages/core` in questa fase. Si **copiano e adattano** i pochi pezzi utili dell'admin (registrazione del token push, apertura da notifica, controllo di `MAP_TILE_URL`, `ConfigErrorPage`, `expectRow`), con un commento in testa a ogni file copiato che indica l'origine. | L'admin è stabile (723 test) e in uso sui tablet: rifattorizzarlo ora costa una regressione possibile per risparmiare circa 600 righe. Il momento giusto per estrarre un pacchetto è la Fase 3 (app rider), quando i consumatori saranno tre e le differenze saranno note. Voce in «Dopo la Fase 2». |
| D2 | `applicationId` / namespace Android **`it.hamburgeria.app`**, bundle iOS **`it.hamburgeria.app`**, schema dei collegamenti **`hamburgeria://`**. Nome visualizzato provvisorio «Hamburgeria» (**da confermare**). | Come richiesto; distinto da `it.hamburgeria.staff`, quindi i token FCM dei due tipi di app non coincidono mai (decisions §9.1). |
| D3 | **Navigazione con `go_router`** (l'admin non lo usa, decisions §3). Collegamenti dell'OS ricevuti con `app_links` (già dipendenza di `supabase_flutter`) e tradotti da un parser unico in percorsi del router; deep linking automatico di Flutter disattivato. | L'app clienti ha molte schermate e collegamenti diretti da notifiche (`hamburgeria://product/<id>` ecc.): un router a percorsi rende il passaggio collegamento → schermata una funzione pura testabile. Il pannello resta com'è. |
| D4 | **Stato con Riverpod 3**, repository astratti con implementazione Supabase e finta per i test, sovrascritti in `main.dart` (stesso schema dell'admin, decisions §3). Nessun tipo Supabase nei widget. | Coerenza con l'admin; test veloci con i finti. |
| D5 | **Gli ordini il cliente li legge solo da RPC** (`my_orders`, `my_order`) che non restituiscono `rider_id` né colonne interne; la posizione del rider solo da `my_order_tracking`. Si **toglie al cliente la SELECT diretta su `rider_locations`** (la riga contiene `rider_id` e la Realtime la spedirebbe intera). Realtime su `orders` del cliente usata **solo come segnale** (il contenuto dell'evento si scarta e si rilegge con la RPC), con polling di riserva. | Attua decisions §15.1 M6 («la Fase 2 userà una vista o una RPC»). Rischio residuo accettato e documentato: l'evento Realtime grezzo di `orders` contiene ancora `rider_id` (UUID opaco, profili dei rider non leggibili, §15.1). |
| D6 | **Posizione del rider con polling** di `my_order_tracking` ogni 5 s solo mentre la schermata dell'ordine è visibile e l'ordine è `in_consegna`. | Dopo D5 la Realtime su `rider_locations` non arriva più al cliente; con il limite di 3 s del rider, 5 s bastano. Carico trascurabile ai volumi di una hamburgeria. |
| D7 | **Regola fedeltà leggibile da tutti** tramite RPC `loyalty_program()` (solo modalità, valore e nomi delle categorie, premi attivi), non aprendo la tabella `loyalty_rules`. | Chiude il limite noto del README §12 senza esporre colonne amministrative. |
| D8 | **Versione dell'informativa marketing inviata dall'app**: nuova RPC `set_marketing_consent(p_token, p_granted, p_policy_version)`; il trigger esistente `log_marketing_consent` preferisce la versione della transazione e ripiega su `app_setting('marketing_policy_version')`. `register_push_token` è chiamata dall'app sempre con consenso `null` (mai `true`). Dopo la revisione (decisions §20.1): si concede solo con la versione in vigore (`invalid_policy_version` altrimenti; l'app ricarica l'informativa e la ripropone), `register_push_token(..., true)` → `invalid_request`, nessuna scrittura diretta di `marketing_consent` dai client. | Il registro deve riportare la versione del testo che il cliente ha davvero visto (decisions §17.2 M8). Nessun cambio di firma a funzioni esistenti. |
| D9 | **Consenso marketing solo con le notifiche attive** (il consenso è per dispositivo, sul token: decisions §17). Senza permesso di notifica il profilo mostra «Attiva le notifiche per ricevere le promozioni». | Le promozioni arrivano solo come push; non esiste un canale email marketing. |
| D10 | **Eliminazione account in SQL**: RPC `delete_my_account()` che anonimizza gli ordini e cancella l'utente da `auth.users` (le cascate esistenti tolgono profilo, token, punti, registro consensi, coda). **Esportazione dati**: RPC `export_my_data()` → file JSON condiviso con il foglio di condivisione di sistema. **Eliminazione** solo per il ruolo `customer`; **esportazione** aperta a ogni ruolo con `scope: 'app_clienti'` (contiene solo ciò che l'utente ha fatto come cliente: decisions §20.1). | Richiesto da Apple, Google Play e GDPR (spec §7). Una sola transazione, testabile con pgTAP. **Da verificare su staging** che il proprietario delle funzioni possa cancellare da `auth.users`; ripiego già progettato nel Blocco A (Edge Function con `auth.admin.deleteUser`). |
| D11 | **Recupero password e conferma email con codice di 6 cifre** (`verifyOTP`), non con link. | Funziona uguale su Android, iOS e web, senza configurare collegamenti di ritorno; il titolare deve solo cambiare due modelli email in Supabase (README). |
| D12 | **Ospite**: consulta menu, novità, fedeltà, promozioni e può riempire il carrello; al checkout gli si chiede di accedere o registrarsi e il carrello resta. | Spec §5: ordini solo registrati, ma non si perde il carrello. |
| D13 | **Lecce solo consultazione** guidata dai dati: si può ordinare in una sede solo se `orders_supported` (altrimenti «Il menu di questa sede è solo da consultare»); se `orders_supported` ma non `orders_enabled` → «Gli ordini sono sospesi in questo momento». | Abilitare Lecce resta un cambio di configurazione (spec §2). |
| D14 | **Orario indicativo a fasce di 15 minuti**, da adesso + `min_lead_minutes` (arrotondato al quarto d'ora successivo) fino a 7 giorni, solo dentro gli orari della sede, calcolate **sempre nel fuso Europe/Rome** con il pacchetto `timezone` (mai il fuso del telefono). «Prima possibile» solo se la sede è aperta adesso. | Stesse regole del server (`place_order`, decisions §2 e §7); il cliente può avere il telefono in un altro fuso, a differenza dei tablet. |
| D15 | **Idempotenza**: la chiave dell'ordine nasce al primo tocco su «Invia ordine» e si salva insieme a un'impronta del carrello e dei dati del checkout; si riusa a ogni nuovo tentativo finché carrello e dati non cambiano o l'ordine non è confermato. | Spec §6 «doppio invio»: un ritento dopo rete persa o app chiusa restituisce lo stesso ordine (`place_order` passo 2). |
| D16 | **Coordinate di consegna facoltative**: pulsante «Sono all'indirizzo di consegna: usa la mia posizione» (`geolocator`, permesso «mentre usi l'app», accuratezza ≤ 100 m altrimenti scartata). Nessun servizio di geocodifica nella v1. L'indirizzo scritto resta obbligatorio. | Senza costi né fornitori: abilita «il rider è vicino» (0013) e la destinazione precisa per il rider. Geocodifica rinviata (spec 1b §6.2). |
| D17 | **Notifiche in primo piano**: con l'app aperta si mostra un banner interno (e si aggiorna l'ordine), nessun pacchetto di notifiche locali. Canali Android `orders` (importanza alta), `promotions` e `info` (importanza predefinita) creati in Kotlin all'avvio del processo, come `StaffApplication`; canale predefinito FCM = `info`. | Stesso schema del pannello (decisions §13–§14); id identici a `push_templates.ts`. |
| D18 | **iOS nella v1 senza immagini nelle notifiche** (niente estensione Notification Service); `send-push` aggiunge `apns` con scadenza, priorità, collapse id e suono. | L'estensione richiede Xcode e firma: si aggiunge in Fase 4 se serve. |
| D19 | **Indirizzo salvato solo sul telefono** (ultimo indirizzo e note usati, `shared_preferences`), nessuna tabella nuova. Cambio email non offerto nella v1. | Minimo indispensabile; la tabella indirizzi della spec resta un limite noto. |
| D20 | **Firebase: stessa console, nuova app Android** `it.hamburgeria.app` (e più avanti iOS) nello **stesso progetto** dell'app di gestione; `google-services.json` e `GoogleService-Info.plist` **mai nel repository** (`.gitignore` già copre `apps/*/android/app/google-services.json`; si aggiunge il plist). Senza file l'app si compila e funziona senza push. | Un solo `FIREBASE_SERVICE_ACCOUNT` invia a tutte le app del progetto; nessun cambio ai secret. |

---

## 1. Vincoli globali

- **Nessun dato fidato dal client:** totale, punti, premi, stato, orario promesso li decide il server. L'app mostra un totale stimato con la stessa formula (decisions §2 «0003») e, dopo l'invio, quello restituito dal server.
- **Mai testo grezzo del server nell'interfaccia:** ogni errore passa da una funzione di traduzione (`describe…Error`) con messaggi italiani brevi; codice sconosciuto → «Qualcosa non ha funzionato. Riprova tra poco.».
- **Configurazione solo da `--dart-define`:** `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `MAP_TILE_URL`, `MAP_TILE_ATTRIBUTION`. Mai la service role key. Senza Supabase → `ConfigErrorPage`.
- **Tempo:** il server conserva istanti UTC; l'app li mostra e li calcola in Europe/Rome (D14). I test girano sia con `TZ=UTC` sia con `TZ=Europe/Rome` e devono dare lo stesso esito.
- **Accessibilità:** testo fino al 200% senza tagli (test con `textScaler: TextScaler.linear(2)` sulle schermate principali), aree toccabili ≥ 48 dp (`androidTapTargetGuideline`, `iOSTapTargetGuideline`), contrasto (`textContrastGuideline`), etichette `Semantics` su immagini, prezzi («8 euro e 50») e icone; nessuna informazione affidata solo al colore (stato dell'ordine con testo).
- **Offline gentile:** menu e sedi dall'ultima copia salvata con l'avviso «Sei offline: il menu potrebbe non essere aggiornato»; invio dell'ordine e azioni sull'account disattivati con spiegazione; nessuna schermata bianca.
- **Privacy:** nessun token, email, telefono o indirizzo nei log (`debugPrint` solo con tipi di errore). Il cliente non legge mai `rider_id`, profili di altri o dati dello staff.
- **Testi** in italiano semplice, frasi brevi, seconda persona singolare.

## 2. Domande di revisione (cosa il revisore deve provare a rompere)

1. Un cliente che legge l'ordine, la posizione o i dati di un altro cliente (RPC con un `order_id` altrui, Realtime, tabella `rider_locations`) → nulla.
2. Un doppio tocco su «Invia ordine», o un ritento dopo un timeout, crea due ordini → mai.
3. Un ospite o un utente di Lecce riesce a inviare un ordine dall'interfaccia → mai (e il server comunque risponde `not_authenticated` / `orders_disabled`).
4. Un orario scelto nell'app fuori dagli orari della sede o con il telefono in un altro fuso → l'app non lo offre; il server lo rifiuta comunque.
5. Il consenso marketing registrato con una versione diversa da quella mostrata, o concesso senza un'azione esplicita → mai.
6. L'eliminazione dell'account lascia dati personali sugli ordini, oppure riesce con un ordine in corso → mai.
7. Logout: il dispositivo continua a ricevere le notifiche dell'utente uscito → no (annullamento del token prima di `signOut`).

---

## 3. Struttura dei file

```
supabase/migrations/0019_customer_app.sql        letture per l'app clienti (Blocco A)
supabase/migrations/0020_customer_privacy.sql    consenso con versione, esportazione, eliminazione (Blocco A)
supabase/tests/17_customer_app.sql               pgTAP 0019
supabase/tests/18_customer_privacy.sql           pgTAP 0020
supabase/tests/11_rider_location.sql             aggiornato (il cliente non legge più la tabella)
supabase/functions/_shared/fcm.ts, push_templates.ts (+ test)   blocco apns (Blocco A)
scripts/e2e-sql.sh                               sezione (p) cliente (Blocco A)

apps/customer/
  pubspec.yaml, analysis_options.yaml, README.md (breve, rimanda al README principale)
  assets/legal/informativa_marketing.md          testo + versione (da confermare)
  assets/legal/informativa_privacy.md            segnaposto (da confermare)
  android/ (namespace it.hamburgeria.app; CustomerApplication.kt con i canali; manifest con
           schema hamburgeria, POST_NOTIFICATIONS, posizione "mentre usi l'app")
  ios/     (bundle it.hamburgeria.app; Info.plist con CFBundleURLTypes, UIBackgroundModes
           remote-notification, NSLocationWhenInUseUsageDescription; nessun plist Firebase)
  web/
  lib/
    main.dart, app.dart, router.dart, config_error_page.dart, theme.dart
    core/  supabase_client.dart, errors.dart, rome_time.dart, money.dart, opening_hours.dart,
           key_value_store.dart, deep_links.dart, expect_row.dart, refresh_feed.dart
    auth/  auth_repository.dart, session.dart, login_page.dart, signup_page.dart,
           verify_code_page.dart, reset_password_page.dart, auth_errors.dart, account_gate.dart
    home/  splash_page.dart, home_page.dart, location_switcher.dart, register_banner.dart
    menu/  menu_models.dart, menu_repository.dart, menu_cache.dart, menu_page.dart,
           product_page.dart, product_choice.dart (validazione gruppi, prezzo riga)
    news/  news_repository.dart, news_list.dart, news_detail_page.dart,
           campaigns_repository.dart, campaign_page.dart
    loyalty/ loyalty_models.dart, loyalty_repository.dart, loyalty_page.dart
    cart/  cart_models.dart, cart_controller.dart, cart_page.dart
    checkout/ checkout_page.dart, time_slots.dart, checkout_form.dart, order_submitter.dart,
           place_order_errors.dart, location_fix.dart (geolocator dietro interfaccia)
    orders/ orders_models.dart, orders_repository.dart, orders_page.dart,
           order_detail_page.dart, order_status_text.dart
    tracking/ tracking_repository.dart, tracking_view.dart, map_config.dart (copiato)
    push/  push_token_source.dart, fcm_push_token_source.dart, messaging_facade.dart,
           firebase_messaging_facade.dart, push_setup.dart, push_registrar.dart,
           push_open.dart, notification_permission.dart, foreground_banner.dart
    consent/ consent_repository.dart, marketing_policy.dart, consent_sheet.dart
    profile/ profile_repository.dart, profile_page.dart, delete_account_page.dart,
           export_data.dart
    shell/  app_shell.dart (barra in basso: Home, Menu, Ordini, Profilo)
  test/  (stessa struttura; support/fakes.dart con i repository finti)
.github/workflows/ios-build.yml                  solo avvio manuale (Blocco F)
```

---

## Blocco A — Backend per il cliente (migrazioni 0019–0020, `send-push` iOS)

Regole comuni: decisions §1 (security definer, `search_path = ''`, nomi qualificati, `revoke all … from public, anon, authenticated, service_role` e poi grant minimi, errori `P0001` con codice nudo, NULL-safety). Funzioni stabili (`stable`) dove leggono soltanto.

### A1. `0019_customer_app.sql`

**`public.my_orders(p_limit int default 20, p_before timestamptz default null)`**
`returns table(id uuid, location_id uuid, location_name text, type public.order_type, status public.order_status, time_mode public.time_mode, requested_time timestamptz, promised_time timestamptz, subtotal numeric, delivery_fee numeric, total numeric, customer_name text, phone text, email text, address text, address_notes text, note text, created_at timestamptz, delivered_at timestamptz, rider_assigned boolean, items jsonb)`
- Solo gli ordini con `user_id = auth.uid()`, `created_at < coalesce(p_before, 'infinity')`, ordinati `created_at desc, id desc`, al massimo `p_limit`.
- `items` = array ordinato per `position` di `{product_name, quantity, unit_price, addons, removed_ingredients, is_reward}` (mai `product_id` nullo come errore).
- `rider_assigned` = `rider_id is not null` (unico segno del rider, D5).
- Errori: `not_authenticated`; `invalid_request` se `p_limit` è null o fuori 1..50.
- EXECUTE solo `authenticated`.

**`public.my_order(p_order_id uuid)`** — stesse colonne, una riga; `order_not_found` se l'ordine non esiste **o** è di un altro (nessuna distinzione: non si rivela l'esistenza).

**`public.my_order_tracking(p_order_id uuid) returns jsonb`**
- `{order_id, status, type, promised_time, dest: {lat, lng} | null, rider: {lat, lng, accuracy_m, heading, recorded_at} | null}`.
- `rider` valorizzato solo se l'ordine è `in_consegna`, ha un rider e la riga di `rider_locations` ha lo **stesso** `rider_id` dell'ordine (difesa: una riga orfana non si mostra). Mai `rider_id`, nome o telefono del rider.
- Errori: `not_authenticated`, `order_not_found` (inesistente o altrui).

**Policy di `rider_locations`:** `drop policy rider_locations_select` + `create policy rider_locations_select` con i soli rami rider della riga, admin, staff della sede (tolto `o.user_id = auth.uid()`). Commento con il motivo (D5). Il pannello non cambia.

**`public.loyalty_program() returns jsonb`** (EXECUTE `anon, authenticated`)
- `{rule: {mode, points_per_unit, categories: [nomi] | null} | null, rewards: [{id, name, points_cost}]}`; regola = l'unica attiva; `categories` null = tutte; premi attivi ordinati per `points_cost, name`.
- Non rivela id delle regole né regole inattive.

**`public.public_campaigns(p_limit int default 10)`** `returns table(id uuid, kind text, title text, body text, image_url text, deep_link text, sent_at timestamptz)` e **`public.public_campaign(p_campaign_id uuid) returns jsonb`** (EXECUTE `anon, authenticated`)
- Solo campagne `sent` o `sending` con `send_started_at` negli ultimi 30 giorni; elenco ordinato per data desc, `p_limit` 1..20 (`invalid_request`).
- Mai segmento, conteggi, autore, stato interno. `public_campaign` → `campaign_not_found` se non pubblica.
- Serve alla schermata del collegamento `hamburgeria://promo/<id>` e alla sezione «Promozioni e avvisi» della home (le campagne non contengono dati personali, decisions §17). Nota da scrivere: le campagne con segmento per sede diventano visibili a tutti nell'app (contenuto generico: accettato).

### A2. `0020_customer_privacy.sql`

**`public.set_marketing_consent(p_token text, p_granted boolean, p_policy_version text) returns void`**
- Errori in quest'ordine: `not_authenticated`; `invalid_request` (`p_granted` null, `p_policy_version` null, vuota, oltre 100 caratteri o con caratteri fuori da `[A-Za-z0-9._-]`); `token_not_found` (nessuna riga del chiamante con quel token e `app = 'customer'`).
- `perform set_config('hamburgeria.consent_policy_version', p_policy_version, true)`, poi `update public.push_tokens set marketing_consent = p_granted where token = p_token and user_id = auth.uid() and app = 'customer'`. Stesso valore → nessuna riga di registro (il trigger registra solo i cambi).
- **`log_marketing_consent()`** ridefinita con `create or replace` (stessa firma, stessi privilegi; corpo copiato da 0018 cambiando solo la versione): `coalesce(left(nullif(btrim(current_setting('hamburgeria.consent_policy_version', true)), ''), 100), left(public.app_setting('marketing_policy_version'), 100))`. Il test di catalogo di 16 («nessuna funzione legge `app.settings.*` direttamente») deve restare verde.

**`public.export_my_data() returns jsonb`** (solo `authenticated`)
- `{generated_at, profile: {full_name, phone, email, registered_at}, orders: [stesso formato di my_orders, tutti], loyalty: {balance, movements: [{reason, delta, order_id, created_at}]}, marketing_consent_log: [{granted, policy_version, created_at}], devices: [{platform, app, marketing_consent, created_at}]}`.
- Mai i token push, mai `rider_id`, mai colonne interne (`last_alert_at`, `near_notified_at`, `rider_shift_id`, `idempotency_key`). `registered_at` = `auth.users.created_at` (null se non leggibile: la colonna non esiste nello stub locale di `bootstrap.sql`, da aggiungere lì).
- Errori: `not_authenticated`.

**`public.delete_my_account() returns void`** (solo `authenticated`)
1. `not_authenticated`.
2. Blocco `for update` della riga del profilo (stesso blocco di `place_order` passo 4: un ordine concorrente o attende o fa attendere). Profilo assente → `not_authenticated`.
3. Ruolo diverso da `customer` → `forbidden` (gli account di staff, admin e rider li gestisce l'admin).
4. Un ordine del chiamante in `nuovo, accettato, in_preparazione, pronto, in_consegna` → `open_orders`.
5. Anonimizzazione degli ordini del chiamante: `customer_name = null, phone = '', email = null, address = null, address_notes = null, note = null, dest_lat = null, dest_lng = null`. Restano importi, righe, sede, stato, orari, campi del rider (report di turno e contabilità).
6. `delete from auth.users where id = auth.uid()` → cascate esistenti: `profiles`, `push_tokens`, `loyalty_ledger`, `consent_log`, `notifications_outbox`; `orders.user_id` diventa null.
- **Ripiego se su Supabase ospitato il passo 6 non è consentito** (verifica in checklist di staging): la funzione si divide in `anonymize_my_account()` (passi 1–5 più cancellazione di token, registro punti e consensi) e l'Edge Function `delete-account` (verifica il JWT, chiama la RPC con il JWT dell'utente, poi `auth.admin.deleteUser` con service role). Non si costruisce finché la verifica non fallisce.

### A3. `send-push` per iOS
- `FcmMessage` aggiunge `apns?: { headers: Record<string,string>; payload: { aps: { sound?: string; 'thread-id'?: string } } }`.
- `build()` aggiunge per ogni messaggio: `apns-expiration` = ora + TTL del tipo (secondi epoch, stringa), `apns-priority` `10` per HIGH e `5` per NORMAL, `apns-collapse-id` = tag (≤ 64 byte), `apns-push-type: alert`, `aps.sound: 'default'` solo per i tipi dei clienti dell'area ordini (`order_*`, `rider_near`), `thread-id` = canale. Nessuna immagine su iOS (D18). Nessun cambio ai messaggi Android.
- `fcmPayloadBytes` include `apns` nel calcolo dei 4000 byte (decisions §17.2 M2).

### A4. Test richiesti
- **`17_customer_app.sql`** (pgTAP): matrice per ogni funzione (cliente proprietario, altro cliente, staff della sede, admin, rider, anon, senza sessione); `my_orders` con paginazione (`p_before`), limite 0/51/null, ordinamento stabile a parità di `created_at`, righe nell'ordine di `position`, premi; **nessuna colonna `rider_id`** nella firma (catalogo `pg_get_function_result`) e `rider_assigned` corretto; `my_order` di un altro → `order_not_found` identico all'inesistente; `my_order_tracking`: nulla prima di `in_consegna`, posizione con rider uguale, nascosta con riga orfana di un altro rider, nascosta dopo il completamento; il cliente **non legge più** `rider_locations` (select diretta vuota) mentre rider, staff della sede e admin sì; `loyalty_program` da anon (regola attiva, categorie per nome, nessuna regola inattiva, premi inattivi esclusi); `public_campaigns`/`public_campaign`: bozza, programmata, annullata, più vecchia di 30 giorni → esclusa; nessun campo `segment`/`recipients_count`; catalogo e ACL esatte (security definer, `search_path=''`, EXECUTE).
- **`18_customer_privacy.sql`**: `set_marketing_consent` errori in ordine, riga di `consent_log` con la versione passata, ripiego su `app.settings.marketing_policy_version` quando il consenso cambia da `register_push_token`, nessuna riga se il valore non cambia, token di un altro utente o di app `staff` → `token_not_found`; `export_my_data` contiene solo i dati del chiamante e nessun token; `delete_my_account`: `open_orders` per ogni stato aperto, `forbidden` per staff/admin/rider, anonimizzazione esatta campo per campo (verificata da superutente), cascate (profilo, token, punti, consensi, coda), ordini rimasti con `user_id` null e importi intatti, report di turno del rider ancora calcolabile con nome null; catalogo e ACL.
- **`11_rider_location.sql`** aggiornato: l'asserzione «il cliente legge la posizione» diventa «il cliente non la legge dalla tabella e la legge da `my_order_tracking`».
- **`e2e-sql.sh` sezione (p)**: cliente che ordina, legge con `my_orders`, segue con `my_order_tracking` mentre il rider invia la posizione, esporta, prova a eliminare con ordine aperto (`open_orders`), poi elimina dopo il completamento; **corsa reale** `place_order` tenuta aperta vs `delete_my_account` (la seconda attende il blocco del profilo e poi risponde `open_orders`), con lo stesso schema di attesa su `pg_stat_activity` di §15.1.
- **Deno**: `apns` presente per ogni tipo, scadenza = ora + TTL, priorità 10/5, collapse id = tag, suono solo per i tipi ordine; calcolo byte con `apns`.
- **Mutazioni** (registro come §17.1): togliere il filtro `user_id = auth.uid()` in ciascuna RPC; restituire la posizione con `rider_id` diverso; lasciare il ramo cliente nella policy; togliere `open_orders`; togliere un campo dell'anonimizzazione; togliere il blocco del profilo (rilevato dalla corsa e2e); ignorare la versione passata; `public_campaign` senza filtro di stato.

### A5. Criteri di fatto
pgTAP 19/19 file verdi; e2e-sql verde con la sezione (p) e la corsa; Deno verde, `deno check` e `deno lint` puliti; mutazioni rilevate o motivate come equivalenti; `decisions.md` §20 con le scelte; README: limiti noti aggiornati (regola fedeltà, cancellazione account, `rider_locations`), checklist di staging con «`delete_my_account` cancella davvero da `auth.users`» e «Realtime `orders` per il cliente».

### A6. Rischi
- Permesso su `auth.users` in Supabase ospitato (ripiego progettato).
- Rimuovere il ramo cliente da `rider_locations` cambia un comportamento già testato: aggiornare 11 e l'e2e nello stesso commit.
- **Ordine di rilascio:** prima `send-push`, poi `db push` (decisions §17.2 I3); 0019–0020 non richiedono una `send-push` nuova, ma vanno in produzione prima della prima versione dell'app.

---

## Blocco B — Scheletro dell'app, accesso, tema, navigazione

### B1. Progetto
- `flutter create --org it.hamburgeria --project-name customer --platforms android,ios,web apps/customer`, poi: namespace e `applicationId` `it.hamburgeria.app`, pacchetto Kotlin `it.hamburgeria.app`, `minSdk = maxOf(flutter.minSdkVersion, 24)`, firma da `key.properties` come l'admin, plugin Google Services applicato **solo se** esiste `google-services.json` (stesso blocco di `apps/admin/android/app/build.gradle.kts`).
- Bundle iOS `it.hamburgeria.app`, `CFBundleDisplayName` «Hamburgeria», `CFBundleURLTypes` con schema `hamburgeria`, `UIBackgroundModes: remote-notification`, `NSLocationWhenInUseUsageDescription` «Serve solo a indicare al rider dove consegnare, se lo scegli tu.». `.gitignore`: `apps/*/ios/Runner/GoogleService-Info.plist`.
- `pubspec.yaml`: dipendenze dell'elenco «Tecnologie» con le stesse versioni maggiori dell'admin dove coincidono; `flutter_lints` in dev.

### B2. Configurazione e avvio
- `core/supabase_client.dart`: `isSupabaseConfigured`, `initializeSupabase()` (come admin, `publishableKey` da `SUPABASE_ANON_KEY`).
- `main.dart`: senza configurazione → `ConfigErrorApp`; altrimenti `Supabase.initialize`, `initPushSetup` (FCM su Android e iOS con Firebase configurato, altrimenti «nessun push»), `tz.initializeTimeZones()`, `ProviderScope` con **tutti** i repository sovrascritti, `CustomerApp` con `MaterialApp.router`.
- `theme.dart`: `buildAppTheme()` da un colore seme provvisorio (`Colors.deepOrange`, **da confermare** con i colori del logo), tema chiaro e scuro, testi con contrasto AA verificato dai test.

### B3. Accesso
- `AuthRepository` astratto:
  `Stream<String?> userIdChanges()` (solo quando l'id cambia, come admin), `String? get currentUserId`, `String? get currentEmail`,
  `Future<void> signIn({required String email, required String password})`,
  `Future<SignUpResult> signUp({required String email, required String password, required String fullName, required String phone})` (metadati `full_name`, `phone` letti da `handle_new_user`),
  `Future<void> verifySignupCode({required String email, required String code})`,
  `Future<void> resendSignupCode(String email)`,
  `Future<void> sendPasswordResetCode(String email)`,
  `Future<void> resetPasswordWithCode({required String email, required String code, required String newPassword})`,
  `Future<void> signOut()`.
  Implementazioni `SupabaseAuthRepository` e `FakeAuthRepository` (test).
- `auth_errors.dart`: `describeAuthError(Object e) → String`: credenziali errate → «Email o password non corrette»; email non confermata → «Conferma la tua email con il codice che ti abbiamo inviato» (con pulsante per inserire il codice); email già registrata → «Questa email è già registrata: accedi o recupera la password»; codice errato o scaduto → «Codice non valido o scaduto: chiedine uno nuovo»; troppi tentativi → «Troppi tentativi: riprova tra qualche minuto»; rete → «Connessione assente: controlla internet e riprova»; altro → generico. **Per il recupero password** la risposta è sempre «Se l'email è registrata, ti abbiamo inviato un codice» (non si rivela se l'account esiste).
- Validazione dei moduli: email con `@` e dominio; password ≥ 8 caratteri; nome 1..100 caratteri ripuliti; telefono `^\+?[0-9 ]{6,20}$` con almeno 6 cifre e al massimo 30 caratteri (limite di `place_order`); casella obbligatoria «Ho letto l'informativa privacy» con link al testo.
- `session.dart`: `currentCustomerProvider` (profilo letto da `profiles` per l'id: `full_name`, `phone`, `email`, `role`). Un utente con ruolo diverso da `customer` può usare l'app (ordina come chiunque) ma nel profilo non vede «Elimina account» (D10).
- Schermate: `LoginPage` («Accedi», «Password dimenticata?», «Crea un account», «Continua senza account»), `SignupPage`, `VerifyCodePage` (6 cifre, «Invia di nuovo» con attesa di 60 s), `ResetPasswordPage` (email → codice + nuova password). Pulsanti disattivati durante la chiamata (nessun doppio invio).

### B4. Navigazione
- `router.dart`: `/splash`, `/` (home), `/menu?location=<id>`, `/product/:id?location=<id>`, `/news/:id`, `/promo/:id`, `/cart`, `/checkout`, `/orders`, `/orders/:id`, `/loyalty`, `/profile`, `/profile/delete`, `/login?next=<percorso>`, `/signup`, `/verify`, `/reset`. Schermate per soli registrati (`/checkout`, `/orders…`, `/profile/delete`) con redirect a `/login?next=…`.
- `core/deep_links.dart`: `String? routeForLink(Uri uri)` — elenco chiuso identico a `campaign_deep_link_ok` (0015): `hamburgeria://promo/<uuid>` → `/promo/<id>`, `…/news/<uuid>` → `/news/<id>`, `…/product/<uuid>` → `/product/<id>`, `…/menu` con `?location=<uuid>` facoltativo → `/menu?location=…`; più `hamburgeria://orders/<uuid>` per il tocco sulle notifiche d'ordine (costruito dall'app dai dati `order_id`, mai ricevuto da fuori). UUID solo minuscoli; tutto il resto → null (si apre la home).
- `shell/app_shell.dart`: barra in basso Home / Menu / Ordini / Profilo con il numero di articoli del carrello sul pulsante del carrello.

### B5. Test
- Widget: `ConfigErrorPage`; login (validazione italiana, errore mappato, pulsante disattivato in volo, «Continua senza account»); registrazione (tutti i campi, casella privacy obbligatoria, metadati inviati); codice (6 cifre, reinvio con attesa); recupero (messaggio neutro); redirect delle schermate riservate e ritorno a `next` dopo l'accesso; `userIdChanges` distinto (un rinnovo del token non ricarica il profilo).
- Unit: `routeForLink` (ogni forma valida, maiuscole, UUID non validi, percorsi extra, schemi diversi, query sconosciute); `describeAuthError` (ogni ramo).
- Mutazioni: redirect di `/checkout` tolto; maiuscole accettate nel parser; recupero che rivela «email non registrata».

### B6. Criteri di fatto e rischi
`flutter analyze` pulito, `flutter test` verde (anche `TZ=UTC` e `TZ=Europe/Rome`), `flutter build web` e `flutter build apk --debug` riusciti. **Rischio:** i modelli email con codice vanno cambiati dal titolare in Supabase prima della prova (README); senza modifica arrivano link che l'app non usa → la checklist lo dice.

---

## Blocco C — Home, menu per sede, novità, promozioni, fedeltà

### C1. Dati
- `MenuRepository`:
  `Future<List<Location>> locations()` (tabella `locations`: `id, name, address, opening_hours, orders_enabled, orders_supported, delivery_fee, min_lead_minutes`),
  `Future<Menu> menu(String locationId)` (una lettura annidata da `location_products` con prodotti, categorie, gruppi, opzioni, ingredienti; scarta i non disponibili su uno dei due livelli e le opzioni non disponibili; prezzo effettivo = `price_override ?? base_price`; categorie per `sort_order, name`, prodotti per nome).
- `MenuCache` (sopra `KeyValueStore`, astrazione di `shared_preferences`): salva sedi e menu per sede con data e versione di formato; in caso di errore di rete restituisce la copia con `stale: true`; formato sconosciuto → ignorato.
- `NewsRepository.latest({String? locationId, int limit = 20})` (`news` pubblicate, `location_id is null or = sede`, `published_at desc`), `byId(id)`.
- `CampaignsRepository.recent()` (`public_campaigns`), `byId(id)` (`public_campaign`).
- `LoyaltyRepository`: `program()` (`loyalty_program`), `balance()` (`loyalty_balance(auth.uid())`, solo registrati), `movements({int limit = 50})` (`loyalty_ledger` del cliente).

### C2. Schermate
- **Splash** (logo provvisorio, **da confermare**) mentre si caricano sessione e sedi (al massimo 3 s, poi la home con quello che c'è).
- **Home:** selettore di sede (Lequile predefinita la prima volta, poi l'ultima scelta salvata), stato della sede («Aperto ora», «Chiuso: apre alle 19:00», «Ordini sospesi», «Solo consultazione»), pulsante «Ordina a Lequile» / «Guarda il menu», **banner di registrazione** per gli ospiti («Registrati per ordinare a Lequile, accumulare punti e ricevere le novità»), riquadro fedeltà (ospite: regola e premi; registrato: saldo e prossimo premio), **novità** della sede, **promozioni e avvisi** recenti.
- **Menu:** categorie a schede, prodotti con foto (`Image.network` con segnaposto e `semanticLabel`), prezzo, descrizione breve; avviso offline. In sede di sola consultazione nessun pulsante di aggiunta e un avviso fisso.
- **Prodotto:** gruppi di aggiunte con regole (scelta singola = radio, multipla = caselle con «scegli fino a N», obbligatorio evidenziato), ingredienti rimuovibili («Senza cipolla»), quantità 1..20, prezzo della riga aggiornato, «Aggiungi al carrello» abilitato solo con le regole rispettate. Funzione pura `ProductChoice.validate(product) → List<GroupProblem>` e `ProductChoice.linePrice` = `(unit + somma aggiunte) × quantità` (esempio canonico 8,00 + 1,50 + 1,00 + 2,00 = 12,50, decisions §2).
- **Novità** (dettaglio con immagine e data), **Promozione** (`/promo/:id`: titolo, testo, immagine, eventuale pulsante che segue il suo `deep_link`; non trovata → «Questa promozione non è più disponibile»).
- **Fedeltà:** come funziona («Ogni 1 € speso = 1 punto», categorie), premi con punti necessari e barra di avanzamento, movimenti recenti con descrizioni («Punti dall'ordine del 12/12», «Premio riscattato», «Punti restituiti»).

### C3. Test
- Unit: prezzo effettivo per sede; filtro disponibilità (prodotto, sede, opzione); ordinamento; `linePrice` (esempio canonico, quantità 2); `validate` (min, max, gruppo obbligatorio non scelto, gruppi non scelti con min 0); `MenuCache` (salva, rilegge, copia vecchia con errore di rete, formato sconosciuto); stato della sede da `opening_hours` (stessa funzione `isOpenAt` del Blocco D, punto D1).
- Widget con repository finti: home ospite vs registrato; Lecce senza pulsanti di aggiunta (verificato con i finder, come §3 per lo staff); sede sospesa; menu offline con avviso; prodotto con gruppo obbligatorio (pulsante disattivato finché non si sceglie); fedeltà con e senza regola attiva; promozione non trovata; accessibilità (testo al 200%, aree toccabili, contrasto) su home, menu e prodotto.
- Mutazioni: pulsante di aggiunta visibile a Lecce; `price_override` ignorato; massimo del gruppo non applicato.

### C4. Criteri di fatto e rischi
Come B6. **Rischi:** foto pesanti (servono URL di immagini già ridimensionate: nota per l'admin); prestazioni della lettura annidata con molti prodotti (misurare sul seed; se serve, una RPC `menu_for_location` in un blocco successivo).

---

## Blocco D — Carrello, checkout, ordini

### D1. Orari (funzioni pure, `core/opening_hours.dart`, `checkout/time_slots.dart`)
- `bool isOpenAt(Map<String, dynamic> hours, DateTime instantUtc)`: stessa semantica di `opening_hours_contains` (Europe/Rome, chiavi `mon..sun`, fasce semiaperte, `"24:00"` come fine, giorno assente = chiuso, dati non validi = chiuso).
- `DateTime? nextOpening(hours, nowUtc)` per «apre alle…».
- `List<DateTime> slots(Location loc, OrderType type, DateTime nowUtc)`: quarti d'ora da `now + min_lead_minutes` arrotondato al quarto successivo, fino a `now + 7 giorni`, solo dove `isOpenAt(opening_hours)` è vero e, **per la consegna**, anche `isOpenAt(delivery_hours ?? opening_hours)` (0021, decisions §21); raggruppati per giorno («Oggi», «Domani», «sab 21/12»).
- Casi di test copiati da quelli SQL di 03 (cambio dell'ora legale, `24:00`, lunedì chiuso, fascia che finisce esattamente adesso).

### D2. Carrello
- `CartLine(productId, name, unitPrice, options: [CartOption(id, name, price)], removedIngredients: [CartIngredient(id, name)], quantity)`; `Cart(locationId, lines, rewardId?)`.
- `CartController` (Notifier, salvato in `KeyValueStore` a ogni modifica): `add`, `setQuantity`, `remove`, `clear`, `applyReward`, `removeReward`. Un carrello è di **una** sede: aggiungere da un'altra sede chiede «Svuotare il carrello di Lequile?».
- Alla riapertura il carrello si **riconcilia** con il menu attuale: righe di prodotti o opzioni sparite o non disponibili si tolgono con un avviso che le nomina; prezzi ricalcolati dal menu attuale.
- Riepilogo: subtotale, consegna (solo consegna a domicilio: `fee` della zona scelta, o `locations.delivery_fee` se la sede non ha zone), totale stimato, «Da pagare alla consegna» / «Da pagare al ritiro» (contanti o POS).

### D3. Checkout (`/checkout`, solo registrati)
- **Zona e orario di consegna (0021, decisions §21):** per la consegna, se la sede ha zone attive (`delivery_zones` letta per sede, ordinata per `sort_order`, anche dagli ospiti), scelta obbligatoria del **comune da un elenco**: le zone normali con «Consegna 3 € · minimo 10 €», in fondo la zona `is_fallback` come «Altro comune (consegna 5 €)». Il **minimo** della zona si mostra nel carrello e nel checkout **prima dell'invio** («Mancano 2,00 € per l'ordine minimo di 10 € a Lequile», pulsante disattivato). Le **fasce di consegna** (`delivery_hours`, se null l'orario di apertura) sono orari di **arrivo** e si mostrano accanto all'orario («Consegne dalle 19:30 alle 23:15 · ultimo ordine a domicilio alle 22:45»); «Prima possibile» per la consegna solo se adesso + `min_lead_minutes` cade nella fascia (stessa regola del server, decisions §21.1). Sede con zone ma nessuna attiva: la consegna non si offre (solo asporto; il server risponde `delivery_unavailable`). Sede senza zone: tariffa unica come prima, nessuna scelta. L'asporto non mostra zona, tariffa né minimo. La zona scelta si ricorda sul telefono con l'indirizzo (D19).
- Campi: Consegna / Asporto; nome (dal profilo); telefono (dal profilo, obbligatorio); email (quella dell'account, modificabile per l'ordine); per la consegna indirizzo (obbligatorio, ≤ 300), «Citofono, scala, piano» (≤ 300, `p_address_notes`), pulsante facoltativo della posizione (D16); «Note per la cucina» (≤ 500, `p_note`); orario: «Prima possibile» (solo con sede aperta) o «Scegli un orario» (giorno + fascia, D14); premio facoltativo tra quelli con punti sufficienti (uno per ordine); riepilogo con totale stimato e modalità di pagamento.
- L'ultimo indirizzo e le note si ricordano sul telefono (D19).
- **`OrderSubmitter`**:
  `Future<SubmitResult> submit(CheckoutDraft draft)` dove `SubmitResult` = `Placed(orderId)` | `Failed(CheckoutProblem problem)` | `Unknown()` (rete persa dopo l'invio).
  Chiave di idempotenza: `PendingOrder(key, fingerprint)` salvato in `KeyValueStore`; `fingerprint` = hash stabile di sede, righe, premio e di tutti i campi del checkout. Stesso `fingerprint` → stessa chiave; diverso → chiave nuova (UUID v4). Si cancella dopo `Placed` (e si svuota il carrello) o quando il carrello viene svuotato.
  Chiamata: `place_order` con tutti i parametri per nome (`p_idempotency_key, p_location_id, p_type, p_time_mode, p_requested_time` in UTC ISO troncato al minuto, `p_phone, p_email, p_address, p_note, p_items` = `[{product_id, quantity, option_ids, removed_ingredient_ids}]`, `p_reward_id, p_customer_name, p_address_notes, p_dest_lat, p_dest_lng, p_zone_id` (solo consegna)).
  `Unknown` → «Non sappiamo se l'ordine è arrivato. Tocca "Riprova": non verrà inviato due volte.» (stessa chiave).
- **`place_order_errors.dart`** — `CheckoutProblem describePlaceOrderError(Object e, Cart cart)` per ogni codice di decisions §2 «0003» più quelli della 0011:
  `not_authenticated` → torna all'accesso; `orders_disabled` → «Gli ordini sono sospesi in questo momento»; `location_closed` → «Il locale ora è chiuso: scegli un orario»; `invalid_time` → «L'orario scelto non è più disponibile: scegline un altro» (ricalcola le fasce); `product_unavailable` (DETAIL = id) → «"Bacon Burger" non è più disponibile: toglilo dal carrello» con la riga evidenziata; `invalid_option` / `option_limit` → «Le aggiunte di "…" sono cambiate: aprilo e scegli di nuovo»; `invalid_ingredient` / `ingredient_not_removable` → analogo; `too_many_open_orders` → «Hai già 3 ordini in attesa di conferma: attendi che il locale li accetti»; `phone_required` / `address_required` → evidenzia il campo; `insufficient_points` → «Non hai più punti sufficienti per questo premio»; `invalid_reward` → «Questo premio non è più disponibile»; `empty_order`, `too_many_items`, `invalid_quantity`, `invalid_request` → «Controlla il carrello e riprova»; `idempotency_conflict` → nuova chiave e messaggio generico; `location_not_found` → «Sede non trovata: aggiorna l'app»; 0021: `invalid_zone` → rilegge le zone e chiede di scegliere di nuovo il comune; `below_minimum` (DETAIL jsonb `{subtotal, min_order}`) → «L'ordine minimo per la consegna nel tuo comune è 20 €: aggiungi qualcosa o scegli l'asporto»; `delivery_closed` → «A quest'ora non consegniamo: consegne dalle 19:30 alle 23:15 (scegli un altro orario o l'asporto)» (ricalcola le fasce); `delivery_unavailable` → «Le consegne sono sospese in questo momento: puoi ordinare d'asporto» (rilegge le zone e nasconde la consegna); altro → generico.
- Conferma: schermata «Ordine inviato!» con «Il locale deve ancora confermarlo: ti avviseremo con l'orario» e pulsante «Segui l'ordine».

### D4. Ordini
- `OrdersRepository`: `myOrders({DateTime? before})` (`my_orders`), `myOrder(id)` (`my_order`), `cancel(id)` (`cancel_order`), `Stream<void> changes(String userId)` (Realtime su `orders` con filtro `user_id=eq.<id>`, solo segnale, D5).
- `core/refresh_feed.dart` (versione ridotta del `LiveFeed` dell'admin, §19 I2): un caricamento alla volta, raggruppamento dei segnali, polling di riserva ogni 30 s **solo** con ordini aperti e schermata visibile, rilettura al ritorno in primo piano, risposte vecchie scartate.
- **Ordini:** «In corso» e «Passati», paginazione con «Carica altri».
- **Dettaglio:** stato in parole (`order_status_text.dart`):
  `nuovo` «Inviato: in attesa di conferma» · `accettato`/`in_preparazione` «Accettato, in lavorazione» · `pronto` «Pronto da ritirare» (asporto) / «Pronto, in attesa del rider» (consegna) · `in_consegna` «Consegnato al rider per la consegna» · `completato` «Completato» · `annullato` «Annullato».
  Orario: «Orario previsto: 20:15» (promesso), «Orario richiesto: 20:00 — in attesa di conferma», «Prima possibile — in attesa di conferma»; righe con **SENZA**/CON come il pannello; totale del server e modalità di pagamento; **«Annulla ordine»** solo se `nuovo` (con conferma; `invalid_transition` → «Il locale ha già preso in carico l'ordine: per annullarlo chiamalo»); da `in_consegna` la vista del Blocco E.

### D5. Test
- Unit: zone (elenco ordinato, fuori zona in fondo, minimo mancante, nessuna zona = tariffa unica), fasce di consegna diverse da quelle di apertura; `isOpenAt`/`slots` (casi SQL, ora legale, `TZ=UTC` e `TZ=Europe/Rome` con lo stesso esito); totale stimato (consegna solo per delivery); riconciliazione del carrello; `fingerprint` (stabile, cambia con ogni campo); `describePlaceOrderError` per ogni codice; parametri inviati a `place_order` (nomi, UTC, minuto, `p_items`).
- Widget: ospite al checkout → accesso e ritorno con il carrello; Lecce non arriva al checkout; «Prima possibile» disattivato a sede chiusa; fasce corrette; campi obbligatori per la consegna; **doppio tocco su «Invia ordine» nello stesso frame → una sola chiamata**; timeout → «Riprova» con **la stessa chiave**; carrello cambiato dopo un errore → chiave nuova; `product_unavailable` evidenzia la riga giusta; annullo solo in `nuovo`; dettaglio aggiornato da un segnale Realtime finto e dal polling; accessibilità su carrello, checkout e dettaglio.
- Mutazioni (punti critici): chiave rigenerata a ogni tentativo; `fingerprint` che ignora un campo (es. l'orario); orario in ora locale del telefono invece che Europe/Rome; pulsante «Invia ordine» non bloccato in volo; consegna addebitata all'asporto; «Annulla ordine» visibile in `accettato`.

### D6. Criteri di fatto e rischi
Come B6 più una prova manuale sul web contro un Supabase di prova (se disponibile) documentata in `progress.md`. **Rischi:** differenze di arrotondamento fra totale stimato e totale del server (si mostra sempre quello del server dopo l'invio); fasce calcolate con un orologio del telefono sbagliato (il server le respinge, l'app ricalcola).

---

## Blocco E — Tracciamento, notifiche, consenso, profilo e GDPR

### E1. Tracciamento
- `TrackingRepository.track(orderId)` → `Tracking(status, promisedTime, dest?, rider?)` da `my_order_tracking`.
- `TrackingView` nel dettaglio quando lo stato è `in_consegna`: `reason` di `my_order_tracking` (decisions §20.1) → `other_delivery_first` «Il rider ha un'altra consegna prima della tua», `stale` «Posizione non aggiornata», `none` nessuna mappa del rider (solo destinazione); polling ogni 5 s (D6) con la stessa regola «uno alla volta, solo visibile»; si ferma quando lo stato cambia (letto dal dettaglio, non dalla scomparsa della posizione: decisions §16.1 M1).
- Mappa `flutter_map` con tessere da `MAP_TILE_URL` (copia di `map_config.dart` dell'admin con lo stesso controllo: https, `{z}{x}{y}`, nessun server OpenStreetMap pubblico, host prudente), User-Agent `it.hamburgeria.app`, attribuzione «© OpenStreetMap contributors» sempre visibile e cliccabile (`Semantics(link: true)`), marker della destinazione (se c'è) e del rider, inquadratura automatica.
- **Ripieghi:** senza configurazione valida o con tessere che non si caricano (3 errori, come §19 M6) → nessuna mappa e un riquadro «Il rider è in viaggio verso di te» con l'ora dell'ultimo aggiornamento; nessuna posizione ancora → «Il rider è partito: la posizione apparirà a breve»; posizione più vecchia di 2 minuti → «Posizione non aggiornata da N minuti».

### E2. Notifiche
- Copia adattata dei file push dell'admin: `PushTokenSource` (FCM su Android e iOS, «nessuno» su web e senza Firebase), `PushRegistrar` con `app = 'customer'`, avviato per **qualunque** utente registrato (non solo `usesPanel`), stessi ritenti, `unregister` **prima** di `signOut`; `register_push_token(p_token, p_platform ('android'|'ios'), 'customer', null)`.
- Permesso: spiegato e chiesto **dopo** la registrazione o il primo accesso (pagina «Vuoi sapere quando il tuo ordine è pronto?» con «Attiva le notifiche» / «Non ora»), richiedibile dal profilo; mai all'avvio a freddo. Negato → nel profilo «Notifiche disattivate» con «Apri impostazioni».
- Apertura da notifica (tocco, anche ad app chiusa con `getInitialMessage`, messaggio conservato fino a quando il router è pronto, come `PushOpenBinding`): tipi `order_*`/`rider_near` → `/orders/<order_id>`; `campaign_*` → `routeForLink(deep_link)` se valido, altrimenti `/promo/<campaign_id>`. Un tocco d'ordine con un utente diverso o nessun utente → schermata d'accesso e poi «Ordine non trovato» se non è suo (la RPC risponde `order_not_found`).
- In primo piano (D17): banner interno con titolo e testo e tocco equivalente; i tipi d'ordine forzano anche un aggiornamento dell'ordine aperto.
- `CustomerApplication.kt`: canali `orders` («Ordini», alta), `promotions` («Promozioni», predefinita), `info` («Avvisi del locale», predefinita); manifest `com.google.firebase.messaging.default_notification_channel_id = info`. iOS: `setForegroundNotificationPresentationOptions` disattivato (si usa il banner interno), permesso con `requestPermission(alert, badge, sound)`.

### E3. Consenso marketing
- `assets/legal/informativa_marketing.md` con in testa `versione: marketing-2026-12-v1` (testo **da confermare** da un professionista; README: impostare anche `app.settings.marketing_policy_version` allo stesso valore come ripiego).
- `ConsentRepository`: `setMarketing({required String token, required bool granted, required String policyVersion})` (`set_marketing_consent`), `lastGranted()` (ultima riga di `consent_log` del cliente).
- `ConsentSheet`: testo breve («Vuoi ricevere promozioni e offerte dell'Hamburgeria? Al massimo circa una al giorno. Puoi cambiare idea quando vuoi dal profilo.»), link al testo completo, interruttore **spento per impostazione predefinita**, «Salva». Mostrato una volta dopo l'attivazione delle notifiche e dal profilo; dopo un nuovo accesso, se l'ultima scelta registrata era «sì», la home propone «Vuoi continuare a ricevere le promozioni?» (il consenso non si ripristina da solo: il dispositivo ne riceve uno nuovo solo con un'azione esplicita).
- Senza token (notifiche spente o web) l'interruttore è disattivato con la spiegazione (D9).

### E4. Profilo e diritti
- `ProfileRepository`: `load()`, `update({fullName, phone})` (tabella `profiles`, colonne con grant, `expectRow`), `exportData()` (`export_my_data`), `deleteAccount()` (`delete_my_account`).
- **Profilo:** nome e telefono modificabili, email in sola lettura, notifiche (stato e pulsante), promozioni (E3), «Scarica i miei dati» (file `i-miei-dati-hamburgeria.json` con il foglio di condivisione di sistema; web: download), «Informativa privacy», «Esci», «Elimina account».
- **Elimina account:** pagina che spiega cosa succede («Cancelleremo profilo, punti, preferenze e dispositivi. Gli ordini passati restano senza i tuoi dati, per la contabilità del locale. L'operazione non si può annullare.»), conferma scrivendo **ELIMINA**, poi `delete_my_account`, annullamento del token, `signOut` locale, home con «Account eliminato». Errori: `open_orders` → «Hai un ordine in corso: potrai eliminare l'account quando sarà concluso»; `forbidden` → «Questo account si gestisce dal locale»; `account_deletion_unavailable` → «Eliminazione non disponibile ora: riprova più tardi o contatta il locale» (nulla è stato cancellato, decisions §20.1); rete → generico. Dopo l'eliminazione riuscita: `signOut` e **pulizia dei dati locali** (carrello, cache del menu e degli ordini, preferenze legate all'utente, versione del consenso), anche se `signOut` fallisce per rete. Annullamento del token **prima** della RPC (dopo la cancellazione la sessione non può più farlo; la cascata lo toglie comunque).

### E5. Test
- Tracciamento: mappa assente senza configurazione (nessuna richiesta di tessere), avvisi di ripiego, posizione vecchia, polling fermo a schermata nascosta e a stato cambiato, nessun `rider_id` nei modelli.
- Notifiche: registrar con `app='customer'` per un cliente, ritenti, `unregister` prima di `signOut` (ordine delle chiamate verificato sul finto), cambio utente; instradamento di ogni tipo e collegamento non valido → home; tocco ad app chiusa conservato fino al router; banner in primo piano.
- Consenso: interruttore spento all'inizio; versione inviata = quella del file; senza token disattivato; proposta dopo un nuovo accesso solo se l'ultima scelta era sì.
- Profilo: modifica nome/telefono con validazione; esportazione (contenuto passato al condivisore finto, nome file); eliminazione solo dopo **ELIMINA** esatto, ordine delle chiamate (token, RPC, signOut), `open_orders` mappato; «Elimina account» nascosto per ruoli non cliente.
- Kotlin: nessun test automatico (come l'admin); verifica manuale in checklist.
- Mutazioni: consenso acceso per impostazione predefinita; versione fissa diversa dal file; `signOut` prima di `unregister`; eliminazione senza conferma scritta; mappa con server OSM pubblico ammesso; polling che continua a schermata nascosta.

### E6. Criteri di fatto e rischi
Come B6. **Rischi:** consegna reale delle push e canali verificabili solo su telefono con Firebase vero; iOS non verificabile qui (Blocco F).

---

## Blocco F — Build Android e iOS, guida per il titolare, revisione finale

### F1. Android (si fa qui)
- `flutter build apk --debug` e `--release` (firma di debug se manca `key.properties`), `flutter build appbundle --release` per il Play Store; verificare nel manifest finale `POST_NOTIFICATIONS`, posizione solo «coarse/fine» senza background, nessun permesso di archiviazione, schema `hamburgeria`.

### F2. iOS (cosa si può fare qui e cosa serve al titolare)
- **Qui (senza Mac):** cartella `ios/` generata e configurata (bundle, schema, Info.plist, modalità di background, testi dei permessi), dipendenze dichiarate; workflow `.github/workflows/ios-build.yml` **ad avvio manuale** che su un runner macOS esegue `flutter build ios --no-codesign` (prova che compila; consuma minuti macOS del piano GitHub).
- **Al titolare (README «App clienti: iOS»):** account Apple Developer (99 €/anno; per un'azienda serve il numero D-U-N-S); creare l'App ID `it.hamburgeria.app` con la capacità Push Notifications; creare una **chiave APNs (.p8)** e caricarla in Firebase (Impostazioni progetto → Cloud Messaging → app iOS); aggiungere l'app iOS in Firebase e scaricare `GoogleService-Info.plist` (non nel repository); compilare e firmare con un Mac con Xcode **oppure** un servizio di build in cloud (es. Codemagic) — da scegliere; TestFlight per la prova; scheda App Store (ID dell'app, privacy «nutrition label», URL dell'informativa) **da confermare**.

### F3. Firebase per Android (procedura per il titolare, README)
1. Console Firebase → **stesso progetto** dell'app di gestione → *Aggiungi app → Android*.
2. Nome pacchetto **`it.hamburgeria.app`**, nome «Hamburgeria Clienti».
3. Scarica `google-services.json` e mettilo in `apps/customer/android/app/` (è nel `.gitignore`: non va nel repository).
4. Ricompila (`flutter build apk --release --dart-define=…`). Nessun nuovo secret per `send-push`.

### F4. Configurazione Supabase per l'app (README)
- Auth: conferma email attiva; modelli «Confirm signup» e «Reset password» con `{{ .Token }}` (testo italiano fornito); password minima 8; protezione password compromesse; **SMTP personalizzato** (il servizio email integrato di Supabase invia pochissime email e solo agli indirizzi del team: per i clienti veri serve un fornitore, vedi domande aperte).
- `app.settings.marketing_policy_version` = versione del file dell'app.
- Realtime su `orders` già attiva (0004).
- Pagine pubbliche richieste dagli store: **informativa privacy** e **pagina per chiedere la cancellazione dell'account** (Google Play la vuole anche fuori dall'app): due modelli HTML in `docs/legal/` con segnaposto, da pubblicare sul sito del locale (**da confermare**).

### F5. Checklist di prova su telefono (README, da fare con il titolare)
Registrazione con codice; recupero password; ordine a Lequile in consegna e in asporto; doppio tocco e modalità aereo durante l'invio (un solo ordine); notifica «Ordine accettato» con orario; «Consegnato al rider»; «Il rider è vicino» (con l'app rider o con `push_location` da SQL); mappa con `MAP_TILE_URL` reale; promozione con collegamento diretto ad app chiusa; consenso e riga in `consent_log` con la versione giusta; esportazione; eliminazione (e verifica in `auth.users`); offline; testo grande del sistema; TalkBack/VoiceOver sulle schermate principali.

### F6. Revisione finale della Fase 2
Revisione indipendente di tutto il ramo (SQL, `send-push`, app), round di correzioni, verifiche finali (pgTAP, e2e, Deno, `flutter analyze`/`test` di **entrambe** le app, build web e APK di entrambe), `decisions.md` aggiornato, `progress.md` aggiornato, unione in `main` solo dopo l'approvazione.

### F7. Rischi
Account Apple e build iOS dipendono dal titolare; senza SMTP personalizzato la registrazione dei clienti non funziona in produzione; costi del fornitore di mappe da verificare prima del lancio (spec 1b §6.1).

---

## Ordine di esecuzione

A → B → C → D → E → F. A è indipendente dall'app e va per primo (le RPC servono ai Blocchi D ed E). C e D possono sovrapporsi solo dopo B. Ogni blocco: test, implementazione, mutazioni, revisione, correzioni, commit e push, `progress.md`.

## Fuori perimetro (Fase 2)

Pagamento online, ordini a Lecce (resta configurazione), «Ordina di nuovo», indirizzi salvati sul server, cambio email, geocodifica degli indirizzi, immagini nelle notifiche iOS, centro notifiche con lo storico personale, accesso con Google/Apple, pacchetto condiviso `packages/core` (valutare in Fase 3).

## Domande aperte per il titolare (in parole semplici)

1. **Logo, colori e nome:** ci mandi il logo e i colori del locale? Il nome dell'app sugli store sarà «Hamburgeria» o un altro?
2. **Testi legali:** chi prepara l'informativa privacy, quella per le promozioni e i termini d'uso (con i dati della società)? Dove li pubblichiamo (avete un sito)?
3. **Mappe:** per la mappa del rider serve un servizio di mappe (es. MapTiler, ha un piano gratuito). Crei tu l'account o lo creiamo a nome del locale?
4. **Apple:** hai (o vuoi aprire) un account sviluppatore Apple, a nome tuo o della società? Hai un Mac, o usiamo un servizio a pagamento per preparare l'app per iPhone?
5. **Email ai clienti:** da quale indirizzo devono arrivare le email di conferma e di recupero password (es. `noreply@tuodominio.it`)? Serve un servizio di invio email (ce ne sono di gratuiti).
6. **Consegne a Lequile:** c'è un ordine minimo o una zona oltre la quale non consegnate? Oggi l'app accetta qualunque indirizzo con un costo di consegna fisso.

## Dopo la Fase 2

Fase 3 (app rider): valutare l'estrazione di `packages/hamburgeria_core` (push, mappa, aggiornamenti in tempo reale) con tre app che lo usano; Fase 4: prova sul campo e pubblicazione negli store.
