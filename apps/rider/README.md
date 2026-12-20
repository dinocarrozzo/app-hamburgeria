# Mister D Rider (`apps/rider`)

App Android per i rider (package `it.hamburgeria.rider`). Nessuna registrazione, nessuna mappa.

- **Blocco B (fatto):** accesso con email e password (primo accesso con codice di 6 cifre), solo ruolo `rider`, notifiche push e allarme «nuova consegna».
- **Blocco C (fatto):** turno (apri e chiudi), consegne libere, presa in due passi, «Rilascia», le mie consegne (in corso e concluse), dettaglio con «Chiama il cliente» e «Apri in Google Maps».
- **Blocco D (fatto):** consegna in corso con «Consegnata» (contanti o POS), «Segna come prossima» e condivisione della posizione col locale durante la consegna (servizio in primo piano di tipo `location`). - **Blocco E (fatto):** report di fine turno, profilo con informativa (testo **provvisorio**), uscita e chiusura turno bloccate con una consegna in corso.
- **Blocchi F e G (fatti):** build e guida per il titolare, checklist di prova su telefono, modello legale dell'informativa, app clienti senza mappa; migrazione **0026** (il cliente non riceve più le coordinate del rider: decisions §36). **Non provata su un telefono vero**: manca il Passo 0 qui sotto.

Guida completa (creare un rider, cancellarlo, Firebase, build e firma, distribuzione dell'APK, requisiti dell'allarme, limiti noti): **README principale, sezione 9g**; checklist su telefono: README §11, blocco «App rider (Fase 3, Blocco F)». Decisioni: `docs/superpowers/decisions.md` §32 (scheletro), §33 (turni e consegne), §34 (consegna in corso e posizione), §35 (report, profilo, uscita) e §36 (chiusura della Fase 3).

```bash
flutter pub get
flutter analyze && flutter test
flutter build apk --debug --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
```

Il suono dell'allarme si rigenera con `python3 scripts/gen-delivery-alarm.py` (e `--inapp` per quello dell'app aperta): il test di coerenza verifica che i file committati siano quelli prodotti dallo script.

## Come funzionano turno e consegne (Blocco C)

