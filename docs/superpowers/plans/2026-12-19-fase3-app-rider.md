# Fase 3 — App rider: piano di implementazione

> **Per chi esegue:** stesso metodo delle Fasi 1, 1b e 2: per ogni blocco test prima (RED), implementazione, GREEN, verifica per modifica volontaria (mutazione) sui punti critici, revisione indipendente, round di correzioni, commit e `git push` sul ramo `fase3-app-rider`, aggiornamento di `docs/superpowers/progress.md`. Le regole di `docs/superpowers/decisions.md` §0–§30 valgono tutte; **dove questo piano e `decisions.md` divergono vale `decisions.md`**, e ogni scelta non ovvia presa durante l'esecuzione va scritta in `decisions.md` §31 e seguenti. **Questo documento è solo un piano: nessun codice dell'app è stato scritto.**

**Obiettivo:** una app Android **separata** per i rider (telefono o tablet), con cui il rider apre e chiude il turno, sceglie le consegne da un elenco (nome e via del cliente), le prende, vede i dati completi, chiama il cliente, apre la destinazione in Google Maps, condivide la posizione col locale **solo mentre porta una consegna**, la chiude indicando contanti o POS e legge il report di fine turno. Nuove consegne libere fanno suonare un **allarme dedicato**, forte e ripetuto finché qualcuno non prende la consegna.

