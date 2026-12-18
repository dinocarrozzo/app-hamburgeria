# Registro di avanzamento — Fase 1 (ricostruzione)

Il lavoro precedente è andato perso (nessun archivio online). Ricostruzione dal piano e da `decisions.md`.
Regola: ogni task completato e revisionato viene committato e spinto sul ramo `fase1-backend-admin`.

| Task | Stato |
|---|---|
| 1 Scaffold e strumenti | completato (verificato: test-db 1/1, flutter analyze/test verdi) |
| 2+3 Menu, profili e ruoli (SQL) | completato e revisionato (3/3 file, 121 asserzioni) |
| 4 Ordini e place_order | implementato e revisionato; ritocchi §7 applicati direttamente a 0003/03 (on conflict → idempotency_conflict, telefono ≤ 30 / email ≤ 254, programmati ≤ 7 giorni, order_items.position; 03_place_order 208 asserzioni) |
| 5 Workflow ordini + set_orders_enabled | implementato in 0004_order_workflow.sql (04_workflow 279 asserzioni dopo il fix round 1, suite 5/5), in attesa di revisione. Scelte: set_orders_enabled nella stessa migrazione (non in una propria); realtime tramite funzione interna `add_orders_to_realtime_publication()` richiamata dalla migrazione (rieseguibile nei test); `p_enabled` NULL → `invalid_request`; nessuna riga outbox se l'ordine non ha più cliente |
| 6 Fedeltà | completato e revisionato (05_loyalty 163 asserzioni; ritocchi in decisions §8 da fare nel Task 7) |
| 7 Novità e token push (+ ritocchi Task 6) | completato e revisionato (06_news_push 123 asserzioni, 05_loyalty 177) |
| 8a Notifiche push: parte SQL (decisions §9.1) | completato e revisionato (2 round di correzioni; 1290 asserzioni totali) |
| 8b Notifiche push: Edge Function `send-push` (FCM) | completato e revisionato (136 test Deno) |
| 9 Pannello: login, ruoli, registrazione token push | completato e revisionato (2 round; 67 test Flutter) |
| 10 Pannello: ordini (tablet Android) | completato e revisionato (round 1: giorno corretto per ordini programmati; 179 test Flutter) |
| 11 Pannello: menu (+ save_product, set_product_availability, troncamento requested_time) | completato e revisionato (08_menu_admin 153 asserzioni; 256 test Flutter); ritocchi in carico al Task 12 |
| 12 Pannello: fedeltà e novità (+ ritocchi Task 11) | implementato, in attesa di revisione (08_menu_admin 178 asserzioni; 448 test Flutter, anche con TZ=Europe/Rome) |
| 13 Seed, e2e SQL, guida alla pubblicazione (FCM) | implementato, in attesa di revisione (seed idempotente; e2e-sql 127 asserzioni, provato che fallisce con attesi sbagliati; README con guida al deploy e checklist di staging; nulla verificato su Supabase/Firebase/Android reali) |
| Revisione finale Fase 1 | completata e passata finale approvata (nessun Critical/Important); Fase 1 unita in `main` |
| 14 App Android per i tablet (build APK, FCM, canale, tap, buffer cold-start, retry registrazione) | completato e revisionato (APK debug/release costruiti qui; non provato su tablet reale né con Firebase reale); unito in `main` |


## Estensione rider/notifiche/promozioni
Bozza in spec §12 (decisioni raccolte con il committente: app rider separata, rider sceglie da elenco, mappa OSM, promozioni con segmenti). Da completare: turni del rider; poi design scritto e piano dedicato (Fase 3). Non iniziare l'implementazione prima dell'approvazione del design.


## Mandato di autonomia (2026-12-08)
Il committente dorme e ha chiesto di proseguire da solo e riferire al ritorno. Piano di lavoro: finire la Fase 1 (Task 8a/8b, 9–13, revisione finale), poi scrivere design e piano della Fase 1b (rider, promozioni, report) e costruirla se il tempo lo permette. Report al ritorno in `docs/superpowers/report-al-committente.md`.


## Prossimi passi (2026-12-10)
- Design rider/posizione/promozioni/report scritto: `docs/superpowers/specs/2026-12-10-rider-promozioni-design.md` (da approvare; nessun codice).
- Guida per il titolare per la prova su ambienti veri: `docs/PROVA-SU-AMBIENTI-VERI.md` (Supabase + Firebase + tablet).
- Ordine: prova su ambienti veri → Fase 1b backend/pannello (rider, promozioni, report) → Fase 2 app clienti → Fase 3 app rider → Fase 4 pubblicazione.

