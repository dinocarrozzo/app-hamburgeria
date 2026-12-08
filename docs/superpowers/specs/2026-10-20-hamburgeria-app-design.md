# App Hamburgeria — Design

Data: 2026-10-20

## 1. Obiettivo

App mobile per un'hamburgeria con due sedi, **Lecce** e **Lequile**, con backend e pannello web di gestione.

Dopo la splash screen la home permette di:
- consultare il menu, diviso per sede;
- essere invogliati a registrarsi per ordinare in delivery e asporto;
- iscriversi al programma fedeltà;
- scoprire le novità;
- attivare le notifiche push.

Successo della v1: i clienti di Lequile ordinano dall'app, lo staff riceve e gestisce gli ordini in tempo reale, e tutti i clienti possono registrarsi, accumulare punti e ricevere novità.

## 2. Perimetro v1

| | Lecce | Lequile |
|---|---|---|
| Consultazione menu | sì | sì |
| Ordini delivery e asporto | no | sì |
| Pagamento | – | alla consegna o al ritiro (contanti/POS) |
| Fedeltà, novità, notifiche | sì | sì |

- Ogni sede ha l'impostazione `orders_enabled`. Abilitare gli ordini a Lecce in futuro è un cambio di configurazione, non di codice.
- Il menu è gestito dal pannello, per sede. Non c'è integrazione con iPratico nella v1.

**Fuori dalla v1:** integrazione iPratico (la chiave API di Lequile è disponibile, ma non ne è nota la documentazione), ordini a Lecce, pagamento online, tessera a timbri con QR.

## 3. Architettura

Tre parti, un unico backend:

- **Backend: Supabase**, regione UE. Postgres con Row Level Security, autenticazione email/password, funzioni server, realtime.
- **App cliente: Flutter** (iOS e Android).
- **Pannello admin: Flutter web**, usato da staff e amministratore.

Servizi esterni:
- **Pushover**: avviso allo staff a ogni nuovo ordine.
- **Firebase Cloud Messaging**: notifiche push ai clienti.

Repository unico, con i modelli dati condivisi tra app e pannello.

## 4. Modello dati

**Sedi e menu**
- `locations`: nome, indirizzo, orari, `orders_enabled`, costo e zona di consegna.
- `categories`: Panini, Contorni, Bevande, ecc.
- `products`: nome, descrizione, foto, categoria, prezzo base, disponibile.
- `location_products`: prodotti presenti in ciascuna sede, con eventuale prezzo per sede.
- `option_groups` / `options`: **aggiunte a pagamento**. Il gruppo ha regole (scelta singola o multipla, obbligatoria o no, minimo e massimo), l'opzione ha un sovrapprezzo, eventualmente per sede.
- `product_ingredients`: ingredienti di un prodotto, con flag `removable`. Togliere un ingrediente è sempre gratuito.
- I contorni sono prodotti di una categoria; un panino può proporli come gruppo opzionale.

**Utenti**
- `profiles`: nome, telefono, email, indirizzi salvati; ruolo `customer`, `staff` (legato a una sede) o `admin`.

**Ordini**
- `orders`: sede, cliente, tipo (`delivery`/`pickup`), stato, totale, note libere, telefono, email e indirizzo di consegna copiati al momento dell'invio, più i campi orario descritti in 4.1.
- `order_items`: prodotto, quantità, prezzo al momento dell'ordine, aggiunte scelte con prezzo pagato, ingredienti tolti.
- Stati: `nuovo` → `accettato` → `in_preparazione` → `pronto` → `in_consegna` (solo delivery) → `completato`, oppure `annullato`.
- Il totale è sempre ricalcolato dal server sui prezzi del database.

**Fedeltà**
- `loyalty_rules`: modalità (`punti per euro` o `punti per panino`), valore, categorie a cui si applica. Modificabili dal pannello.
- `rewards`: nome, punti necessari, attivo.
- `loyalty_ledger`: registro dei movimenti (accredito, riscatto, rettifica, storno). Il saldo è la somma del registro.

**Novità e notifiche**
- `news`: titolo, testo, immagine, data, sede o tutte.
- `push_tokens`: dispositivi con consenso alle notifiche.

### 4.1 Orario di consegna/ritiro

Nel checkout il cliente sceglie tra:
- **Orario indicativo**: seleziona uno slot di consegna o ritiro.
- **Prima possibile**: nessun orario scelto.

Campi su `orders`: `time_mode` (`scheduled` | `asap`), `requested_time` (solo `scheduled`), `promised_time` (assegnato dallo staff).

