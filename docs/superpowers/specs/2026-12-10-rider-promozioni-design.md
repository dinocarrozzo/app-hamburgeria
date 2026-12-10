# Rider, posizione in tempo reale, promozioni e report — Design

Data: 2026-12-10. Stato: **bozza da approvare** (nessun codice scritto per questa parte).
Estende `2026-10-20-hamburgeria-app-design.md` (§12–§13) e si appoggia sulla Fase 1 già costruita
(backend Supabase, coda di notifiche FCM, app di gestione per i tablet Android).

## 1. Cosa decide il committente (già confermato in chat)

- **App rider separata** dall'app clienti (stesso progetto, due applicazioni negli store).
- **Il rider sceglie** la consegna da un elenco di ordini pronti e in attesa nella sua sede; chi accetta per primo la prende. All'accettazione l'ordine riceve l'**identificativo del rider** (serve ai report di fine turno).
- **Nell'elenco** il rider vede **nome del cliente e via di consegna** (per capire quali consegne sono vicine e compatibili con un giro). Telefono, note (citofono, piano) e dati completi **solo dopo l'accettazione**.
- **Dopo l'accettazione:** dati completi, **collegamento diretto a Google Maps** per avviare il percorso, tasto **"chiama il cliente"**.
- **Alla chiusura** della consegna il rider risponde obbligatoriamente: **pagato in contanti o con POS?** (serve al report).
- **Turni:** inizio e fine turno nell'app; il rider vede e accetta consegne solo in turno. **Report di fine turno** con il **nome del cliente di ogni consegna**, orari, importi e totali separati per contanti e POS.
- **Cliente:** lo stato passa da "accettato, in lavorazione" a **"consegnato al rider per la consegna"** e da quel momento vede la **posizione del rider in tempo reale su mappa** (OpenStreetMap).
- **Promozioni dal pannello:** testo, **immagini**, **collegamenti diretti** (aprono la schermata giusta dell'app); segmenti estendibili (primi: "tutti" e "chi ha dato il consenso"); tipo **promozione** (solo a chi ha il consenso) oppure **avviso informativo** (a tutti i clienti con notifiche attive). **Un limite di una promozione al giorno per cliente come soglia di avviso, non come blocco** ("Invia comunque").
- **Staff:** tablet Android.

## 2. Dati e regole (backend, nuove migrazioni dopo la 0008)

### 2.1 Ruolo e turni
- `user_role` aggiunge `rider`; come lo staff, un rider richiede `location_id` (CHECK). `can_register_push_app('rider')` diventa vero per il ruolo rider.
- `rider_shifts(id, rider_id, location_id, started_at, ended_at null)`; un solo turno aperto per rider (indice univoco parziale). RPC `start_shift()` e `end_shift()`; non si chiude un turno con una consegna in corso (`delivery_in_progress`). Lo staff/admin può chiudere il turno di un rider (`close_shift(rider_id)`).

### 2.2 Consegne
- Nuove colonne su `orders`: `customer_name` (copiato dal profilo alla creazione, serve a elenco e report), `address_notes` (scala/piano/citofono, solo dopo l'accettazione), `dest_lat`/`dest_lng` (nulli; riempiti dall'app clienti con la scelta dell'indirizzo), `rider_id`, `rider_shift_id`, `rider_claimed_at`, `delivered_at`, `paid_with` (`cash`|`pos`|NULL), `near_notified_at`. `place_order` riceve `p_customer_name`/`p_address_notes`/`p_dest_lat`/`p_dest_lng` (con default) sostituendo la firma vecchia nella stessa migrazione.
- `available_deliveries()` (RPC, rider in turno): ordini `delivery` in stato `pronto`, senza rider, della sua sede: restituisce **solo** `id`, `customer_name`, via/civico/città (`address` senza note), `requested_time`/`promised_time`, `items_count`, `total`, `dest_lat/dest_lng`. I rider non hanno SELECT diretta sugli ordini non assegnati.
- `claim_delivery(order_id)`: rider in turno, stessa sede, ordine `pronto` e libero; blocco di riga; imposta rider, turno, `rider_claimed_at`, stato `in_consegna` (stessi effetti collaterali del workflow: notifica al cliente "consegnato al rider"); errori `not_in_shift`, `already_claimed`, `forbidden`, `invalid_transition`. Il rider legge poi i dati completi solo dei **propri** ordini (RLS `rider_id = auth.uid()`).
- `release_delivery(order_id)`: il rider (propria consegna) o lo staff; solo se `in_consegna` non consegnata: torna `pronto`, rider azzerato, traccia in `rider_events` (audit: claim/release/complete con orari e autore).
- `complete_delivery(order_id, paid_with)`: solo il rider assegnato; `paid_with` obbligatorio; stato `completato` (accredito punti e notifiche come oggi), `delivered_at`, cancella la posizione. Lo staff che completa una consegna dal pannello può lasciare `paid_with` vuoto: nel report compare "non indicato".

### 2.3 Posizione in tempo reale
- `rider_locations(order_id pk → orders on delete cascade, rider_id, lat, lng, accuracy_m, heading, speed_mps, recorded_at)`: **una sola riga per ordine** (ultima posizione).
- RPC `push_location(order_id, lat, lng, accuracy_m, heading, speed_mps)`: solo il rider assegnato, ordine `in_consegna`, turno aperto, coordinate valide, limite di frequenza (≥ 3 s tra due aggiornamenti: i più rapidi si ignorano); upsert.
- SELECT consentita al **cliente di quell'ordine**, allo staff della sede e all'admin; realtime attivo su questa tabella (il cliente si abbona filtrando per `order_id`). Righe cancellate a consegna conclusa/rilasciata e da un lavoro di pulizia (> 6 ore).
- **"Il rider è vicino":** se l'ordine ha coordinate di destinazione, `push_location` calcola la distanza (haversine); sotto 300 m accoda **una sola volta** (`near_notified_at`) il messaggio `rider_near` al cliente.
- La posizione si invia **solo** durante una consegna e solo con il turno aperto; nessun tracciamento fuori consegna.

### 2.4 Report di fine turno
- RPC `shift_report(shift_id)` (il rider proprietario, lo staff della sede, l'admin): per ogni consegna `customer_name`, via, `rider_claimed_at`, `delivered_at`, durata, totale, `paid_with`; riepilogo: numero consegne, durata media, **totale contanti**, **totale POS**, **non indicato**. Esportazione CSV dal pannello.

### 2.5 Promozioni
- `campaigns(id, kind 'promotion'|'info', title, body, image_url, deep_link, segment jsonb, scheduled_at, status 'draft'|'scheduled'|'sending'|'sent'|'cancelled', created_by, sent_at, recipients_count, limit_overridden bool)`; segmenti: `{type:'all'}` e `{type:'consented'}` con `location_id` opzionale; il formato accetta nuovi tipi senza migrazioni.
- RPC solo admin: `preview_campaign(campaign)` → destinatari e **quanti hanno già ricevuto una promozione nelle ultime 24 ore**; `send_campaign(campaign, force boolean)`: se ci sono destinatari oltre la soglia e `force` è falso → errore `frequency_limit_exceeded` con i conteggi (soglia **non bloccante**: con `force` procede e registra `limit_overridden`). L'invio accoda righe nella coda esistente a lotti (nessuna transazione enorme), una per cliente con token `app='customer'`: promozione → solo `marketing_consent`; informativo → tutti i token clienti.
- Tabella `consent_log` (cliente, tipo, valore, testo/versione dell'informativa, data): ogni concessione/ritiro del consenso marketing viene registrato (GDPR).
- Immagini: bucket pubblico `promo-images` in Supabase Storage, caricamento solo admin; si accettano solo URL del proprio bucket. Collegamenti diretti: `hamburgeria://promo/<id>`, `…/news/<id>`, `…/product/<id>`, `…/menu?location=<id>` (elenco chiuso, validato).
- Nuovi tipi nella funzione di invio: `campaign_promotion`, `campaign_info` (canale Android `promotions`), `rider_near` (canale `orders`), `rider_assignment`/`delivery_available` per i rider (canale `deliveries`). Nessun dato personale nei testi.

## 3. Pannello di gestione (nuove pagine, app Android dei tablet e web)
- **Promozioni:** composizione (titolo, testo, immagine, collegamento, segmento, sede, invio subito o programmato), **anteprima** e **conteggio destinatari**, avviso sul limite con "Invia comunque", storico invii.
- **Rider e report:** turni aperti/chiusi, consegne per rider, report di turno con nome cliente, incassi contanti/POS, esportazione CSV; **mappa delle consegne in corso** (OpenStreetMap); sblocco di una consegna rimasta ferma (`release_delivery`).

## 4. App clienti (Flutter, Android + iOS) — Fase 2
Splash e home (menu per sede, invito a registrarsi, fedeltà, novità, notifiche), registrazione, carrello e ordine (con scelta orario), indirizzo con coordinate, fedeltà, **tracciamento con mappa** (OpenStreetMap, `flutter_map`) e stato ("accettato, in lavorazione" → "consegnato al rider per la consegna" → completato), centro notifiche e gestione del consenso marketing, cancellazione account con anonimizzazione degli ordini. Canali Android `orders` e `promotions`.

## 5. App rider (Flutter, Android) — Fase 3
Accesso (account creato dallo staff/admin), inizio/fine turno, elenco consegne libere (nome e via, ordinabile e con distanza dal rider), accettazione, scheda consegna (dati completi, collegamento a Google Maps `https://www.google.com/maps/dir/?api=1&destination=<lat,lng oppure indirizzo>&travelmode=driving`, **"Chiama il cliente"** con `tel:`), invio posizione in primo piano e **in background** (servizio in primo piano con notifica fissa, permesso di posizione "sempre"), chiusura con **contanti/POS**, report del turno. Informativa privacy e consenso del rider alla posizione al primo accesso.

## 6. Cose da decidere/verificare (non ancora risolte)
1. **Fornitore delle mappe:** il server pubblico di OpenStreetMap non è per app commerciali; serve un fornitore con piano gratuito (es. MapTiler, Stadia) o tessere proprie. Costo da verificare prima del lancio.
2. **Indirizzi con coordinate:** come l'app clienti ottiene `dest_lat/dest_lng` (ricerca indirizzo con un servizio di geocodifica: scegliere fornitore e costi). Senza coordinate non c'è "rider vicino", ma la mappa del cliente mostra comunque il rider.
3. **iOS per i rider?** Si parte con Android (come per lo staff); iOS solo se serve.
4. **Informativa privacy** per clienti e rider (testo legale) e registro dei consensi: da far rivedere a un professionista.
5. **Consegne senza coordinate** (indirizzo solo testuale): il collegamento a Google Maps usa l'indirizzo.

## 7. Ordine di costruzione e verifica
1. **Prima la prova su ambienti veri** della Fase 1 (Supabase + Firebase + un tablet): vedi `docs/PROVA-SU-AMBIENTI-VERI.md`.
2. **Fase 1b:** backend rider/posizione/report (migrazioni + test), backend promozioni (+ funzione di invio e canali), pagine del pannello. Stesso metodo di prima: test per primi, revisione indipendente di ogni pezzo, revisione finale.
3. **Fase 2:** app clienti. 4. **Fase 3:** app rider. 5. **Fase 4:** prova sul campo e pubblicazione negli store.