## Fase 1b (rider, posizione, report, promozioni) — approvata il 2026-12-10
Piano: `docs/superpowers/plans/2026-12-10-fase1b-rider-promo.md`. Ramo `fase1b-rider-promo`.

| Blocco | Stato |
|---|---|
| A Ruolo rider, turni, consegne | implementato, in revisione dopo il round di correzioni (migrazioni 0009–0012; pgTAP 09_rider_shifts 112 e 10_rider_deliveries 261 asserzioni, suite 11/11; e2e-sql 208 asserzioni con 8 corse reali a due sessioni; mutazioni SQL 53/54 rilevate (1 equivalente motivata) + 6 e2e; Flutter apps/admin 564 test; scelte in decisions §15 e §15.1; Blocco B ora 0013–0014) |
| B Posizione e report di turno | implementato, in revisione dopo il round di correzioni (migrazioni 0013–0014, ritocchi a 0010 e 0012; pgTAP 09 113, 11_rider_location 203 e 12_shift_report 80 asserzioni, suite 13/13; e2e-sql 263 asserzioni con 3 corse reali su push_location; mutazioni 0013 39/48, 0014 26/29, correzioni 7/7, e2e 4/4, le altre equivalenti motivate; scelte in decisions §16 e §16.1; **B e C vanno in produzione insieme**) |
| C Promozioni + invio | implementato, in revisione dopo il round di correzioni (migrazioni 0015–0016, `send-push`; pgTAP 13_campaigns 377, 14_rider_push 146, 07_push 290 asserzioni, suite 15/15; e2e-sql 341 asserzioni con 2 corse reali sulle promozioni; Deno 198 test; mutazioni SQL 73/81 + round 21/22 (equivalenti motivate), e2e 2/2; scelte in decisions §17, §17.1 e §17.2; **B e C vanno in produzione insieme, prima `send-push` poi le migrazioni**) |
| D Pagine del pannello | completato (Promozioni solo admin con anteprima, limite morbido, «Invia comunque», «Aggiorna» e ricarico automatico; Rider e report con rilascio, chiusura del turno visto (`close_rider_shift`), report ed esportazione CSV sicura; Mappa con `flutter_map` e `MAP_TILE_URL`, ripiego su Google Maps, avviso se le tessere non si caricano; aggiornamenti raggruppati e sospesi a sezione nascosta; voci di menu per ruolo; nomi dei rider con `location_riders()` (0017); scelte in decisions §18 e §19) |
| Revisione finale Fase 1b | fatta il 2026-12-12 (nessun critico; I1–I4 e M1–M11 corretti: migrazione 0018 `app_setting` con ripiego Vault, `images_not_configured`, `close_rider_shift`; 0016 revoca anche le sequenze; README §11 con sequenza di rilascio, backup e rientro da un `db push` parziale; decisions §19). Verifiche finali: pgTAP 17/17 file (16_app_setting 61 asserzioni), e2e-sql 342, Deno 198, `flutter analyze` pulito, `flutter test` 723 + 1 saltato (TZ=Europe/Rome 724), build web OK; mutazioni 0018 14/14, Flutter 16/16 + 2/2 dopo i rinforzi dei test |

## Fase 2 (app clienti) — piano scritto il 2026-12-18
Piano: `docs/superpowers/plans/2026-12-18-fase2-app-clienti.md`. Ramo `fase2-app-clienti`. Decisioni prese su delega del committente (D1–D20 nel piano); da confermare: logo/colori/nome, testi legali, fornitore delle mappe, account Apple e ID App Store, mittente delle email (SMTP), zona/ordine minimo di Lequile (fatto in 0021 con i dati del titolare, da applicare: `supabase/menu/lequile_zone_consegna.sql`).