Regole:
- **`asap`**: chi accetta l'ordine **deve** indicare `promised_time` (l'ora di completamento prevista). Senza orario l'ordine non può passare ad `accettato`.
- **`scheduled`**: l'accettazione conferma `requested_time`; lo staff può modificarlo, e in tal caso il cliente è avvisato.
- In entrambi i casi, all'accettazione il cliente riceve una **notifica push** con l'orario comunicato. Se lo staff cambia `promised_time` in seguito, parte una nuova notifica.
- Il server valida `requested_time`: dentro gli orari della sede e almeno un tempo minimo dall'invio (valore configurabile per sede).
- L'orario compare nel pannello e nell'avviso Pushover, con evidenza per gli ordini `asap` ancora senza orario.

## 5. Flussi

**Primo avvio e registrazione.** Splash, poi home con menu visibile senza login. Un banner invita a registrarsi (ordinare a Lequile, punti, novità). Registrazione con email, password, nome e telefono (obbligatorio). Dopo la registrazione l'app spiega e chiede il permesso per le notifiche, richiedibile anche dal profilo.

**Ordine a Lequile.**
1. Il cliente compone il carrello con prodotti, aggiunte e ingredienti da togliere.
2. Sceglie delivery o asporto e, per il delivery, l'indirizzo.
3. Sceglie orario indicativo o "prima possibile".
4. Controlla il riepilogo, con costo di consegna e totale da pagare alla consegna o al ritiro. Può applicare un premio.
5. Invia. Il server ricalcola il totale, controlla che la sede sia aperta, i prodotti disponibili e l'orario valido.
6. L'ordine è salvato come `nuovo`, parte l'avviso Pushover e compare nel pannello con un suono.
7. Lo staff accetta (indicando l'orario se `asap`) e aggiorna gli stati. Il cliente riceve le push.

**Fedeltà.** I punti sono accreditati quando l'ordine diventa `completato`, secondo le regole attive. Il riscatto di un premio aggiunge una riga a prezzo zero e scala i punti; se l'ordine è annullato i punti tornano al cliente.

Nel pannello e in Pushover un ordine appare così:
> 1× Bacon Burger — **SENZA** cipolla, salsa BBQ — **CON** uovo (+€1), bacon extra (+€1,50)

## 6. Gestione degli errori

- **Sede chiusa o ordini sospesi:** carrello bloccato con messaggio; lo staff può sospendere gli ordini con un interruttore.
- **Prodotto esaurito:** segnato non disponibile dal pannello; se è già nel carrello il server rifiuta l'ordine indicando il prodotto.
- **Nessuna rete:** menu consultabile da copia locale; l'ordine non parte e l'app lo dice chiaramente.
- **Ordine non visto:** se resta `nuovo` oltre un tempo configurabile (da definire), il backend rinvia l'avviso Pushover.
- **Doppio invio:** identificativo unico generato dall'app, idempotente lato server.
- **Pushover non risponde:** l'ordine è comunque salvato e visibile nel pannello; l'errore è registrato.

## 7. Sicurezza e privacy

- Row Level Security per ruolo: il cliente vede solo i propri dati, lo staff gli ordini della sua sede, l'admin tutto.
- Totali, punti e riscatti sono calcolati solo dal server.
- Chiavi (Pushover, FCM, in futuro iPratico) nelle variabili segrete del backend, mai nel codice o nell'app.
- GDPR: dati in UE, informativa privacy, consenso esplicito alle notifiche di marketing, cancellazione account dall'app (richiesta anche da Apple); gli ordini passati restano anonimizzati.
- Pannello: accesso solo a ruoli staff/admin, con verifica in due passaggi consigliata.

## 8. Test

- Backend: test automatici su calcolo totali con aggiunte e ingredienti, regole orario (`asap` senza orario non accettabile), accredito, riscatto, annullamento, idempotenza, regole di accesso per ruolo.
- App e pannello: test dei flussi principali (registrazione, ordine completo, accettazione con orario, cambio stato) e prova manuale su un dispositivo iOS e uno Android.
- Prima del lancio: una settimana di prova a Lequile con ordini reali insieme allo staff.

## 9. Fasi di consegna

Ogni fase ha la sua spec/piano/implementazione.

1. **Backend e pannello admin:** database, login, menu con varianti, ordini realtime, Pushover, regole fedeltà.
2. **App cliente:** splash, home, menu per sede, registrazione, carrello e ordine con scelta orario, fedeltà, novità, push.
3. **Rifinitura e pubblicazione:** prova sul campo, asset per gli store, pubblicazione su App Store e Google Play.
4. **Dopo la v1:** integrazione iPratico, ordini a Lecce, pagamento online.

## 10. Prerequisiti a carico del cliente

- Account sviluppatore Apple (circa 99 €/anno) e Google Play (25 € una tantum).
- Account Pushover con licenze per i dispositivi dello staff.
- Menu di entrambe le sedi con foto, prezzi, varianti e ingredienti.
- Logo, colori e testi dell'attività, informativa privacy e dati societari.

## 11. Punti aperti

- Tempo di attesa prima del rinvio dell'avviso per ordine non visto.
- Tempo minimo tra invio ordine e orario richiesto, per sede.
- Zone e costi di consegna di Lequile.
- Documentazione dell'API iPratico (rinviata alla fase 4).

## 12. Estensione richiesta il 2026-12-08: notifiche push, rider e gestione (DA PROGETTARE)

Requisiti espressi dal committente (parole sue, riassunte):
- **Notifiche push ai clienti:** ordine accettato (con l'orario comunicato), avanzamento dell'ordine, messaggi/avvisi dal fattorino, **promozioni e informazioni commerciali utili** (solo con consenso esplicito).
- **Gestione backend:** pannello per accettare gli ordini, **assegnare il rider** all'ordine, inviare le promozioni.
- **App per il fattorino (rider):** riceve l'assegnazione, **accetta l'ordine**, aggiorna lo stato della consegna e **condivide la posizione** con il negozio (rider/pannello) e con il cliente.

Decisioni prese dal committente:
- **App rider SEPARATA** dall'app cliente (stesso progetto Flutter, due applicazioni negli store): i clienti non vedono mai la parte da fattorino e la richiesta di posizione "sempre attiva" compare solo nell'app dei rider.

- **Assegnazione: il rider sceglie da un elenco** di consegne pronte e in attesa nella sua sede; chi accetta per primo la prende. All'accettazione l'ordine riceve l'**identificativo del rider** (serve ai report di fine turno e alla verifica del lavoro svolto).
- **Dopo l'accettazione** l'app rider mostra i dati completi della consegna, un **collegamento diretto a Google Maps** per avviare il percorso e il tasto **"chiama il cliente"** (per avvisare che sta arrivando o è vicino).
- **Cliente:** lo stato passa da "accettato, in lavorazione" a **"consegnato al rider per la consegna"** e da quel momento vede la **posizione del rider in tempo reale su mappa**, con **OpenStreetMap** (nessun costo per le mappe). La posizione viene condivisa solo durante la consegna e cancellata alla fine.
- **Promozioni dal pannello (v1 con segmenti):** messaggio con testo, **immagini** e **collegamenti diretti** alla promo (aprono la pagina giusta nell'app). Selezione del **segmento**, estendibile; i primi sono "tutti" e "chi ha dato il consenso". Tipo di messaggio a scelta: **promozione** (solo a chi ha il consenso, anche scegliendo "tutti") oppure **avviso informativo** (a tutti i clienti con notifiche attive, non per scopi commerciali). Invio immediato o programmato; limite di frequenza per cliente.

Questioni ancora aperte (da decidere prima di progettare):
1. ~~App rider separata o dentro l'app cliente~~ → decisa: separata.
2. ~~Chi assegna~~ → deciso: il rider sceglie da un elenco.
3. Informativa privacy e consenso del rider per la posizione (mappa e fornitore già decisi: OpenStreetMap).
4. ~~Promozioni~~ → decise (vedi sopra); resta da fissare il limite di frequenza e i segmenti oltre ai primi due.
6. **Turni del rider:** inizio/fine turno con report di fine turno (consigliato) oppure nessun turno, solo report per intervallo di date.
5. Rider dipendenti con il proprio telefono oppure dispositivi forniti; più rider per sede.

Ganci da prevedere nel backend (a basso costo ora, costosi dopo): ruolo `rider` legato a una sede, `orders.rider_id` nullable, tabella delle assegnazioni con esito (assegnato/accettato/rifiutato), tabella delle posizioni con scadenza breve (cancellate a consegna conclusa), invio push dal backend (FCM) alimentato dalla coda `notifications_outbox` già prevista, tabella delle campagne promozionali. Da decidere se inserirli già nella Fase 1 o in una migrazione successiva.

## 13. Modifica: Pushover eliminato (decisione del 2026-12-08)

Pushover non viene usato. L'**app di gestione** (stesso codice Flutter del pannello, anche come app nativa) riceve le notifiche di nuovo ordine e di ordine non visto direttamente tramite FCM e permette di accettare l'ordine. Dove le sezioni 3, 5, 6, 7 e 10 citano Pushover, leggere "notifica push all'app di gestione". Dettagli in `docs/superpowers/decisions.md` §9.