**Specifiche:** `docs/superpowers/specs/2026-12-10-rider-promozioni-design.md` (§1, §2.1–§2.4, §5, §6) e `docs/superpowers/specs/2026-10-20-hamburgeria-app-design.md`. Il server (turni, consegne, posizione, report, avvisi) esiste già dalla Fase 1b (migrazioni 0009–0017); la decisione §30 (nessuna mappa nell'app clienti né rider) **sostituisce** la mappa prevista dalle specifiche.

**Architettura:** nuova app Flutter `apps/rider` che parla solo con Supabase tramite RPC `security definer` (già esistenti più due nuove migrazioni, 0024–0025) e riceve gli avvisi dalla coda e da `send-push` già esistenti (nuovi modelli di messaggio e un canale Android proprio). Nessuna mappa, nessun fornitore di mappe, nessun pacchetto condiviso con le altre app (D1).

**Tecnologie:** Flutter stable (stessa versione delle altre app: 3.50.2, Dart 3.14.2), `material_ui` (decisions §6), `supabase_flutter`, `flutter_riverpod` 3, `go_router`, `firebase_core` + `firebase_messaging`, `geolocator` (posizione, anche col servizio in primo piano), `audioplayers` (allarme con l'app aperta), `url_launcher` (Google Maps e telefono), `shared_preferences`, `timezone`; pgTAP; Deno per `send-push`. **Non** si usano: `flutter_map`, `latlong2`, alcun SDK di mappe, `permission_handler`, `flutter_local_notifications`.

---

## 0. Verifica su ciò che esiste già (cosa manca davvero)

Letti: migrazioni 0009–0017, 0019, 0021–0023, `send-push` (`push_templates.ts`, `index.ts`), `apps/admin` e `apps/customer` (push, accesso, canali, test), `decisions.md` §1–§30, README §8–§12.

| Serve all'app rider | Già presente | Manca (blocco) |
|---|---|---|
| Ruolo e accesso | `user_role = 'rider'` (0009); CHECK sede obbligatoria (0010); token push `app='rider'` consentiti solo al ruolo rider e cancellati se il ruolo cambia (0006/0010); profilo letto con la RLS di `profiles` (solo il proprio) | Nulla lato server. Creazione account: README §8 descrive solo staff e admin → aggiungere il rider (F). Nell'app: controllo del ruolo (B) |
| Turni | `start_shift`, `end_shift` (rifiuta con `delivery_in_progress`), `close_shift`, `close_rider_shift`; il rider legge i propri turni (RLS `rider_shifts_select`) | **Turno dimenticato aperto** (il rider non lo chiude e riceve avvisi tutta la notte, i report restano «in corso»): chiusura automatica (A4) |
| Elenco consegne libere | `available_deliveries()`: id, nome, indirizzo, orari, `items_count`, `total`, **`dest_lat`/`dest_lng`**, `created_at` | Le coordinate non servono a nessuno senza mappa né distanza e **precisano il punto del cliente prima della presa**: toglierle; manca da quanto tempo la consegna è pronta (`ready_at`) (A1) |
| Prendere e rilasciare | `claim_delivery`, `release_delivery` (con blocchi di riga e prove con sessioni reali) | Nulla |
| Dati completi dopo la presa | Policy RLS `orders_select_rider`/`order_items_select_rider`: il rider legge **tutte le colonne** delle proprie consegne (anche `email`, `user_id`, `idempotency_key`, note per la cucina) per 12 ore dalla presa | RPC `my_deliveries()` con **solo** ciò che serve al rider, e chiusura della lettura diretta (A2). Stesso schema già adottato per il cliente in decisions §20 |
| Posizione | `push_location` (solo rider assegnato, turno aperto, `in_consegna`; limite 3 s; (0,0) ignorata; «rider vicino» sotto 300 m); `my_order_tracking` mostra la posizione al cliente solo con una sola consegna in corso e ≤ 5 minuti (§20.1); cancellazione a fine consegna e dopo 6 ore | Nulla lato server (le regole di privacy sono già nel server: l'app **non** deve mai indebolirle) |
| Chiusura | `complete_delivery(order, 'cash'|'pos')` | Nulla |
| Report | `shift_report_rows`, `shift_report_summary` (il rider legge il riepilogo sempre e le righe con i nomi solo fino a 12 ore) | Nulla |
| Avvisi alle nuove consegne | `delivery_available` (una volta per rider e ordine), `delivery_cancelled`, `delivery_released`, canale `deliveries` con suono normale; testi già in `push_templates.ts` | **Allarme dedicato** (canale proprio, sirena, volume sveglia) e **rinvii finché la consegna è libera** (A3). I rinvii risolvono anche il limite M9 di decisions §17.2 (chi apre il turno dopo che l'ordine è pronto non veniva avvisato) |
| Cancellazione dati del rider | FK `on delete set null` su turni, ordini ed eventi; `on delete cascade` su profilo, token e posizioni | Nessuna funzione (l'admin cancella l'utente dalla Dashboard) ma **manca la prova automatica** che dopo la cancellazione non resti nulla di identificabile (A5) |
| Mappa | — | **Nessuna** (§30). Solo il collegamento a Google Maps |

---

## 1. Obiettivi e non-obiettivi

**Obiettivi**
1. App rider Android separata, `it.hamburgeria.rider`, tablet e telefono, accesso con email e password, primo accesso e password dimenticata con **codice di 6 cifre** (come l'app clienti).
2. Turno: apri, chiudi, report di fine turno con nome del cliente per ogni consegna e totali contanti / POS.
3. Elenco consegne libere (nome e via) che si aggiorna da solo; presa in carico sicura anche con due rider che toccano insieme.
4. Consegna in corso: dati completi, «Chiama il cliente», «Apri in Google Maps» (un collegamento, senza mappa nell'app), «Consegnata» con scelta obbligatoria contanti/POS, «Rilascia».
5. Posizione condivisa col locale in tempo reale **solo** a turno aperto **e** con una consegna in corso, anche con Google Maps in primo piano; mai oltre ciò che il server già limita (§20.1).
6. Allarme dedicato alle nuove consegne (requisiti dell'allarme staff di decisions §29, adattati: D5).
7. Privacy: informativa per il rider, posizione solo in consegna, cancellazione dei dati del rider, nessun dato dei clienti in più del necessario.

**Non-obiettivi (Fase 3)**
- **iOS** (i rider usano Android: spec 1b §6.3).
- **Qualsiasi mappa** nell'app, navigazione propria, geocodifica, distanza dal rider o ordinamento per vicinanza (D2, D7).
- Tracciamento fuori dalle consegne, storico dei percorsi, posizione salvata sul telefono.
- Coda di azioni offline: presa, rilascio e chiusura richiedono la rete (D8).
- Foto o firma di consegna, importo incassato diverso dal totale, mance, paghe e compensi, chat col cliente.
- Condivisione del report fuori dall'app (conterrebbe nomi di clienti: D10).
- Pagina del pannello per creare i rider (si usa la Dashboard di Supabase: D3).
- Pacchetto condiviso `packages/hamburgeria_core` (D1); pubblicazione su Google Play (D11).
- Cambi al pannello dello staff (resta com'è, mappa compresa).

---

## 2. Decisioni prese (da confermare: il titolare ha delegato «le più idonee»; le domande aperte sono in fondo)

| # | Decisione | Motivo e alternative scartate |
|---|---|---|
| D1 | **App `apps/rider`, solo Android, `applicationId`/namespace `it.hamburgeria.rider`**, nome provvisorio «Mister D Rider» (da confermare). **Si copiano e adattano** da `apps/customer` i pezzi già provati (configurazione, accesso a codice, push, `PushRegistrar`, `RefreshFeed`, tema, harness di test) con il commento d'origine in testa. **Nessun pacchetto condiviso** in questa fase; l'estrazione di `packages/hamburgeria_core` si rimanda a dopo il collaudo sul campo («Dopo la Fase 3»). | Il titolare vuole app separate: i permessi di posizione e il servizio in primo piano **non** devono comparire nell'app clienti. Un pacchetto condiviso ora toccherebbe due app già costruite (724 + 486 test) e quella dei tablet in uso: rischio di regressione senza vantaggio visibile. *Scartati:* un'unica app con ruoli (contro la richiesta e i permessi); pacchetto usato solo dal rider (quarta variante da mantenere). |
| D2 | **Nessuna mappa nell'app** (§30). La destinazione si apre con un collegamento `https://www.google.com/maps/dir/?api=1&destination=<lat,lng oppure indirizzo>&travelmode=driving` (`url_launcher`, app esterna). Funzione pura `mapsDirectionsUri` con codifica corretta (nessuna concatenazione di testo), solo host `www.google.com`, coordinate valide e diverse da (0,0), altrimenti l'indirizzo. Telefono con `tel:` (numero ripulito), senza permesso `CALL_PHONE`. | Decisione del titolare. *Scartati:* Maps SDK (chiave, costi, mappa); `geo:` (apre un'app a caso); Waze (non tutti ce l'hanno). |
| D3 | **Accesso:** email + password, **nessuna registrazione nell'app**. Gli account li crea l'admin dalla Dashboard (README §8: *Add user*, *Auto Confirm*) e li promuove con un comando SQL (ruolo `rider` e sede). Il **primo accesso** è «Password dimenticata»: il rider riceve un **codice di 6 cifre** per email e sceglie la propria password; nessuna password provvisoria viene mai comunicata. Se l'account non ha il ruolo `rider` l'app mostra «Questo account non è abilitato come rider», **non registra il token push** e permette solo di uscire. | Stessa meccanica già provata dell'app clienti (§22.1 I3, nessuna sessione da link: `detectSessionInUri: false`). *Scartati:* invito con link (l'app non usa link, §22.1 C1); password provvisoria (si scambia male e non si cambia); Edge Function «crea rider» + pagina del pannello (utile con molti rider, introduce la service role: rimandata); SMS (costi). Richiede l'SMTP personalizzato già necessario ai clienti (README 9f). |
| D4 | **L'app legge solo da RPC**: `available_deliveries()` (minimizzata, A1) e **`my_deliveries()`** (nuova, A2); i turni dalla propria tabella `rider_shifts` (RLS già corretta); report con le RPC esistenti. Si **toglie la lettura diretta** di `orders`/`order_items` al rider (A2). Nessun Realtime nell'app rider. | Il rider non deve poter leggere email, `user_id`, note per la cucina o `idempotency_key` dei clienti nemmeno con una chiamata manuale: lo stesso principio di §20 per il cliente. Gli ordini liberi non si possono leggere per Realtime (la RLS lo vieta, giustamente): elenco con ricarico + avviso push (D7). *Alternative:* (a) lasciare la lettura diretta e scegliere le colonne nell'app (nessuna protezione vera); (b) RPC ma policy lasciata (protegge solo l'app, non l'API). Si sceglie (c) RPC **e** policy tolta; se la revisione di A la ritiene troppo invasiva si ripiega su (b) senza toccare l'app. |
| D5 | **Allarme nuove consegne** (requisiti §29 adattati, elenco al fondo di questa sezione): canale **`new_deliveries_v1`** (`USAGE_ALARM`, `IMPORTANCE_MAX`, `VISIBILITY_PUBLIC`, luci, vibrazione lunga) con suono proprio **`new_delivery_alarm_v1.wav`** (sirena continua di ~45 s, **diversa** da quella dello staff così il rider non la confonde); rinvii **dal server** ogni 45 s (nuovo tipo `delivery_waiting`, impostazione `unclaimed_reminder_seconds`, **ripiego direttamente 45**: l'errore di §29 con il ripiego a 10 non si ripete) finché la consegna è libera e il rider è in turno, con tetto; stesso **tag per ordine** (`delivery_<id>`) per tutti gli avvisi rider dello stesso ordine: un rinvio sostituisce la notifica e riavvia il suono, e `delivery_cancelled`/`delivery_released` la sostituiscono togliendo l'allarme. Con l'app aperta non c'è notifica di sistema: **allarme in-app** (`audioplayers`, suono breve in ciclo, banner a tutto schermo con «Vedi» e «Silenzia», massimo 45 s). Per `delivery_cancelled`/`delivery_released` il canale **`deliveries`** (importanza alta, suono normale). | Il titolare ha chiesto allarme come lo staff. *Scartati:* una sola notifica (il titolare l'ha già giudicata troppo rara per lo staff); servizio in primo piano per la sirena in loop e `FLAG_INSISTENT` (richiedono messaggi dati e Kotlin, restrizioni Android 14: già valutati e rimandati in §29 «Possibili miglioramenti»); riusare il canale `new_orders_v4` (stessa sirena: il rider non distinguerebbe; un canale esistente non si cambia). Limiti onesti identici a §29 (Non disturbare, volume sveglia a zero, notifica scartata, suono già partito che non si ferma se un altro rider prende la consegna: finisce da solo entro 45 s e i rinvii si fermano subito). |
| D6 | **Posizione: servizio in primo piano di tipo `location` (plugin `geolocator` con `foregroundNotificationConfig`), permesso «mentre usi l'app», NIENTE `ACCESS_BACKGROUND_LOCATION`.** Il servizio parte **solo da un tocco del rider con l'app in primo piano** (presa della consegna o «Riprendi la condivisione» all'apertura dell'app con una consegna in corso) e si ferma da solo a consegna conclusa, rilasciata, annullata, turno chiuso, uscita dall'account o permesso revocato. Notifica fissa: «Consegna in corso · la tua posizione è condivisa col locale». Invio della **sola ultima posizione**, solo della consegna **corrente** (D9), mai più di una ogni 5 s, ogni 30 s anche da fermo (altrimenti il cliente vedrebbe «Posizione non aggiornata» dopo 5 minuti, §20.1), nessun accodamento. Dettagli e Android 14 in Blocco D. | È la soluzione più semplice e sicura: il rider apre Google Maps e la nostra app passa in secondo piano; Android permette di continuare a leggere la posizione a un servizio in primo piano di tipo `location` avviato mentre l'app è visibile **senza** il permesso «sempre», che richiede approvazione e video su Google Play e spaventa chi lo concede. *Scartati:* solo primo piano (la posizione si fermerebbe appena parte Maps); permesso «sempre» (non necessario, più invasivo); servizio Kotlin scritto a mano (più codice non testabile qui); `flutter_foreground_task`/`flutter_background_service` (secondo isolate e più parti mobili: **piano di ripiego** se la prova su telefono del Blocco D fallisce); non inviare con più consegne (lo staff perderebbe la mappa; la riservatezza verso i clienti la garantisce già il server). |
| D7 | **Elenco consegne:** ricarico ogni 10 s **solo a schermata visibile**, subito al ritorno in primo piano, tirando giù, e a ogni avviso push; ordinato dal server per orario. **Nessuna distanza e nessun ordinamento per vicinanza** nella v1. La presa è in **due passi** (tocco → scheda «Prendi» con nome e via → conferma) con pulsante bloccato in volo. | La posizione si usa solo durante la consegna (richiesta del titolare): leggerla prima per ordinare l'elenco sarebbe un uso nuovo da giustificare (alternativa rimandata: una lettura singola solo sul telefono, mai inviata). Due passi evitano prese per errore in tasca; il rilascio esiste ma disturba un collega. |
| D8 | **Chiusura consegna:** «Consegnata» → scheda con il totale «Da incassare € X» e due pulsanti grandi **Contanti** / **POS**, nessuno preselezionato → `complete_delivery`. **Esito incerto** (rete persa dopo l'invio) o `invalid_transition`: l'app **rilegge `my_deliveries()`**: se la consegna risulta completata con lo stesso pagamento è un successo, altrimenti spiega (annullata o riassegnata dal locale). Stesso schema per la presa. | Evita il doppio inserimento e i falsi errori (come MJ1 di §24.1). Nessuna coda offline: azioni economiche e di stato devono essere certe. |
| D9 | **Più consegne insieme (giri):** nessun limite (decisione §16.1 I2). La **consegna corrente** è la prima presa, o quella scelta dal rider con «Questa è la prossima»; solo per essa si invia la posizione. Gli altri ordini restano in elenco «In corso». | Attua la mitigazione prevista in §16.1 I2 e README. Il server decide comunque cosa vede il cliente (`other_delivery_first`): l'app non può indebolirlo. |
| D10 | **Privacy del rider:** informativa dedicata (versione `rider-2026-12-v1`, testo **da far rivedere a un professionista**) mostrata **prima** della richiesta del permesso di posizione e a ogni nuova versione; «Presa visione» salvata solo sul telefono (per utente). **Non** si chiede un «consenso» come base giuridica (nel rapporto di lavoro non è libero e può trarre in inganno). Nessun dato dei clienti resta sul telefono dopo l'uscita; nessuna posizione viene mai salvata sul telefono; niente nomi di clienti in log, notifiche o condivisioni. Cancellazione: procedura dell'admin (D12). | La base giuridica e l'eventuale procedura per il controllo a distanza dei lavoratori dipendono da come sono inquadrati i rider: domanda aperta n. 2. *Scartati:* tabella dei consensi sul server per i rider (SQL in più, valore dubbio); «Elimina account» nell'app (`delete_my_account` è per i clienti e gli account dei rider li gestisce l'admin, §20; Google Play lo richiede solo per le app in cui l'utente crea l'account). |
| D11 | **Distribuzione v1: file APK firmato** consegnato ai rider (come i tablet dello staff), con una **nuova chiave di firma** per l'app rider (stessa regola dell'admin: `key.properties` fuori dal repository, copia di sicurezza). Google Play (anche solo test chiuso/privato) è rimandato; se si farà serviranno la dichiarazione dei servizi in primo piano di tipo posizione e la scheda «Sicurezza dei dati» (preparate in F). | Pochi rider, nessun costo né revisione, aggiornamenti manuali accettabili. |
| D12 | **Cancellazione dati del rider** = l'admin cancella l'utente dalla Dashboard dopo aver chiuso il turno e rilasciato le consegne. Il database lo gestisce già (§15): profilo, token e posizioni spariscono; turni, consegne ed eventi restano **senza identità** (`rider_id` nullo), così contabilità e report non si rompono. Nuova **prova automatica** (A5) e procedura nel README. Richieste di accesso ai dati: l'admin estrae con SQL (modello nel README). | Nessuna funzione nuova per una operazione rara e già sicura; la prova la rende verificabile. |
| D13 | **Qualità:** repository astratti con finti, `harness.dart` copiato da `apps/customer/test/support`, test con `TZ` predefinito, `Europe/Rome` e `UTC`; **la posizione nei test è sempre finta** (`PositionSource` dietro interfaccia, orologio finto). Test di coerenza Android come `android_channel_consistency_test.dart` (canale, suono, durata, manifest con **l'elenco esatto dei permessi**). Mutazioni su ogni punto critico (registro come §17.1). | Kotlin e Android reale non si provano qui: tutto ciò che si può rendere puro e testabile (la macchina che decide se inviare una posizione) lo diventa. |
| D14 | **Layout:** telefono e tablet, verticale e orizzontale; da 720 dp di larghezza elenco e dettaglio affiancati; pulsanti primari alti almeno 56 dp, testo fino al 200%, contrasto AA, tema chiaro e scuro (di notte alla guida). Orari sempre in Europe/Rome con il pacchetto `timezone`. | Rider al buio, mani occupate, schermi diversi. |
| D15 | **Firebase:** stessa console e stesso progetto, **nuova app Android `it.hamburgeria.rider`**; `google-services.json` fuori dal repository (già nel `.gitignore`: `apps/*/android/app/google-services.json`); nessun nuovo secret. Senza il file l'app si compila e funziona senza avvisi, ma mostra un avviso fisso «Notifiche non attive: non sentirai le nuove consegne». | Come D20 della Fase 2. Un rider senza push non deve credere di essere avvisato. |
| D16 | **Turno dimenticato:** la chiusura automatica (A4, ripiego 14 ore, solo senza consegne in corso) e, nell'app, un avviso a 12 ore «Il turno è aperto da N ore: vuoi chiuderlo?». | Evita avvisi notturni e report sbagliati; la posizione non c'entra (non si invia fuori consegna). |

**Requisiti dell'allarme rider da mantenere nelle versioni future** (copia adattata di §29; a esecuzione andranno in `decisions.md` e nel README e li verifica `apps/rider/test/android_channel_consistency_test.dart` insieme a `push_templates_test.ts`):
1. Sirena continua di ~45 s (40–50 s), senza silenzi lunghi, picco ≈ −1 dBFS, nessun clipping, mono 22,05 kHz 16 bit, generata da `scripts/gen-delivery-alarm.py` (solo libreria standard, deterministica, nessun materiale con copyright), **distinta** da quella dello staff.
2. Ripetuta finché la consegna è libera e il rider è in turno (`delivery_waiting`, ripiego 45 s ≥ durata del suono; tetto per rider e ordine).
3. Canale con volume sveglia: `USAGE_ALARM`, `IMPORTANCE_MAX`, vibrazione lunga, luci; nuovo suono o importanza = **nuovo id di canale** (Kotlin, manifest, `push_templates.ts`, test) e i vecchi suoni restano in `res/raw/keep.xml`.
4. Notifica sempre visibile (`VISIBILITY_PUBLIC`), mai silenziosa, mai «avvisa una sola volta».
5. Un tag per ordine: il rinvio sostituisce; `cancelled`/`released` tolgono l'allarme.
6. Canale e suono coincidono in `RiderApplication.kt`, `AndroidManifest.xml` e `push_templates.ts`; priorità FCM `HIGH`.
7. Con l'app aperta, allarme in-app equivalente (suono in ciclo, banner, massimo 45 s, «Silenzia»).

---

## 3. Vincoli globali

- **Il server decide.** L'app non calcola nulla di ciò che conta (stato, importi, chi può vedere la posizione); mostra il totale del server.
- **Privacy della posizione, in quattro livelli** (tutti con test): (1) server già limita chi invia e a chi la mostra; (2) l'app invia **solo** con turno aperto, consegna `in_consegna` e permesso concesso; (3) solo per la consegna corrente; (4) nessuna coordinata nei log, nei messaggi d'errore o sul disco.
- **I clienti non ricostruiscono mai il percorso** (§30): l'app rider non cambia nulla del server; con più consegne il cliente non riceve la posizione (§20.1) e l'app clienti non avrà alcuna mappa (lavoro collegato G).
- **Mai testo grezzo del server nell'interfaccia:** ogni codice d'errore passa da `describeRiderError` con testi italiani brevi; codice sconosciuto → «Qualcosa non ha funzionato. Riprova tra poco.».
- **Configurazione solo da `--dart-define`:** `SUPABASE_URL`, `SUPABASE_ANON_KEY` (obbligatorie), `PRIVACY_CONTACT_EMAIL` (facoltativa). Nessuna `MAP_*`. Mai la service role key.
- **Permessi Android minimi** (elenco esatto in D1/F): `INTERNET`, `POST_NOTIFICATIONS`, `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_LOCATION` (+ quelli aggiunti dalle librerie, da elencare). **Vietati:** `ACCESS_BACKGROUND_LOCATION`, `USE_FULL_SCREEN_INTENT`, `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`, `CALL_PHONE`, archiviazione, `SCHEDULE_EXACT_ALARM`.
- **Sessione:** token push annullato **prima** di `signOut`; uscita bloccata con una consegna in corso; pulizia dei dati locali all'uscita.
- **Accessibilità e italiano semplice** come nelle altre app; nessuna informazione affidata solo al colore.

## 4. Domande di revisione (cosa il revisore deve provare a rompere)

1. Un rider legge consegne di un altro rider o di un'altra sede, o email/`user_id` di un cliente, con l'app o con chiamate dirette → mai.
2. La posizione parte senza turno, senza consegna in corso, dopo «Consegnata»/«Rilascia»/uscita, per un ordine che non è quello corrente, o con il permesso revocato → mai.
3. Un account cliente, staff o admin che entra nell'app rider registra un token push o vede l'elenco → mai.
4. Doppio tocco su «Prendi» o su «Contanti/POS» → una sola chiamata; rete persa dopo l'invio → l'esito si ricontrolla leggendo.
5. Canale, suono e testo dell'allarme coincidono in Kotlin, manifest, `push_templates.ts` e test; i rinvii si fermano alla presa e non partono per un rider fuori turno.
6. Il manifest compilato contiene solo i permessi attesi e il servizio di tipo `location`.
7. Dopo l'uscita il telefono non riceve più avvisi e non conserva dati di clienti.
8. Il report mostra «non indicato» come tale (mai come contanti) e i nomi dei clienti solo nella finestra di 12 ore.
9. Cancellando un rider non resta alcun dato identificabile.

---

## 5. Struttura dei file

```
supabase/migrations/0024_rider_app.sql         A1 ready_at + available_deliveries minimizzata, A2 my_deliveries + chiusura lettura diretta
supabase/migrations/0025_rider_alerts.sql      A3 rinvii delivery_waiting, A4 chiusura turni dimenticati, job
supabase/tests/20_rider_app.sql                pgTAP 0024 (+ A5 cancellazione di un rider)
supabase/tests/21_rider_alerts.sql             pgTAP 0025
supabase/tests/10_rider_deliveries.sql, 14_rider_push.sql, 16_app_setting.sql, 07_push.sql   aggiornati
supabase/functions/_shared/push_templates.ts (+ test), send-push/index.ts (+ test)          delivery_waiting, canale/suono/tag rider
scripts/e2e-sql.sh                             sezione (r): lettura del rider, corsa presa/chiusura turno automatica
scripts/gen-delivery-alarm.py                  suono v1 (~45 s) e suono breve in-app, deterministico

apps/rider/
  pubspec.yaml, analysis_options.yaml, README.md (breve, rimanda al README principale §9g)
  assets/legal/informativa_rider.md            testo + versione (da confermare)
  assets/delivery_alert_inapp.wav              suono breve per l'allarme con l'app aperta
  android/  (namespace it.hamburgeria.rider; RiderApplication.kt con i canali; MainActivity.kt;
             manifest con i soli permessi attesi; res/raw/new_delivery_alarm_v1.wav + keep.xml;
             data_extraction_rules; icona notifica monocromatica)
  lib/
    main.dart, app.dart, router.dart, theme.dart, brand.dart, config_error_page.dart
    core/   app_config.dart, supabase_client.dart, errors.dart (describeRiderError), rome_time.dart,
            money.dart, key_value_store.dart, link_opener.dart, maps_link.dart, phone_link.dart,
            refresh_feed.dart, current_time.dart
    auth/   auth_repository.dart, auth_errors.dart, session.dart, rider_access.dart (ruolo),
            account_gate.dart, login_page.dart, reset_password_page.dart, not_a_rider_page.dart, sign_out.dart
    push/   (copiati) push_token_source, fcm_push_token_source, messaging_facade,
            firebase_messaging_facade, push_setup, push_registrar (app='rider'), push_lifecycle,
            notification_permission; nuovi: push_open.dart (instradamento), foreground_alarm.dart
    shift/  shift_repository.dart, shift_controller.dart, shift_page.dart, shift_errors.dart
    deliveries/ available_models.dart, deliveries_repository.dart, available_list_page.dart,
            claim_controller.dart, my_delivery_models.dart, delivery_detail_page.dart,
            complete_sheet.dart, release_dialog.dart, delivery_errors.dart
    tracking/ position_source.dart (+ geolocator_position_source.dart), location_reporter.dart,
            tracking_controller.dart, permissions_flow.dart, tracking_status_card.dart
    report/ report_repository.dart, report_models.dart, report_page.dart
    profile/ profile_page.dart, privacy_notice_page.dart, privacy_ack.dart
    shell/  app_shell.dart (barra: Consegne, Turno, Profilo; due pannelli da 720 dp)
  test/     (stessa struttura; support/harness.dart, fakes.dart, position_fakes.dart)
README.md   nuova sezione 9g «App rider» e voci in §8, §11, §12 (Blocco F)
docs/legal/informativa-rider.modello.html      modello con segnaposto (Blocco F)
```

## 6. Contratto delle RPC usate dall'app (fissato qui così B può partire in parallelo ad A)

| RPC | Argomenti | Risultato | Errori da gestire |
|---|---|---|---|
| `start_shift()` | — | uuid del turno | `shift_already_open` (si ricarica: non è un errore per l'utente), `forbidden`, `not_authenticated` |
| `end_shift()` | — | — | `delivery_in_progress`, `no_open_shift` (già chiuso: si ricarica), `not_authenticated` |
| tabella `rider_shifts` | select dei propri turni | `id, location_id, started_at, ended_at` | — |
| `available_deliveries()` (**nuova forma**, A1) | — | `id, customer_name, address, requested_time, promised_time, items_count, total, ready_at` | `not_in_shift`, `forbidden`, `not_authenticated` |
| `claim_delivery(p_order_id)` | uuid | — | `already_claimed`, `invalid_transition`, `not_in_shift`, `order_not_found`, `forbidden` |
| `my_deliveries()` (**nuova**, A2) | — | per ogni consegna del rider (in corso e, per 12 ore dalla presa, concluse o annullate): `id, status, customer_name, phone, address, address_notes, dest_lat, dest_lng, total, requested_time, promised_time, claimed_at, delivered_at, paid_with, items` (`items` = `[{product_name, quantity, addons, removed_ingredients, is_reward}]`, `addons` = solo i nomi; **`phone`, `address_notes`, `dest_lat`, `dest_lng` nulli se la consegna non è `in_consegna`**, decisions §31); **mai** `email`, `user_id`, `note`, `idempotency_key` | `not_authenticated` (nessun controllo di ruolo: un rider retrocesso a metà consegna deve poterla concludere, come §15) |
| `release_delivery(p_order_id)` | uuid | — | `forbidden`, `invalid_transition`, `order_not_found` |
| `complete_delivery(p_order_id, p_paid_with)` | uuid, `'cash'`/`'pos'` | — | `invalid_transition`, `forbidden`, `invalid_payment`, `order_not_found` |
| `push_location(p_order_id, p_lat, p_lng, p_accuracy_m, p_heading, p_speed_mps)` | | — (gli invii troppo ravvicinati sono ignorati senza errore) | `not_in_delivery`, `not_in_shift`, `forbidden`, `order_not_found`, `invalid_location`, `not_authenticated` → i primi cinque **fermano** l'invio |
| `shift_report_rows(p_shift_id)`, `shift_report_summary(p_shift_id)` | uuid | come 0014 | `shift_not_found`, `forbidden` |
| `register_push_token(.., 'rider', null)` / `unregister_push_token` | | | `forbidden` (non rider) |

---

## Blocco A — Modifiche SQL, `send-push` (migrazioni 0024–0025)

Regole comuni: decisions §1 (security definer, `search_path = ''`, nomi qualificati, `revoke all … from public, anon, authenticated, service_role` poi grant minimi, errori `P0001` con codice nudo, NULL-safety), §17.2 (privilegi minimi di `service_role`), §28 (job a 10 s con il ripiego `cron_schedule_every_10s`). **Nessun uso del Supabase vero.**

### A1. `0024_rider_app.sql` — colonna `ready_at` e elenco minimizzato
- `alter table public.orders add column ready_at timestamptz` (ammessa nulla per gli ordini già esistenti). Trigger `BEFORE UPDATE OF status` (`WHEN new.status = 'pronto' and old.status <> 'pronto' and new.type = 'delivery'`) che imposta `new.ready_at := now()`; stesso schema dei trigger di 0013/0016 (copre ogni percorso, nessuna funzione viva ridefinita).
- `available_deliveries()`: `drop` + `create` (cambia il tipo di ritorno) con le colonne `id, customer_name, address, requested_time, promised_time, items_count, total, ready_at`; **senza** `dest_lat`, `dest_lng`, `created_at`. Corpo e errori come 0011; ordinamento invariato `coalesce(promised_time, requested_time, created_at), id`; stessi privilegi.
- **Prima di toglierle** verificare con `grep` che nessun consumatore (pannello, e2e, test) usi `dest_lat/dest_lng` di questa RPC; il pannello legge `orders` direttamente.

### A2. `my_deliveries()` e chiusura della lettura diretta (stessa migrazione)
- `public.my_deliveries()` stable, security definer, `search_path=''`, EXECUTE solo `authenticated`. Righe con `rider_id = auth.uid()` **e** (`status = 'in_consegna'` **o** `rider_claimed_at > now() - interval '12 hours'`) — la stessa finestra della RLS di §15 I2. Ordine: in corso per `rider_claimed_at, id`, poi le altre per `coalesce(delivered_at, rider_claimed_at) desc, id`. Colonne come nel contratto (§6). `items` ordinate per `position`. Importi `numeric`. Nessun controllo di ruolo.
- `drop policy orders_select_rider on public.orders; drop policy order_items_select_rider on public.order_items;` con commento (D4). Verificare: staff, admin e cliente non cambiano (policy proprie); `rider_locations_select` non dipende da queste policy; `shift_report_*` e `claim/release/complete` sono security definer.
- **Rischio:** cambia un comportamento già testato (§15 I2): aggiornare 10 (le asserzioni «il rider legge la propria consegna» diventano «…da `my_deliveries`; dalla tabella 0 righe»), 12 se tocca la lettura diretta, e `e2e-sql.sh` nello stesso commit.

### A3. `0025_rider_alerts.sql` — rinvii finché la consegna è libera
- `alter table public.orders add column rider_alert_at timestamptz`.
- Impostazione **`unclaimed_reminder_seconds`** via `app_setting` (§19 I3): intero 10..3600, **ripiego 45** (assente, vuota o non valida); funzione `unclaimed_reminder_seconds()` (solo `service_role`, mai errori), come `unseen_reminder_seconds` (0023).
- `enqueue_unclaimed_delivery_reminders(p_seconds int default null, p_tolerance_seconds int default 0) returns int` (nessun EXECUTE ai client; `service_role` solo se serve al job, come 0023): ordini `type = 'delivery'`, `status = 'pronto'`, `rider_id is null`, con `coalesce(rider_alert_at, ready_at, created_at) <= now() - (soglia - tolleranza)`, `for update of o skip locked`. Per ciascuno accoda `kind = 'delivery_waiting'`, `app = 'rider'`, payload `{order_id, location_id, minutes_waiting}` a **ogni rider con turno aperto nella sede dell'ordine e un token `rider`** (senza dedup per rider: è un rinvio); poi `rider_alert_at = now()` **solo se ha accodato almeno una riga** (se nessun rider è in turno si riprova al giro dopo: chi apre il turno più tardi viene avvisato entro 45 s). **Tetto:** al massimo 120 righe `delivery_waiting` per rider e ordine (≈ 80 minuti a 40 s dopo la revisione, decisions §31; conta anche le righe fallite, come §13). Validazione `0 <= tolleranza < soglia` → `invalid_request`.
- Job **`enqueue-unclaimed-delivery-reminders`** ogni 10 s con tolleranza 2 s, tramite funzioni proprie `schedule_rider_alert_jobs()` / `schedule_rider_alert_jobs_cron()` (stesso schema guardato di 0013; **non** si ridefinisce `schedule_push_jobs_cron`) e rilancio nella migrazione. Conseguenza operativa per il README: dopo aver attivato pg_cron in un secondo tempo eseguire anche `select public.schedule_rider_alert_jobs();`.
- **`send-push`:** `delivery_waiting` → app `rider` (mappa dei tipi), titolo «Consegna ancora libera», testo «Un ordine aspetta un rider: aprilo nell'app per prenderlo», canale `new_deliveries_v1`, suono `new_delivery_alarm_v1`, TTL 120 s, priorità `HIGH`, tag `delivery_<orderId>`; `delivery_available` passa a canale/suono/tag identici e al TTL attuale; `delivery_cancelled`/`delivery_released` restano sul canale `deliveries` ma col **tag `delivery_<orderId>`** (sostituiscono l'allarme). Si saltano (chiuse come «skipped») le righe `delivery_waiting` se l'ordine non è più `pronto` **o** la riga ha più di 2 minuti (aggiungere a `STALE_CHECK` e al controllo dell'età). Nessun dato personale nei testi.
- **Costo accettato:** fino a (numero di rider in turno senza consegne in corso) push ogni 40 s per ogni consegna libera, fino a ~80 minuti (decisions §31: ripiego 40, esclusioni, limite di 3 ore).

### A4. Chiusura dei turni dimenticati (stessa migrazione)
- Impostazione `shift_auto_close_hours` (intero 4..48, **ripiego 14**). `close_stale_shifts() returns int` (solo job): turni con `ended_at is null` e `started_at < now() - ore` **senza** ordini `in_consegna` del turno, `for update skip locked` (se `claim_delivery` tiene il `FOR SHARE` del turno si salta e si riprova: nessuna corsa), `ended_at = now()`. Job `rider-stale-shifts` ogni 15 minuti (stesse funzioni di pianificazione di A3). Nessuna notifica (l'app avvisa a 12 ore, D16).

### A5. Prova della cancellazione di un rider (solo test, nessun SQL nuovo)
In `20_rider_app.sql`: rider con turno aperto, due consegne concluse e una in corso, token push e posizione; cancellazione da `auth.users` (superutente) → il turno si chiude (trigger di 0010), `rider_id` nullo su turni, ordini ed eventi, profilo, token e posizioni spariti, i report di turno dello staff ancora calcolabili (nome cliente presente, nessun nome del rider), la consegna rimasta `in_consegna` senza rider **rilasciabile dallo staff**.

### A6. Test richiesti
- **`20_rider_app.sql`** (pgTAP): matrice per `my_deliveries` e `available_deliveries` (rider proprietario, altro rider della stessa sede, rider di un'altra sede, cliente, staff, admin, anon, senza sessione); confini della finestra a 11h59m / 12h01m; rider **retrocesso** a cliente che legge e conclude la propria consegna; nessuna colonna `email`, `user_id`, `note`, `idempotency_key` nel tipo di ritorno (`pg_get_function_result`); `items` ordinate; lettura diretta di `orders` e `order_items` come rider → 0 righe (anche delle proprie); staff e cliente invariati; `ready_at` impostato solo al passaggio a `pronto` per le consegne (non per l'asporto, non a un secondo passaggio da `pronto` a `pronto`); ACL e catalogo; A5.
- **`21_rider_alerts.sql`**: primo rinvio solo dopo la soglia; soglia in secondi con ripiego 45 e valori limite (9, 10, 3600, 3601, testo); tolleranza; solo rider **in turno nella sede** e con token `rider`; nessuna riga se nessuno è in turno e `rider_alert_at` resta nullo; il rider che apre il turno dopo riceve il rinvio; tetto 120 (119 presenti → il 120° parte, il 121° no); ordine preso/annullato/rilasciato → si ferma; asporto mai; `skip locked`; privilegi; un finto schema `cron` come in 07 per nomi, orari e idempotenza dei job; `close_stale_shifts` (confini a 13h59m/14h01m, impostazione 4/48/3/49, con consegna in corso non chiude, già chiuso, più turni).
- **Aggiornati:** `10_rider_deliveries.sql`, `14_rider_push.sql` (tipi e payload; il conteggio dei job e delle tabelle), `16_app_setting.sql` (elenco delle funzioni che leggono impostazioni), `07_push.sql` solo se cambia il conteggio dei job.
- **`e2e-sql.sh` sezione (r):** giro completo con sessioni reali (rider A e B, staff, cliente): elenco → presa di A mentre B tocca insieme (una sola vince, B `already_claimed`) → `my_deliveries` solo per A → posizione → completamento con contanti → report; **corsa** `close_stale_shifts` tenuta aperta vs `claim_delivery` (la chiusura salta il turno bloccato); rinvii non duplicati con due esecuzioni contemporanee del job.
- **Deno:** `delivery_waiting` (testo, canale, suono, TTL, tag), `delivery_available` sul canale/suono nuovi, tag identico per i tre tipi rider, salto per ordine non più `pronto` e per riga vecchia, tipo accettato solo per `app = 'rider'`, nessun dato personale, `fcmPayloadBytes` entro 4000.
- **Mutazioni** (registro come §17.1): togliere il filtro `rider_id = auth.uid()` in `my_deliveries`; finestra 12 h → 24 h; aggiungere `email` al risultato; aggiungere il controllo di ruolo (il retrocesso fallisce); non togliere le policy dirette; `ready_at` impostato anche per l'asporto o a ogni update; soglia di ripiego 45 → 10; tolleranza tolta; destinatari senza filtro sul turno; `rider_alert_at` aggiornato anche con zero righe accodate; tetto 120 → 1000; `close_stale_shifts` che ignora le consegne in corso; senza `skip locked` (rilevata dall'e2e); tag diverso tra `available` e `cancelled`; canale non coincidente (Deno).

### A7. Criteri di fatto
pgTAP tutti i file verdi (con i nuovi 20 e 21); e2e-sql verde con la sezione (r); Deno verde, `deno check` e `deno lint` puliti; mutazioni rilevate o motivate come equivalenti e registrate in `decisions.md` §31; README: voci nuove (impostazioni, job, `ready_at`, ordine di rilascio: **prima `send-push`, poi `db push`** come da §17.2 I3).

### A8. Rischi
Toccare policy e firme già provate (A1, A2) → aggiornare i test nello stesso commit e rieseguire l'intera suite; i rinvii producono volume di push (accettato, tetto); un rider con due telefoni riceve due allarmi (voluto).

---

## Blocco B — Scheletro, accesso, notifiche e allarme

### B1. Progetto
- `flutter create --org it.hamburgeria --project-name rider --platforms android apps/rider`; `applicationId`/namespace `it.hamburgeria.rider`, pacchetto Kotlin `it.hamburgeria.rider`, `android:label` «Mister D Rider», `minSdk = maxOf(flutter.minSdkVersion, 24)`, firma da `android/key.properties` (build di rilascio senza chiave bloccata con messaggio chiaro, come l'admin), plugin Google Services applicato **solo se** esiste `google-services.json` (stesso blocco di `apps/customer`), `allowBackup=false`, `fullBackupContent=false`, `dataExtractionRules`, `usesCleartextTraffic=false`. Il `.gitignore` principale già copre il json e le chiavi.
- Permessi di questo blocco: solo `INTERNET` e `POST_NOTIFICATIONS`. Quelli di posizione e servizio in primo piano arrivano nel Blocco D (regola di §22: niente permessi non usati).
- `pubspec.yaml`: dipendenze dell'elenco «Tecnologie» con le stesse versioni maggiori delle altre app (`geolocator` si aggiunge nel Blocco D).

### B2. Accesso
- `AuthRepository` astratto (copia di quello clienti **senza** registrazione né conferma del codice di iscrizione): `userIdChanges()`, `currentUserId`, `signIn`, `sendPasswordResetCode`, `verifyRecoveryCode`, `updatePassword`, `signOut`; `SupabaseAuthRepository` con `detectSessionInUri: false` (§22.1 C1) e flusso del recupero in due passi (§22.1 I3); finto per i test.
- Schermate: `LoginPage` («Accedi», «Primo accesso o password dimenticata?»: nessun «Crea account»), `ResetPasswordPage` (email → codice di 6 cifre → nuova password, messaggio neutro «Se l'email è registrata, ti abbiamo inviato un codice»). Pulsanti bloccati in volo.
- **Ruolo (`rider_access.dart`):** `RiderProfile(id, role, fullName, phone, email, locationId)` letto dal proprio `profiles`; `riderAccessProvider` = `loading | ok | notRider | error`. `notRider` → `NotARiderPage` («Questo account non è abilitato come rider. Chiedi al locale.», solo «Esci»); **nessun** token push, nessuna chiamata a RPC rider. `error` → riprova. Il router passa per una funzione pura `riderRedirect(uri, sessionStatus, riderAccess)` (come `accountRedirect`).

### B3. Notifiche e allarme
- Copia adattata dei file push di `apps/customer`: `PushRegistrar` con `app = 'rider'`, avviato **solo** con `riderAccess == ok`, stessi ritenti e timeout, `unregister` **prima** di `signOut` (`signOutWithPushCleanup`). Nessun consenso marketing (sempre `null`).
- `RiderApplication.kt` crea all'avvio del processo: `new_deliveries_v1` («Nuove consegne», allarme come D5, suono per **nome** `raw/new_delivery_alarm_v1`, vibrazione 40 × 600/500 ms) e `deliveries` («Avvisi consegne», `IMPORTANCE_HIGH`, suono normale); manifest con `default_notification_channel_id = deliveries`, `default_notification_icon`; `res/raw/keep.xml`.
- `scripts/gen-delivery-alarm.py` (nuovo, **non** si tocca `gen-new-order-alarm.py` né i suoi test): `new_delivery_alarm_v1.wav` (45 s, mono, 22,05 kHz, 16 bit, tre toni in sequenza 1 800/2 400/3 000 Hz ogni 0,2 s per distinguersi dalla sirena staff a due toni, nessun silenzio, saturazione `tanh` con sovracampionamento, −1 dBFS, deterministico) e `delivery_alert_inapp.wav` (≈1 s, in ciclo).
- `ForegroundAlarm` (con `audioplayers`, dietro interfaccia): con l'app aperta, un `delivery_available`/`delivery_waiting` ricevuto o un **id nuovo** comparso nell'elenco (C) avvia suono in ciclo e banner a tutto schermo «Nuova consegna disponibile» con «Vedi» e «Silenzia»; si ferma a tocco, a presa, a scomparsa dall'elenco, dopo 45 s. Nessun suono con l'app aperta in altre circostanze.
- `push_open.dart`: tocco della notifica anche ad app chiusa (messaggio conservato fino al router pronto): `delivery_available`/`delivery_waiting` → `/deliveries`; `delivery_cancelled`/`delivery_released` → `/deliveries` con avviso sulla consegna interessata. Nessuno schema di collegamento personalizzato (nessun intent-filter: meno superficie).
- Senza Firebase configurato: riquadro fisso «Notifiche non attive» (D15).

### B4. Navigazione e tema
- `go_router`: `/splash`, `/login`, `/reset`, shell con tre sezioni **Consegne** (`/deliveries`, `/deliveries/:id`), **Turno** (`/shift`), **Profilo** (`/profile`); segnaposto «In arrivo» per ciò che arriva dopo. Tema carbone/arancio come l'app clienti (pulsanti ≥ 56 dp, scuro e chiaro).
- `ConfigErrorPage` per `SUPABASE_*` mancanti (copia).

### B5. Test
- Widget con finti: login (validazione italiana, errore mappato, pulsante in volo, **nessun** collegamento di registrazione); recupero con messaggio neutro e codice; `NotARiderPage` per cliente, staff e admin (nessun token registrato: verificato sul finto); uscita con `unregister` prima di `signOut`; redirect (schermate riservate, ritorno dopo l'accesso, `next` sicuro); riquadro «Notifiche non attive».
- Unit: `riderRedirect`, `describeRiderError`, instradamento dei tipi push, parser dei dati del messaggio (tipo sconosciuto → nulla), `ForegroundAlarm` (inizio, tetto 45 s, silenzio, fine alla presa).
- **Coerenza Android** (`android_channel_consistency_test.dart`, come l'admin): canale e suono coincidono in Kotlin, manifest e `push_templates.ts`; durata 40–50 s, formato, picco, assenza di finestre silenziose da 100 ms; vecchi suoni in `keep.xml`; vibrazione; assenza di `onlyAlertOnce`; **elenco esatto dei permessi** del manifest sorgente; nessun `intent-filter` diverso dal lancio; elenco dei requisiti presente nel README e in decisions.
- **Mutazioni:** controllo del ruolo tolto; registrazione push senza ruolo; `app = 'customer'`; `unregister` dopo `signOut`; comparsa di «Crea account»; canale v1→v0 (Kotlin e template); suono di 4 s; permesso `ACCESS_BACKGROUND_LOCATION` aggiunto; `onlyAlertOnce`; allarme in-app senza tetto.

### B6. Criteri di fatto e rischi
`flutter analyze` pulito, `flutter test` verde (anche `TZ=UTC` e `TZ=Europe/Rome`), `flutter build apk --debug` riuscita (con e senza un `google-services.json` finto locale non committato). **Rischio:** senza SMTP personalizzato il primo accesso non funziona (README 9f); l'allarme reale si prova solo su un telefono (checklist F).

---

## Blocco C — Turni e elenco consegne

### C1. Turno
- `ShiftRepository`: `current()` (da `rider_shifts`: `rider_id = me`, `ended_at is null`), `start()`, `end()`, `recent({days = 7})` (propri turni). `ShiftController`: `closed | open(shift) | busy | error`. Esiti: `shift_already_open` e `no_open_shift` ricaricano senza errore; `delivery_in_progress` → «Hai una consegna in corso: concludila o rilasciala prima di chiudere il turno».
- Pagina **Turno**: pulsante grande «Inizia il turno» / «Chiudi il turno» con conferma, sede, ora di inizio e durata; avviso dopo 12 ore (D16). Con turno chiuso l'elenco delle consegne spiega «Apri il turno per vedere le consegne».

### C2. Elenco delle consegne libere
- `DeliveriesRepository`: `available()` (`available_deliveries`), `claim(id)`, `mine()` (`my_deliveries`). `AvailableListController` con `RefreshFeed` (un caricamento alla volta, risposte vecchie scartate, ricarico ogni 10 s **solo a schermata visibile**, al ritorno in primo piano, a ogni avviso; **nessun** canale Realtime).
- Scheda: nome del cliente, via e civico (e città), orario promesso/richiesto («Entro le 20:15», «Prima possibile»), «N voci · € totale», «Pronta da N minuti» (da `ready_at`). **Nessun** telefono, note, email, coordinate o distanza (prima della presa il modello non li contiene: un test lo prova sul tipo).
- **Allarme in-app** per gli id nuovi (B3) con memoria di quelli già visti.
- **Presa in due passi:** tocco sulla scheda → pannello «Prendi questa consegna? [nome] · [via]» → «Prendi». Pulsante bloccato in volo; guardia interna contro il doppio tocco nello stesso frame. Esiti: successo → avvia la condivisione (D) e apre il dettaglio; `already_claimed` → «L'ha già presa un altro rider» e ricarico; `invalid_transition` → «Questa consegna non è più disponibile»; `not_in_shift` → «Apri prima il turno»; `forbidden`; rete/timeout → **si rilegge `my_deliveries()`**: se la consegna è comparsa è una presa riuscita (D8), altrimenti «Non è partita: controlla la connessione e riprova».

### C3. Consegne in corso e dettaglio (sola lettura + azioni esterne)
- In cima alla sezione Consegne: «In corso (N)» da `my_deliveries()` (stato `in_consegna`), con «Prossima» sulla corrente (D9); sotto «Libere». Su tablet (≥ 720 dp) elenco a sinistra e dettaglio a destra.
- **Dettaglio** (dati completi solo dei propri ordini): nome, **«Chiama il cliente»** (`tel:`, `PhoneLink.sanitize` tiene cifre e un `+` iniziale, rifiuta il resto, nessun numero scritto nel collegamento se non valido), indirizzo e «Citofono, scala, piano», righe dell'ordine (con SENZA e aggiunte), **«Da incassare € X · contanti o POS»**, **«Apri in Google Maps»** (`mapsDirectionsUri`, D2) con `LaunchMode.externalApplication`; se non si apre → «Non riesco ad aprire Google Maps: copia l'indirizzo» (pulsante «Copia»). Nessun `canLaunchUrl` come condizione (Android 11: `launchUrl` e gestione del `false`).
- Le azioni «Consegnata», «Rilascia» e la condivisione della posizione sono nel Blocco D.

### C4. Test
- Unit: `mapsDirectionsUri` (coordinate valide, (0,0) e fuori limite → indirizzo, caratteri `& # ? % + spazio a-capo` nell'indirizzo codificati, host e schema fissi, indirizzo vuoto → nessun collegamento); `PhoneLink.sanitize`; ordinamento e testi dell'elenco; errori della presa.
- Widget: elenco con turno chiuso/aperto; **doppio tocco su «Prendi» → una sola `claim`**; esito incerto risolto leggendo; `already_claimed` aggiorna l'elenco; ricarico fermo a schermata nascosta e dopo l'uscita; allarme in-app solo per id nuovi e fermato dalla presa; il dettaglio mostra telefono e note **solo** dopo la presa; layout a due pannelli; accessibilità (testo 200%, aree ≥ 48 dp, contrasto) su elenco, scheda e dettaglio.
- Mutazioni: ricarico che continua a schermata nascosta; presa senza blocco in volo; esito incerto trattato come errore; indirizzo non codificato; `tel:` senza ripulitura; telefono mostrato prima della presa; allarme per ogni ricarico.

### C5. Criteri di fatto e rischi
Come B6. **Rischio:** latenza dell'elenco (fino a 10 s) compensata dall'allarme push; tablet in orizzontale da provare.

---

## Blocco D — Consegna in corso e posizione (il blocco più delicato)

### D1. Scelta tecnica motivata (Android, permessi, batteria, policy)
- **Perché serve il servizio in primo piano:** con Google Maps aperto la nostra app è in secondo piano; senza un servizio in primo piano Android sospende il processo e la posizione si ferma. **Soluzione:** servizio di tipo `location` fornito da `geolocator` (`AndroidSettings(foregroundNotificationConfig: …)`: il plugin dichiara già `GeolocatorLocationService` con `foregroundServiceType="location"`; l'app dichiara i permessi). Verificato qui: manifest del plugin `geolocator_android 5.3.1` (servizio con tipo `location`; **non** dichiara i permessi: vanno aggiunti nel manifest dell'app).
- **Permessi:** `ACCESS_FINE_LOCATION` + `ACCESS_COARSE_LOCATION` «mentre usi l'app» (concessione a runtime dopo la spiegazione), `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_LOCATION` (obbligatorio da Android 14 pena `SecurityException`), `POST_NOTIFICATIONS` (Android 13+: senza, il servizio gira ma la notifica fissa è nascosta nel cassetto, resta visibile in «App attive»). **Nessun `ACCESS_BACKGROUND_LOCATION`**: un servizio di tipo `location` avviato con l'app visibile e il permesso «mentre usi l'app» continua a leggere la posizione anche quando l'app non è più visibile.
- **Android 14 e successivi:** il servizio parte solo da un tocco con l'app visibile (la presa, o «Riprendi la condivisione» all'apertura con una consegna in corso); da un messaggio push in secondo piano **non** può partire (limite di Android 12+): se il sistema chiude il processo, la condivisione riprende **alla prossima apertura dell'app**, che mostra «Condivisione ferma: tocca per riprendere» (da fermo il sistema non permette di avvisare prima). Da Android 15 i limiti di tempo dei servizi in primo piano non riguardano il tipo `location` (da riconfermare sul telefono di prova). L'utente può far scorrere via la notifica fissa (Android 13+) ma il servizio resta in «App attive» e si ferma da lì: l'app lo rileva e mostra lo stato «Condivisione ferma».
- **Posizione approssimata (Android 12+):** se il rider concede solo la «posizione approssimata» l'app lo rileva (`LocationAccuracyStatus`), chiede quella precisa e, se rifiutata, avvisa che «il cliente potrebbe non ricevere l'avviso “il rider è vicino”» (il server lo scarta oltre 150 m, §16.1 M4).
- **Batteria:** GNSS ad alta precisione è il costo principale. Misure di contenimento: aggiornamenti solo durante una consegna (non a turno aperto), intervallo di 5 s con `distanceFilter` 10 m, **invio** al più ogni 5 s e ogni 30 s da fermo, stop immediato a consegna conclusa; wake lock parziale abilitato nel servizio (senza, in sospensione profonda Android accumula e consegna le posizioni a raffica: M5 di §16.1); nessun Wi-Fi lock. Stima prudente da **misurare** (non è stata misurata): ordine di 5–10 % di batteria all'ora con schermo spento; consigliato il caricatore in auto (README F). Protocollo di misura in F (2 ore, schermo spento, Google Maps in primo piano, % prima e dopo).
- **Produttori aggressivi** (Xiaomi, Huawei, Samsung, ecc.): possono chiudere l'app anche con un servizio attivo se il risparmio batteria è su «ottimizzato»: nel README e nel profilo dell'app una guida «Batteria: nessuna limitazione per questa app» con pulsante che apre le impostazioni dell'app (`openAppSettings`). **Non** si chiede `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` (limitato da Google Play).
- **Google Play (solo se in futuro):** dichiarazione del servizio in primo piano di tipo posizione («condivisione in tempo reale della posizione col locale durante la consegna», con breve video), scheda «Sicurezza dei dati» (posizione precisa raccolta, condivisa col locale, cifrata in transito, cancellata a fine consegna), schermata di spiegazione prima del permesso (D4 di questo blocco). Nella v1 con APK diretto non si applicano (D11).
- **Prova obbligatoria prima di proseguire (Passo 0 del blocco):** su un telefono Android 14 reale, con Google Maps in primo piano e schermo spento 15 minuti, la posizione deve continuare ad arrivare a `rider_locations` (staff). **Se la prova fallisce**, ripiego `flutter_foreground_task` (decisione da registrare in `decisions.md`); non si passa al permesso «sempre» senza il consenso del titolare. Qui si può verificare solo il manifest compilato e il codice: la prova reale la fa il titolare con la checklist di F.

### D2. Posizione dietro interfacce (testabile senza GPS)
- `PositionSource` (astratta): `permission()`, `requestWhileInUse()`, `accuracyStatus()`, `positions({foregroundNotice}) → Stream<Fix>` (`lat, lng, accuracyM, heading, speedMps, at`), `openAppSettings()`; implementazione con `geolocator`, finta con flusso manuale e fine controllabile.
- `LocationBackend` (astratta): `push(orderId, Fix)` → `push_location`; errori tradotti in `PushLocationFailure(kind)`: `stop` (`not_in_delivery`, `not_in_shift`, `forbidden`, `order_not_found`, `not_authenticated`), `drop` (`invalid_location`), `transient` (rete e altro).

### D3. `LocationReporter` (macchina a stati pura; il cuore della privacy)
Ingressi: `target: TrackingTarget?` (id dell'ordine corrente, o nulla), flusso dei `Fix`, orologio. Regole:
1. **Nessun flusso di posizioni è aperto** se `target == null` o il permesso manca. `target` esiste **solo** con turno aperto **e** consegna `in_consegna` tra quelle di `my_deliveries()` (riletto ogni 60 s e a ogni evento, D9).
2. Invia l'**ultimo** `Fix` se è passato ≥ 5 s dall'ultimo invio **e** (spostamento ≥ 15 m **o** ≥ 30 s dall'ultimo invio); scarta i `Fix` più vecchi di 60 s, con accuratezza > 500 m, o (0,0); non accoda mai: un invio in volo fa saltare i `Fix` intermedi.
3. `stop` dal server → ferma tutto, rilegge turno e consegne, mostra il motivo; `drop` → scarta quel `Fix`; `transient` → scarta e continua, dopo 5 insuccessi di fila mostra «Posizione non inviata» senza fermare.
4. Si **ferma** per: target nullo, consegna conclusa/rilasciata/annullata, turno chiuso, uscita, permesso revocato, flusso terminato dal sistema.
5. Mai coordinate nei log, negli errori o sul disco; nessuna posizione conservata oltre l'ultima in memoria.
- `TrackingController`: calcola il `target` (corrente D9), avvia/ferma `PositionSource` e il servizio, ripete l'«assicura» al ritorno in primo piano (D1), espone `TrackingStatus` = `off | needsPermission | waitingFix | sending(ultimo invio) | problem(motivo) | stoppedBySystem`.

### D4. Schermate
- **Permessi (`permissions_flow.dart`)**, mostrata alla **prima presa** (dopo l'informativa del Blocco E): spiegazione in italiano semplice («Per far vedere al locale dove sei durante la consegna, l'app usa la posizione anche quando sei su Google Maps. Compare una notifica fissa. Appena consegni, smette.»), poi permesso di posizione, notifiche (Android 13+), posizione precisa, suggerimento batteria. Se il rider rifiuta, **può consegnare lo stesso** (domanda aperta n. 6) ma resta un riquadro «Posizione non condivisa: il locale non vede dove sei» e, se rifiutato in modo permanente, «Apri le impostazioni».
- **Riquadro di stato** (`tracking_status_card`) in cima al dettaglio e alla sezione Consegne: stato attuale in parole; **nessuna coordinata** mostrata.
- **«Consegnata»** → scheda `CompleteSheet` (D8): totale «Da incassare € X», **Contanti** / **POS** senza preselezione, conferma; esiti come D8; a successo: ferma o sposta la condivisione sulla consegna successiva, conferma breve, ritorno all'elenco.
- **«Rilascia la consegna»** (dettaglio, in fondo, meno evidente): «Tornerà a disposizione degli altri rider. Il cliente non riceve avvisi.» → `release_delivery`; ferma la condivisione per quell'ordine. (Il server non registra motivi: nessun campo.)
- **«Questa è la prossima»** tra più consegne in corso (D9).
- **Eventi dal locale:** `delivery_released`/`delivery_cancelled` (push in primo piano o all'apertura) → ricarico immediato, finestra «Consegna riassegnata / annullata: non portarla» e stop della condivisione.
- Uscita dall'account con una consegna in corso: bloccata (testo) — Blocco E.

### D5. Test (nessun GPS reale)
- **`LocationReporter` con orologio finto:** nessun invio con turno chiuso, senza consegna in corso, dopo «Consegnata», dopo «Rilascia», dopo l'uscita, dopo `delivery_cancelled`, con permesso revocato; solo per l'ordine corrente e cambio con «Questa è la prossima»; limite 5 s e battito 30 s; `Fix` vecchio, (0,0), accuratezza 600 m scartati; un solo invio in volo; `stop` per ognuno dei cinque codici; `drop` e `transient`; nessun invio dopo la fine del flusso; nessuna coordinata nei messaggi (controllo sul testo d'errore e sul log finto).
- **Widget:** presa → compare la richiesta di permesso la prima volta e non la seconda; rifiuto → riquadro e consegna possibile; `CompleteSheet` (nessuna preselezione, pulsante bloccato in volo, **doppio tocco → una sola chiamata**, esito incerto risolto leggendo, `invalid_transition` con consegna annullata, riassegnata); rilascio con conferma; consegne multiple e «Prossima»; ritorno in primo piano con consegna in corso e condivisione ferma → proposta di riprendere; accessibilità.
- **Manifest** (sorgente e, in F, compilato): elenco esatto dei permessi, servizio `location`, assenza di `ACCESS_BACKGROUND_LOCATION`.
- **Mutazioni:** invio senza controllo del turno; target anche se `status != in_consegna`; nessuna pausa tra invii; invio dopo `stop`; flusso non chiuso a fine consegna; ordine sbagliato (non il corrente); heartbeat che rinvia un `Fix` vecchio; preselezione di «Contanti»; completamento senza leggere l'esito incerto; `unregister` dopo `signOut` (da B); coordinate nel testo di un errore; aggiunta di `ACCESS_BACKGROUND_LOCATION`.

### D6. Criteri di fatto e rischi
Come B6, più: **Passo 0 superato su telefono** (o ripiego deciso), tutti i test del reporter verdi con le mutazioni rilevate, manifest compilato verificato. **Rischi:** comportamento dei produttori (batteria), posizione approssimata, processo chiuso dal sistema (si riprende all'apertura, documentato), consumo (da misurare in F).

---

## Blocco E — Report di fine turno, profilo e privacy

### E1. Report
- `ReportRepository`: `rows(shiftId)`, `summary(shiftId)`. Alla **chiusura del turno** (dopo `end_shift` riuscita) si apre il **report di fine turno**; è raggiungibile anche da «Turno» per il turno in corso (parziale) e per i turni degli ultimi 7 giorni (solo riepilogo se oltre le 12 ore).
- Contenuto: riepilogo (consegne, durata media, **totale contanti**, **totale POS**, «non indicato», annullate, in corso) e una riga per consegna con **nome del cliente**, via, ora di presa e di consegna, durata, totale e **Contanti / POS / «non indicato»** (mai mostrato come contanti: mutazione). Importi con virgola e simbolo €, orari in Europe/Rome. Oltre la finestra di 12 ore: «Per riservatezza i nomi dei clienti sono visibili per 12 ore dopo la consegna» (il server ne restituisce meno righe: l'app non cerca di ricostruirle).
- Nessuna condivisione o esportazione dall'app (D10/non-obiettivi): il report completo e il CSV restano al pannello dello staff.

### E2. Profilo
- Nome, telefono, email (sola lettura), sede, versione dell'app; stato dei permessi (posizione, notifiche, batteria) con «Apri impostazioni»; **informativa privacy**; «Esci».
- **Uscita:** con una consegna in corso → «Concludi o rilascia la consegna prima di uscire»; con turno aperto e nessuna consegna → avviso «Il turno resta aperto: chiudilo prima di uscire?» con «Chiudi il turno ed esci» / «Esci lo stesso»; poi `unregister` del token **prima** di `signOut`, pulizia dei dati locali (consegne, caricamenti, stato), stop del reporter.
- **Dati e cancellazione:** testo semplice («Per sapere quali dati abbiamo su di te o per farli cancellare, scrivi al locale») con pulsante che apre l'email a `PRIVACY_CONTACT_EMAIL` se configurata (`mailto:`), altrimenti solo il testo.

### E3. Informativa e presa visione
- `assets/legal/informativa_rider.md` con in testa `versione: rider-2026-12-v1`; descrive solo ciò che il sistema fa: posizione **solo a turno aperto e con una consegna in corso**, ogni 5–30 s, visibile allo staff della sede e all'admin (non ai clienti, tranne un messaggio di stato quando ha una sola consegna: §20.1), cancellata a fine consegna e in ogni caso dopo 6 ore; dati di turni e consegne conservati per contabilità e report; che cosa succede alla cancellazione dell'account (turni e consegne restano senza nome); come contattare il titolare. Punti legali **lasciati aperti**: base giuridica, tempi di conservazione, accordo con i lavoratori (domanda aperta n. 2). Modello HTML con segnaposto in `docs/legal/informativa-rider.modello.html` (Blocco F).
- `privacy_ack.dart` (sopra `KeyValueStore`, chiave per utente): schermata «Informativa per i rider» a **tutto schermo prima** del primo permesso di posizione e a ogni versione nuova, con «Ho letto» (non «Accetto»); finché non è stata letta non si chiede il permesso di posizione.

### E4. Test
- Report: righe e totali con contanti, POS, non indicato, annullata, in corso; formati; fuso (`TZ` diverso); messaggio delle 12 ore; apertura automatica dopo la chiusura del turno; nessun pulsante di condivisione.
- Profilo: uscita bloccata con consegna in corso; avviso con turno aperto; ordine `unregister` → `signOut`; pulizia locale; `mailto` solo se configurato.
- Privacy: informativa prima del permesso; nuova versione riproposta; presa visione per utente (un altro account sullo stesso telefono la rivede).
- Mutazioni: «non indicato» mostrato come contanti; informativa saltata; uscita consentita con consegna in corso; `unregister` dopo `signOut`; dati locali non puliti; ack globale invece che per utente.

### E5. Criteri di fatto
Come B6.

---

## Blocco F — Build, guida per il titolare, revisione finale

### F1. Build e verifiche (si fanno qui)
- `flutter analyze`, `flutter test` (TZ predefinito, `Europe/Rome`, `UTC`), `flutter build apk --debug` e `--release` (con `--android-project-arg=allowDebugSigning=true` solo per prova locale; mai distribuire), `appbundle` solo se serve in futuro. Dimensioni registrate.
- **Manifest compilato** (`aapt2`/`apkanalyzer`): permessi esattamente quelli attesi + quelli delle librerie (elencati e motivati); servizio `GeolocatorLocationService` con tipo `location`; nessun `ACCESS_BACKGROUND_LOCATION`, `CALL_PHONE`, archiviazione, `USE_FULL_SCREEN_INTENT`; `allowBackup=false`; cleartext disattivato; `debuggable` solo nel debug; nessun intent-filter oltre al lancio. Verifica che il suono sia presente nel pacchetto di rilascio (`keep.xml`).
- Suite di database ed e2e (pgTAP, `e2e-sql.sh`, Deno) rieseguite per intero con le altre due app: `apps/admin` e `apps/customer` **invariate** e verdi.

### F2. Guida per il titolare (README nuova sezione 9g «App rider» + ritocchi)
1. **Creare un rider** (estende §8): Dashboard → Users → Add user (email, password casuale mai comunicata, *Auto Confirm*); poi nello SQL editor `update public.profiles set role = 'rider', location_id = (select id from public.locations where name = 'Lequile') where email = '…';` con il controllo `select`. Il rider fa **«Primo accesso o password dimenticata»** nell'app, riceve il codice di 6 cifre e sceglie la sua password. Cambiare ruolo o sede cancella i suoi token push.
2. **Firebase** (stessa procedura della 9d, passo per passo, in parole semplici): console → stesso progetto → *Aggiungi app → Android* → nome pacchetto **`it.hamburgeria.rider`**, nome «Mister D Rider» → scarica `google-services.json` in `apps/rider/android/app/` (nel `.gitignore`, mai nel repository) → ricompila. Nessun nuovo secret.
3. **Compilare e firmare:** comando con `--dart-define=SUPABASE_URL=… SUPABASE_ANON_KEY=…`; **nuova chiave di firma** per l'app rider (`keytool`), `key.properties`, copia di sicurezza della chiave (se si perde non si aggiorna più l'app); come mandare l'APK ai rider e abilitare «installa da fonti sconosciute»; come aggiornare.
4. **Impostazioni del telefono del rider:** posizione «Consenti solo mentre l'app è in uso» e **precisa**; notifiche attive e canale «Nuove consegne» **su volume sveglia al massimo**; «Non disturbare» spento o con eccezione; batteria **«Nessuna limitazione»** per l'app; consiglio caricatore in auto; cosa fare se Android chiude l'app (aprirla: riprende la condivisione).
5. **Impostazioni del database** (sezione 5): `unclaimed_reminder_seconds` = **40** (impostarla esplicitamente anche se il ripiego è già 40; **mai 45 o più**: la sirena dura 45 s, decisions §31/§36), `shift_auto_close_hours`, e `select public.schedule_rider_alert_jobs();` se pg_cron si attiva dopo. Ordine di rilascio: `send-push`, poi `db push`.
6. **Cancellare un rider** (D12): chiudere il turno dal pannello, rilasciare le consegne, Dashboard → Users → Delete; cosa resta (turni e consegne senza nome) e come estrarre i dati di un rider con SQL (modello pronto, senza nomi dei clienti).
7. **Google Play (se un giorno servirà):** dichiarazione del servizio in primo piano di tipo posizione, scheda «Sicurezza dei dati», account sviluppatore: elenco di cosa preparare.

### F3. Checklist di prova su telefono (README §11, nuovo blocco «Rider», da fare col titolare)
Primo accesso con codice; account non rider → «non abilitato»; apri turno; ordine di prova in consegna dalla app clienti, «pronto» dal pannello → allarme (telefono bloccato, volume sveglia), rinvio dopo 45 s, il rinvio **si ferma** quando un altro rider la prende; presa con due rider insieme; dettaglio con telefono e note; «Chiama il cliente»; «Apri in Google Maps» con indirizzo e con coordinate; **posizione con Google Maps in primo piano e schermo spento 15 minuti** (staff vede il rider muoversi; il cliente vede solo il testo, §30); più consegne insieme (il cliente A non vede la posizione); «Consegnata» con contanti e con POS; rilascio dello staff → «Consegna riassegnata»; annullo dello staff → «Consegna annullata»; turno chiuso → report con i nomi; turno dimenticato chiuso da solo; uscita bloccata con consegna in corso; permesso di posizione revocato a metà; modalità aereo durante la presa e la chiusura; tablet in orizzontale; testo grande; **misura della batteria** (2 ore); verifica nel pannello che alla fine non resti nessuna posizione; verifica che dopo l'uscita il telefono non riceva più avvisi.

### F4. Revisione finale (modello più capace)
Revisione indipendente di tutto il ramo (SQL, `send-push`, app) con le «Domande di revisione» (§4) e il manifest compilato; round di correzioni; verifiche finali di **tutte e tre** le app e del backend; `decisions.md` §31+ (scelte, mutazioni, requisiti dell'allarme rider) e `progress.md` aggiornati; unione in `main` solo dopo l'approvazione del titolare.

### F5. Modelli legali
`docs/legal/informativa-rider.modello.html` con segnaposto `[[…]]` e riquadro rosso «modello da confermare, non pubblicare così com'è», come i modelli della Fase 2; descrive solo ciò che il sistema fa; punti aperti non decisi (basi giuridiche, conservazione, controllo a distanza dei lavoratori).

---

## Lavoro collegato G — App clienti senza mappa (decisions §30; piccolo, indipendente)

Non fa parte dei blocchi A–F ma discende dalla stessa decisione e va fatto **prima del collaudo sul campo**. In `apps/customer`: togliere `flutter_map`, `latlong2`, `MAP_TILE_URL`/`MAP_TILE_ATTRIBUTION` e `tracking/map_config.dart`; `TrackingView` mostra solo il riquadro testuale («Il rider è in viaggio verso di te» con l'ora dell'ultimo aggiornamento, e i motivi di §20.1: «Il rider ha un'altra consegna prima della tua», «Posizione non aggiornata», nessun dato ancora) **senza mai mostrare né conservare coordinate o distanze**; aggiornare i test (la mappa e i suoi ripieghi spariscono, le mutazioni «server OSM pubblico ammesso» e simili diventano senza oggetto) e README 9c (variabili, tabella di §9c, checklist «Mappa con `MAP_TILE_URL` reale»). Valutare nello stesso lavoro se il polling a 5 s di `my_order_tracking` serve ancora (basterebbe `reason` ogni 15–30 s: fatto, 15 s) e se la RPC debba smettere di restituire le coordinate (minimizzazione; richiede una migrazione e la conferma del titolare): **fatto con la migrazione 0026 su decisione del titolare in autonomia (decisions §36, MD-1)**. Il pannello dello staff e il server non cambiano. Modello: intermedio, con revisione.

---

## Ordine di esecuzione, modelli e dipendenze

**Ordine:** A → B → C → D → E → F. **B può partire in parallelo ad A** (usa solo finti e il contratto del §6) ma **non** si unisce prima della revisione di A; C comincia dopo A e B; D dopo C (usa la presa e il dettaglio); E dopo C (può sovrapporsi a D, tranne l'uscita con la consegna in corso e l'informativa prima del permesso, che dipendono da D); F per ultimo; G in qualsiasi momento prima di F3. Ogni blocco: test, implementazione, mutazioni, revisione indipendente, correzioni, commit e push, `progress.md`.

| Blocco | Modello | Perché |
|---|---|---|
| A SQL/RPC e `send-push` | **Più capace** (sia scrittura sia revisione) | Sicurezza dei dati, RLS, concorrenza (blocchi, corse), job |
| B Scheletro, accesso, push, allarme | **Più capace** per ruolo/token/sessione e coerenza del canale (scrittura e revisione); scheletro e copie meccaniche possono essere fatti da un modello **intermedio** sotto la sua revisione | Un errore qui apre l'app a chi non è rider o lascia token dopo l'uscita |
| C Turni ed elenco | **Intermedio** per scrittura (interfaccia e finti su schemi già visti); revisione del più capace sulla presa e sull'esito incerto | Logica di concorrenza lato app piccola e già provata in Fase 2 |
| D Consegna in corso e posizione | **Più capace** (scrittura e revisione) | Permessi e servizio Android 14, privacy della posizione, macchina a stati, batteria |
| E Report, profilo, privacy | **Intermedio** per report e profilo; **più capace** per uscita/pulizia dei dati e per il testo dell'informativa (da far rivedere a un professionista) | Dati personali di clienti e rider |
| F Build, guida, checklist, modelli legali | **Leggero** per README, checklist, modelli e build; **più capace** solo per la revisione finale (F4) e per la lettura del manifest compilato | Testi e comandi; la revisione finale decide l'unione |
| G App clienti senza mappa | **Intermedio** con revisione | Rimozione guidata dai test |

## Rischi principali
1. **Servizio in primo piano non verificabile qui** (Passo 0 del Blocco D su telefono Android 14 reale; ripiego `flutter_foreground_task`).
2. **Allarme e volume** dipendono dal telefono (volume sveglia, Non disturbare, batteria): provarlo con il titolare (come per i tablet, §27–§29).
3. **Privacy dei lavoratori:** i testi e l'eventuale procedura per il controllo a distanza dei dipendenti non sono decisioni tecniche (domanda aperta n. 2).
4. **Policy e firme già provate** toccate in A1–A2: rieseguire tutte le suite.
5. **SMTP personalizzato** necessario anche per i rider (primo accesso).

## Fuori perimetro (Fase 3)
iOS; mappe; distanza e ordinamento per vicinanza; coda offline; foto/firma di consegna; chat; compensi; pagina del pannello per creare i rider; Google Play; pacchetto condiviso; cambio del server per sospendere un allarme già suonante quando un altro rider prende la consegna (richiede messaggio dati e Kotlin: come §29 «Possibili miglioramenti»).

## Domande aperte per il titolare (in parole semplici)

1. **Nome e aspetto:** l'app dei rider si chiamerà «Mister D Rider»? Usiamo lo stesso logo e gli stessi colori dell'app clienti?
2. **Chi sono i rider?** Sono dipendenti, collaboratori o lavoratori autonomi? Per i dipendenti la legge italiana può chiedere un accordo o un'autorizzazione prima di usare la posizione (controllo a distanza): ne parli col tuo consulente del lavoro? Ci serve una persona che riveda anche l'informativa privacy per i rider.
3. **Telefono:** i rider usano il proprio telefono o uno del locale? (Cambia cosa possiamo chiedere di impostare, la batteria e il testo dell'informativa.)
4. **Come arriva l'app ai rider:** per ora ti mando un file da installare sul loro telefono (come per i tablet) oppure preferisci subito Google Play (account sviluppatore, controlli di Google e un modulo sulla posizione)? Noi consigliamo il file per cominciare.
5. **Cosa vede il rider prima di accettare:** nome del cliente e **via con numero civico** (come adesso) oppure solo la via? **Proposta (revisione del Blocco A):** prima della presa solo nome e via (senza civico), il civico dopo la presa; serve un campo separato per il civico al momento dell'ordine (app clienti e `place_order`), quindi va deciso prima del Blocco C.
6. **Posizione e rifiuto:** se un rider non vuole o non può condividere la posizione durante una consegna, può consegnare lo stesso (il locale non lo vede sulla mappa)? E può spegnere la condivisione da solo durante una consegna? Noi proponiamo: può consegnare, ma l'app lo segnala; non può spegnerla da solo.
7. **Allarme:** va bene una sirena **diversa** da quella dello staff, ripetuta ogni 40 secondi (senza pause) finché nessuno prende la consegna, per al massimo circa 80 minuti, e **mai** a chi sta già portando una consegna? Oppure vuoi più o meno tempo?
8. **Turno dimenticato:** dopo quante ore chiudiamo da soli un turno che il rider ha dimenticato aperto? Noi proponiamo 14 (l'app avvisa a 12).
9. **Più consegne insieme:** quando un rider ha più consegne, la posizione si invia per quella che sta portando per prima; può cambiare lui quale è la «prossima». Va bene?
10. **Account dei rider:** per ora li crei tu da Supabase con un comando (te lo scriviamo passo per passo). Ti serve una pagina nel pannello per farlo in un clic, o vi basta così (pochi rider)?
11. **Nomi dei clienti nel report condiviso (m-10 della revisione finale):** il rider può condividere fuori dall'app un testo con i **nomi** dei clienti (mai indirizzi, telefoni, email). Il piano D10 lo escludeva; il Blocco E lo ha reso possibile (decisions §35) e l'informativa lo dice. **Domanda al titolare:** va bene così (comodo per il rider, ma i nomi escono dall'app), oppure si toglie la condivisione e il rider vede il report solo nell'app? Da decidere con il consulente privacy.
12. **Pagina delle licenze (m-12):** l'app rider non ha la pagina «Licenze» che mostra le licenze open source delle librerie usate (le stesse non sono ancora previste nelle altre app: punto mn-5 della Fase 2). Serve metterla prima della distribuzione ai rider o basta quando si pubblicherà su Google Play?
13. **Notifica «consegna presa» (MD-2 della revisione finale):** il titolare ha deciso di **non** mandarla (decisions §36): la sirena finisce da sola e la notifica «Nuova consegna disponibile» resta nella tendina degli altri rider. Da rivalutare dopo la prova sul campo se il rumore dà fastidio.

## Dopo la Fase 3
Estrazione di `packages/hamburgeria_core` (push, configurazione, aggiornamenti in tempo reale, harness) con le tre app e i loro test come rete di sicurezza; Fase 4: prova sul campo (rider reali, batteria, allarme, Android di produttori diversi) e pubblicazione.