| Blocco | Stato |
|---|---|
| A Backend per il cliente (0019 letture: `my_orders`, `my_order`, `my_order_tracking`, `loyalty_program`, `public_campaigns`; policy `rider_locations` senza ramo cliente; 0020: `set_marketing_consent`, `export_my_data`, `delete_my_account`; `send-push` con APNs) | parte SQL implementata, round di correzioni fatto, in revisione (0019–0020; pgTAP 17_customer_app 129, 18_customer_privacy 137, suite 19/19 con 3031 asserzioni; e2e-sql 383; mutazioni primo giro 0019 28/29, 0020 37/38, e2e 2/2; round di correzioni 35/35; scelte in decisions §20 e §20.1). Da fare: A3 `send-push` APNs; verifica su staging di `delete_my_account` su `auth.users` |
| A+ Zone e orario di consegna (richiesta del titolare: 0021 `delivery_zones`, `locations.delivery_hours`, `place_order` con `p_zone_id`; dati di Lequile in `supabase/menu/lequile_zone_consegna.sql`, non applicati) | implementato, revisionato («pronto»), correzioni M1 e B1–B5 fatte (pgTAP 19_delivery_zones 110, suite 20/20 con 3145 asserzioni; e2e-sql 400 con la sezione (q); mutazioni 24/24 + 11/11; scelte in decisions §21 e §21.1). Da confermare col titolare: fascia = orario di arrivo, minimo 20 € del fuori zona. Pagina zone nel pannello admin rimandata al Blocco D/E |
| B Scheletro `apps/customer`, accesso (codice email), tema, navigazione e collegamenti | implementato, in revisione (app «Mister D BigBurgers», `it.hamburgeria.app`; splash, shell Home/Menu/Ordini/Profilo con `go_router`, ospite/registrato con redirect a `/login?next=`, registrazione/conferma/recupero con codice di 6 cifre, tema carbone/arancio, collegamenti `hamburgeria://` con elenco chiuso, registrazione push `app='customer'` con annullamento prima dell'uscita, canali Android `orders`/`promotions`/`info`, iOS senza firma; 103 test verdi anche con TZ=Europe/Rome e TZ=UTC, `flutter analyze` pulito, build web release e APK debug riuscite; mutazioni 22/22 dopo 2 test aggiunti; scelte in decisions §22). **Round di correzioni dopo la revisione fatto** (C1 nessuna sessione dai link, C2 stream dell'accesso tollerante agli errori anche nel pannello, I1–I4, minori; 264 test clienti e 725 pannello, mutazioni 32/32; decisions §22.1) |
| C Home, menu per sede, novità, promozioni, fedeltà | implementato, in revisione (home con banner per gli ospiti, scelta e ultima sede, stato aperto/chiuso e orari in Europe/Rome anche oltre la mezzanotte, fascia di consegna, fedeltà, novità e promozioni; menu per sede a schede con copia offline; scheda prodotto con gruppi min/max, prezzi extra, ingredienti rimovibili, quantità, prezzo indicativo e avviso allergie; Lecce solo consultazione senza pulsanti d'ordine; pagine novità, promozione (`hamburgeria://promo/<id>`) e punti e premi; aggiunta al carrello pronta per il Blocco D; 264 test verdi con TZ predefinito, Europe/Rome, UTC e America/New_York; `flutter analyze` pulito, build web release e APK debug riuscite; mutazioni 26/26; scelte in decisions §23). **Round di correzioni dopo la revisione fatto** (A1 pulsante Home e promozione con `push`, M1 scheda Menu sulla sede scelta, M2 copia che scade dopo 7 giorni con «aggiornato al gg/mm», M3 test di sicurezza, B1–B6; 387 test verdi con il Blocco D, TZ predefinito, Europe/Rome e UTC, mutazioni 27/27; decisions §23.1) |
| D Carrello, checkout (idempotenza), ordini in tempo reale | implementato, in revisione (carrello sul telefono per una sola sede con conferma al cambio, riconciliazione con il menu; cassa di Lequile con consegna/asporto, comuni da `delivery_zones` con tariffa e minimo prima dell'invio, fasce di 15 minuti in Europe/Rome con la fascia di consegna come orario di arrivo, posizione facoltativa, premio, pagamento alla consegna/ritiro; `place_order` con chiave di idempotenza conservata e riusata nei ritenti, blocco del doppio tocco, tutti gli errori del server in italiano; ordini con «Carica altri» a cursore e dettaglio con Realtime come segnale + controllo ogni 12 s a schermata visibile, annullamento solo in «nuovo»; 358 test verdi con TZ Europe/Rome, UTC e America/New_York (94 nuovi); `flutter analyze` pulito; build web release e APK debug riuscite; mutazioni 35/35 dopo 3 test aggiunti (2 equivalenti da sole, rilevate insieme); scelte in decisions §24). Prova manuale contro un Supabase di prova non fatta (nessun Supabase qui): checklist README §11 «Blocco D» |
| E Tracciamento con mappa, notifiche, consenso, profilo, esportazione ed eliminazione account | da fare |
| F Build Android e iOS, guida per il titolare, revisione finale | da fare |
