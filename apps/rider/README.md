# Mister D Rider (`apps/rider`)

App Android per i rider (package `it.hamburgeria.rider`). Nessuna registrazione, nessuna mappa.

- **Blocco B (fatto):** accesso con email e password (primo accesso con codice di 6 cifre), solo ruolo `rider`, notifiche push e allarme «nuova consegna».
- **Blocco C (fatto):** turno (apri e chiudi), consegne libere, presa in due passi, «Rilascia», le mie consegne (in corso e concluse), dettaglio con «Chiama il cliente» e «Apri in Google Maps».
- **Blocco D (da fare):** «Consegnata» (contanti o POS) e condivisione della posizione durante la consegna. **Blocchi E e F:** report di fine turno, profilo, informativa, build e guida.

Guida completa (creare un rider, Firebase, build e firma, requisiti dell'allarme): **README principale, sezione 9g**. Decisioni: `docs/superpowers/decisions.md` §32 (scheletro) e §33 (turni e consegne).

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
