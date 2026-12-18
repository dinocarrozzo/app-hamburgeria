# App clienti «Mister D BigBurgers»

App Flutter per i clienti (Android e iOS; web solo per sviluppo e test). Come eseguirla e
costruirla: README principale, sezione **«App clienti»**. Piano:
`docs/superpowers/plans/2026-12-18-fase2-app-clienti.md`; scelte: `docs/superpowers/decisions.md` §22 (Blocco B), §23 (Blocco C) e §24 (Blocco D: carrello, cassa, ordini).

```bash
flutter test
flutter run -d chrome --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
```