| Cosa | Come |
|---|---|
| **Turno** | `start_shift()` / `end_shift()`; la sede è quella del profilo (il server non permette di sceglierla). Dopo 12 ore compare «vuoi chiuderlo?»; se il locale o il sistema chiude il turno, l'app lo dice. |
| **Consegne libere** | `available_deliveries()`: nome del cliente, indirizzo, orario, voci e totale, «Pronta da N minuti». **Nessun** telefono, nota, email o coordinata: il modello `AvailableDelivery` non ha nemmeno quei campi. |
| **Presa** | Tocco sulla scheda → pannello «Prendi questa consegna?» → «Prendi». Una sola chiamata anche con il doppio tocco. Ogni errore del server ha il suo testo in italiano (già presa, non più disponibile, turno chiuso, …). Se la rete cade dopo l'invio, l'app rilegge `my_deliveries()` e decide da lì. |
| **Le mie consegne** | `my_deliveries()`: «In corso» in cima (con «Prossima» se sono più d'una), «Libere», «Concluse» (ultime 12 ore). Telefono, citofono e coordinate li dà il server **solo** per la consegna in corso. |
| **Aggiornamento** | Avvisi push (rilettura immediata), segnale Realtime se il server lo manda, ricarico di riserva ogni 12 s **solo** con turno aperto e schermata visibile (mai in secondo piano o con un'altra scheda). Tirando giù si aggiorna a mano. |
| **Tablet** | Da 720 dp elenco a sinistra e dettaglio a destra. |

Struttura: `lib/shift/` (turno), `lib/deliveries/` (elenco, presa, dettaglio), `lib/core/refresh_feed.dart` (un caricamento alla volta, risposte vecchie scartate, giro di riserva), `lib/core/visibility.dart` (schermata visibile / app in primo piano), `lib/core/maps_link.dart` (collegamenti a Google Maps e `tel:`).

Test: `test/shift/`, `test/deliveries/`, `test/core/` con finti in `test/support/delivery_fakes.dart` (nessuna rete, nessun GPS).

## Consegna in corso e posizione (Blocco D)

| Cosa | Come |
|---|---|
| **Consegnata** | Scheda con «Da incassare € X», **Contanti** / **POS** (nessuno già scelto), «Conferma» → `complete_delivery(p_order_id, p_paid_with)`. Nessun importo da scrivere, niente resto. Una sola chiamata anche col doppio tocco. Esito incerto o consegna cambiata dal locale: si rilegge `my_deliveries()` e si spiega (registrata, annullata, riassegnata, già chiusa). |
| **Segna come prossima** | Con più consegne in corso: la posizione va **solo** alla consegna corrente (la prima presa o quella scelta). |
| **Quando si invia** | Solo con turno aperto **e** una consegna `in_consegna`; al massimo ogni 5 s; da fermo una ogni 30 s; posizioni più vecchie di 60 s, imprecise oltre 500 m o (0,0) scartate; nessuna coda; senza rete dopo 5 insuccessi un tentativo ogni 30 s. Il server ignora comunque gli invii a meno di 3 s. |
| **Partenza e arresto** | Parte **solo da un tocco** con l'app visibile: la presa o «Condividi la posizione» nel riquadro. Si ferma a «Consegnata», «Rilascia», consegna annullata o riassegnata, turno chiuso, uscita, cambio di account, permesso tolto, posizione spenta, fermo del server. |
| **Permessi** | `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION` («mentre usi l'app»), `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_LOCATION`. **Mai** `ACCESS_BACKGROUND_LOCATION`. Il servizio `GeolocatorLocationService` (`foregroundServiceType="location"`) è del plugin `geolocator`. |
| **Notifica fissa** | «Consegna in corso» — «La tua posizione è condivisa con il locale», canale «Posizione durante la consegna» (`geolocator_channel_01`, creato da `RiderApplication.kt` con importanza bassa: il plugin lo creerebbe nascosto). |
| **Rifiuto** | «Non ora» o permesso negato: si consegna lo stesso, con il riquadro «Posizione non condivisa: il locale non vede dove sei». |
| **Privacy** | Informativa breve (testo **provvisorio**, `lib/tracking/location_notice.dart`), letta una volta per account e versione. Nessuna posizione salvata sul telefono, nessuna coordinata in log o messaggi. |

Struttura: `lib/tracking/` (`position_source.dart` e `geolocator_position_source.dart` per il GPS, `location_backend.dart` per `push_location`, `location_reporter.dart` con le regole d'invio, `tracking_controller.dart` per quando e per quale consegna, `sharing_flow.dart` per informativa e permesso, `tracking_status_card.dart`), `lib/deliveries/complete_sheet.dart`. Test: `test/tracking/` e `test/deliveries/complete_test.dart` con GPS e server finti (`test/support/position_fakes.dart`): **nessuna posizione reale**.

## Passo 0 — prova sul telefono (per il titolare, prima dell'uso vero)

Qui non c'è un telefono: questa prova va fatta su un **Android 14** reale (meglio anche su un Android 15 e sul telefono che useranno i rider). Serve un Supabase di prova con 0024–0025, un rider di prova e lo staff collegato al pannello.

1. Installa l'APK di prova (`flutter build apk --debug --dart-define=…`), accedi come rider, apri il turno.
2. Dal pannello o dall'app clienti crea un ordine **in consegna** e portalo a «pronto». Nell'app rider prendi la consegna: alla prima volta compaiono l'informativa breve e la richiesta di Android. Scegli **«Mentre usi l'app»** e **«Posizione precisa»**. Controlla che non venga mai proposto «Consenti sempre».
3. Deve comparire la notifica fissa **«Consegna in corso — La tua posizione è condivisa con il locale»**.
4. Tocca «Apri in Google Maps» e avvia la navigazione. **Spegni lo schermo per 15 minuti** (telefono fermo o in auto).
5. Intanto, nel pannello (Mappa) o con `select order_id, recorded_at from public.rider_locations;` ogni minuto: `recorded_at` deve avanzare, con al massimo ~30 s fra un aggiornamento e l'altro (anche da fermo).
6. Riaccendi, torna nell'app, tocca «Consegnata» → «Contanti» → «Conferma»: la notifica fissa sparisce e la riga in `rider_locations` non c'è più.
7. Ripeti con «Rilascia» e con la consegna annullata dal pannello: la notifica sparisce ogni volta.
8. Annota: marca e modello, versione di Android, impostazione della batteria per l'app, percentuale di batteria prima e dopo.

**Se al punto 5 la posizione si ferma** (anche con la batteria su «Nessuna limitazione»): non si passa al permesso «sempre» senza il consenso del titolare. Il ripiego previsto è il pacchetto **`flutter_foreground_task`** (servizio in primo piano proprio, con un secondo isolate che legge la posizione e la invia): va registrato in `docs/superpowers/decisions.md` e richiede di rifare il Blocco D sopra quel servizio (il `LocationReporter` resta uguale, cambia la fonte delle posizioni).

## Blocco E: report, profilo, uscita

- **Report di fine turno:** si apre alla chiusura del turno (nomi dei clienti, contanti, POS, orari); «Condividi il report» manda **solo testo** (senza indirizzi o telefoni). Gli ultimi 7 giorni sono nella pagina Turno; i nomi restano visibili 12 ore dalla presa della consegna (e non oltre 12 ore dopo la fine del turno: regola del server).
- **Uscita e chiusura turno** sono bloccate con una consegna in corso; all'uscita i dati locali si cancellano. **Offline voluto:** se all'avvio il profilo non si legge (rete assente) l'uscita non è bloccata dalla guardia «consegna in corso» (non si resta intrappolati nell'app); la posizione in quel caso non era partita (decisions §35/§36).
- **Profilo:** nome, email, notifiche, informativa rider (`assets/legal/informativa_rider.md`, **segnaposto da far rivedere**), guida batteria. «Scarica i miei dati» non c'è (manca una RPC per i rider); per cancellare i dati si scrive al locale (`PRIVACY_CONTACT_EMAIL` opzionale via `--dart-define`).
- Dettagli e prove di mutazione: `docs/superpowers/decisions.md` §35.
