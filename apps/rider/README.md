# Mister D Rider (`apps/rider`)

App Android per i rider (package `it.hamburgeria.rider`). Scheletro del Blocco B della Fase 3: accesso con email e password (primo accesso con codice di 6 cifre), solo ruolo `rider`, notifiche push e allarme «nuova consegna». Nessuna registrazione, nessuna mappa.

Guida completa (creare un rider, Firebase, build e firma, requisiti dell'allarme): **README principale, sezione 9g**. Decisioni: `docs/superpowers/decisions.md` §32.

```bash
flutter pub get
flutter analyze && flutter test
flutter build apk --debug --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
```

Il suono dell'allarme si rigenera con `python3 scripts/gen-delivery-alarm.py` (e `--inapp` per quello dell'app aperta): il test di coerenza verifica che i file committati siano quelli prodotti dallo script.
