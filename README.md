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

Il pannello (`apps/admin`) usa l'ora locale del dispositivo per orari ed etichette degli ordini: i tablet dello staff devono avere il fuso `Europe/Rome`. I test girano in qualunque fuso (verificati anche con `TZ=Europe/Rome` e `TZ=America/New_York`).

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
`FIREBASE_SERVICE_ACCOUNT`, `WEBHOOK_SECRET` (Pushover non si usa più, vedi decisions.md §9).

## Notifiche push (FCM)

La Edge Function `send-push` svuota `notifications_outbox` e invia con FCM HTTP v1 (testi in
`supabase/functions/_shared/push_templates.ts`). Il database la sveglia (trigger sull'inserimento e
job `push-outbox-drain`) con l'header `x-webhook-secret`; non usa JWT (`verify_jwt = false`).

Secrets della funzione (mai nel repository):

```
supabase secrets set FIREBASE_SERVICE_ACCOUNT="$(cat service-account.json)"   # JSON scaricato da Firebase
supabase secrets set WEBHOOK_SECRET="<stringa-casuale-lunga>"
```

`SUPABASE_URL` e `SUPABASE_SERVICE_ROLE_KEY` sono già forniti da Supabase. Deploy:
`supabase functions deploy send-push --no-verify-jwt`.

Impostazioni del database (stesso valore di `WEBHOOK_SECRET`), poi `select public.schedule_push_jobs();`:

```
alter database postgres set "app.settings.functions_url" = 'https://<ref>.supabase.co/functions/v1';
alter database postgres set "app.settings.webhook_secret" = '<stringa-casuale-lunga>';
alter database postgres set "app.settings.unseen_reminder_minutes" = '5';   -- opzionale (default 5)
```

La guida completa al deploy arriva con il Task 13.
