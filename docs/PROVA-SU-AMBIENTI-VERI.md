# Come provare il sistema su ambienti veri (guida per il titolare)

Tutto quello che abbiamo costruito è stato verificato con test automatici, ma **mai su un Supabase,
un Firebase o un tablet veri**. Questa guida ti porta, passo dopo passo, a vedere arrivare un ordine
vero su un tablet Android. I nomi dei pulsanti dei siti possono cambiare un poco nel tempo: se qualcosa
non corrisponde, scrivimelo e ti guido.

Non ti serve sapere programmare. Ti serve un computer, un indirizzo email e (per l'ultima parte) un tablet Android.

## Passo 1 — Crea il progetto Supabase (gratuito)
1. Vai su supabase.com, crea un account (anche con Google) e premi **New project**.
2. Dai un nome (es. `hamburgeria`), scegli una password per il database (conservala in un posto sicuro) e come regione **un paese europeo** (es. Frankfurt).
3. Quando il progetto è pronto, in **Project Settings → API** copia: l'indirizzo del progetto (*Project URL*) e la chiave pubblica (*anon public*). **La chiave "service_role" non va mai data a nessuno né inserita nelle app.**

## Passo 2 — Crea il progetto Firebase (gratuito)
1. Vai su console.firebase.google.com, **Aggiungi progetto**, scegli un nome (es. `hamburgeria`). Google Analytics non serve.
2. Nel progetto: **Aggiungi app → Android**. Nome del pacchetto: `it.hamburgeria.staff`. Scarica il file `google-services.json`.
3. In **Impostazioni progetto → Account di servizio** genera una nuova chiave privata (un file `.json`). **È un segreto: non mandarmelo in chiaro e non pubblicarlo.**

## Passo 3 — Cosa mi serve da te
- L'indirizzo del progetto Supabase (*Project URL*) e la chiave *anon public* (queste due sono pubbliche, possono stare nelle app).
- Il file `google-services.json` (non è un segreto).
- **Non** mandarmi la password del database né il file dell'account di servizio: ti dico io come inserirli in modo sicuro nei punti giusti, oppure li inserisci tu seguendo il `README.md` (sezione "Guida alla pubblicazione").

## Passo 4 — Cosa faccio io (o facciamo insieme)
Seguo la guida del `README.md`: creo le tabelle sul tuo Supabase, carico i dati di esempio (Lecce e Lequile), pubblico la funzione che manda le notifiche, creo gli utenti staff e admin e costruisco l'app per il tablet con le tue chiavi pubbliche.
Se mi dai il permesso di accedere al tuo progetto Supabase (tramite un modo sicuro che ti indicherò), posso farlo io; altrimenti ti preparo i comandi da copiare.

## Passo 5 — Provare su un tablet Android
1. Installa l'app (file `.apk`) sul tablet: in **Impostazioni → Sicurezza** consenti l'installazione da "origini sconosciute" per il programma che usi per aprire il file.
2. Imposta il fuso orario **Europe/Rome** e togli l'app dall'ottimizzazione della batteria.
3. Accedi con l'utente staff di Lequile, concedi il permesso per le notifiche, premi "Attiva audio".
4. Facciamo un ordine di prova e controlliamo insieme la lista in `README.md` ("Lista dei controlli sul tablet"): arriva la notifica con suono forte? Toccandola si apre l'ordine? L'accettazione con orario funziona? Il suono continua finché c'è un ordine nuovo?

## Costi indicativi
Supabase e Firebase hanno piani gratuiti sufficienti per partire. Oltre certe soglie si paga (lo vediamo quando serve). Apple (App Store) e Google Play per le app clienti si pagano a parte, e servono solo più avanti.
