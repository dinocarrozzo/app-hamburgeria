# Hamburgeria

App per una hamburgeria con più sedi (Lecce, Lequile). Fase 1: backend Supabase
(menu, ordini, fedeltà, avvisi Pushover) e pannello web Flutter per staff e admin.

## Struttura

```
supabase/
  config.toml        # configurazione Supabase (CLI 2.x)
  migrations/        # schema SQL, RLS e funzioni
  tests/             # test pgTAP (support/bootstrap.sql = stub solo per i test)
  functions/         # Edge Functions (Deno)
apps/admin/          # pannello Flutter web
scripts/             # setup-env.sh, test-db.sh, lib/pg-local.sh
docs/superpowers/    # specifiche, piano e decisioni (decisions.md è vincolante)
```

## Comandi

```
bash scripts/setup-env.sh          # installa Postgres 16, pgTAP, deno, supabase CLI, Flutter (idempotente)
bash scripts/test-db.sh            # test pgTAP su Postgres locale (opzionale: file specifici)
deno test supabase/functions       # test delle Edge Functions
cd apps/admin && flutter test      # test del pannello
```

Flutter vive in `/opt/flutter`: `export PATH="$PATH:/opt/flutter/bin"` (o riaprire la shell di login).

## Test del database in locale

Senza Docker non esistono `supabase start` né `supabase test db`. `scripts/test-db.sh`
avvia (o riusa) un cluster **Postgres 16** locale fuori dal repository
(`/var/lib/hamburgeria-pgdata`, porta 54329, solo socket Unix; variabili
`HAMBURGERIA_PGDATA`, `HAMBURGERIA_PGPORT`, `PGBIN`), ricrea il database
`hamburgeria_test`, applica `supabase/tests/support/bootstrap.sql` (ruoli e schema
`auth` simulati), tutte le migrazioni e poi ogni file in `supabase/tests/`. Il cluster
resta in esecuzione tra un'esecuzione e l'altra. Non lanciare due script che usano il
cluster contemporaneamente. La verifica sul vero Supabase avviene al deploy.

## Segreti

Mai nel repository (solo come secrets di Supabase o variabili d'ambiente):
`PUSHOVER_TOKEN`, `PUSHOVER_USER`, `WEBHOOK_SECRET`.
