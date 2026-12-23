#!/usr/bin/env bash
# Scenario end-to-end sul solo database (Postgres 16 locale, niente Docker): schema + seed +
# vere RPC, impersonando gli utenti come fa PostgREST (set role + request.jwt.claim.sub).
# Ogni asserzione confronta con un valore atteso indipendente (calcolato a mano) e il
# processo esce con codice != 0 al primo (o a qualunque) mancato riscontro.
# Uso: bash scripts/e2e-sql.sh   (non eseguirlo insieme a test-db.sh: stesso cluster)
# NON verifica: Supabase reale, pg_cron/pg_net, Edge Function, FCM (vedi README: checklist staging).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/pg-local.sh
source "$ROOT/scripts/lib/pg-local.sh"
DB=hamburgeria_e2e

# --------------------------------------------------------------------------------------------
# Costanti: gli stessi UUID di supabase/seed.sql (scritti qui di nuovo apposta: il test non deve
# leggere i valori dal database che sta verificando) e gli utenti di prova.
# --------------------------------------------------------------------------------------------
LECCE=10000000-0000-4000-8000-000000000001
LEQUILE=10000000-0000-4000-8000-000000000002
P_CLASSIC=30000000-0000-4000-8000-000000000001   # 8.00
P_FRIES=30000000-0000-4000-8000-000000000003     # 3.00
P_COLA=30000000-0000-4000-8000-000000000004      # 2.50
O_BACON=50000000-0000-4000-8000-000000000001     # +1.50
O_UOVO=50000000-0000-4000-8000-000000000002      # +1.00
I_CIPOLLA=60000000-0000-4000-8000-000000000004
I_PANE=60000000-0000-4000-8000-000000000001      # non rimovibile
REWARD=80000000-0000-4000-8000-000000000001      # 100 punti
CAT_SIDES=20000000-0000-4000-8000-000000000002

CUST=e2e00000-0000-4000-8000-0000000000c1
CUST2=e2e00000-0000-4000-8000-0000000000c2
STAFF_LEQ=e2e00000-0000-4000-8000-0000000000e1
STAFF_LEC=e2e00000-0000-4000-8000-0000000000e2
ADMIN=e2e00000-0000-4000-8000-0000000000ad

ALWAYS_OPEN='{"mon":[["00:00","24:00"]],"tue":[["00:00","24:00"]],"wed":[["00:00","24:00"]],"thu":[["00:00","24:00"]],"fri":[["00:00","24:00"]],"sat":[["00:00","24:00"]],"sun":[["00:00","24:00"]]}'

PASS=0; FAIL=0
OUT=""; ERR=""; RC=0

# --------------------------------------------------------------------------------------------
# Helper
# --------------------------------------------------------------------------------------------
# sq <sql>            : come superutente (fixture e verifiche); imposta OUT/ERR/RC
# aq <ruolo> <uid> <sql> : come PostgREST: set role <ruolo> + sub del JWT (uid vuoto = nessun utente)
_run() { # _run <preludio> <sql>
  local errf; errf="$(mktemp)"
  OUT="$(printf '%s\n%s\n' "$1" "$2" | pgsql -d "$DB" -A -t -v ON_ERROR_STOP=1 -v VERBOSITY=verbose -f - 2>"$errf")"
  RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
sq() { _run "" "$1"; }
aq() {
  local role=$1 uid=$2 sql=$3 pre
  pre="set role $role;"
  [ -n "$uid" ] && pre="$pre set request.jwt.claim.sub = '$uid';"
  [ "$role" = service_role ] && pre="$pre set request.jwt.claim.role = 'service_role';"
  _run "$pre" "$sql"
}
# Registro completo dell'esecuzione: se qualcosa fallisce viene salvato (con l'output delle sessioni
# in background) in ${E2E_LOG_DIR:-${TMPDIR:-/tmp}}/e2e-fail-<data-ora>.log e il percorso è stampato.
E2E_LOG="$(mktemp)"
pass() { PASS=$((PASS+1)); printf 'PASS  %s\n' "$1" | tee -a "$E2E_LOG"; }
fail() { FAIL=$((FAIL+1)); { printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '      %s\n' "$2"; } | tee -a "$E2E_LOG"; }

# eq <nome> <atteso> <effettivo>
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "atteso: [$2]  effettivo: [$3]"; fi; }
# eq_out <nome> <atteso>: confronta l'ultimo OUT e richiede RC=0
eq_out() { if [ "$RC" -ne 0 ]; then fail "$1" "errore SQL: $ERR"; else eq "$1" "$2" "$OUT"; fi; }
# ok_rc <nome>: l'ultima chiamata non deve dare errore
ok_rc() { if [ "$RC" -eq 0 ]; then pass "$1"; else fail "$1" "errore inatteso: $ERR"; fi; }
# err <nome> <SQLSTATE> <messaggio>: l'ultima chiamata deve fallire esattamente così
err() {
  if [ "$RC" -ne 0 ] && printf '%s' "$ERR" | grep -Eq "ERROR:  $2: $3(\$|[^a-z_])"; then pass "$1"
  else fail "$1" "atteso errore $2 $3; RC=$RC; stderr: $ERR"; fi
}
# Ordina gli UUID passati come fa Postgres per il tipo uuid (byte a byte, esadecimale minuscolo).
sorted_csv() { printf '%s\n' "$@" | LC_ALL=C sort | paste -sd, -; }

# --------------------------------------------------------------------------------------------
# 0. Database nuovo: bootstrap + migrazioni + seed (due volte)
# --------------------------------------------------------------------------------------------
pg_start || exit 2
pg_fresh_db "$DB" || exit 2
pg_apply "$DB" "$ROOT/supabase/tests/support/bootstrap.sql"
for m in "$ROOT"/supabase/migrations/*.sql; do pg_apply "$DB" "$m"; done

SNAP="select (select count(*) from public.locations) || '/' || (select count(*) from public.categories) || '/' ||
  (select count(*) from public.products) || '/' || (select count(*) from public.location_products) || '/' ||
  (select count(*) from public.option_groups) || '/' || (select count(*) from public.options) || '/' ||
  (select count(*) from public.product_ingredients) || '/' || (select count(*) from public.loyalty_rules) || '/' ||
  (select count(*) from public.rewards) || '/' ||
  (select md5(coalesce(string_agg(l.opening_hours::text || l.delivery_fee::text || l.name, '|' order by l.id), '')) from public.locations l)"

pgsql -d "$DB" -v ON_ERROR_STOP=1 -f "$ROOT/supabase/seed.sql" >/dev/null 2>&1; rc1=$?
sq "$SNAP"; SNAP1="$OUT"
pgsql -d "$DB" -v ON_ERROR_STOP=1 -f "$ROOT/supabase/seed.sql" >/dev/null 2>&1; rc2=$?
sq "$SNAP"; SNAP2="$OUT"
eq "seed: prima applicazione senza errori" 0 "$rc1"
eq "seed: seconda applicazione senza errori" 0 "$rc2"
eq "seed: idempotente (conteggi e hash identici dopo due applicazioni)" "$SNAP1" "$SNAP2"
# sedi/categorie/prodotti/location_products/gruppi/opzioni/ingredienti/regole/premi = 2/3/4/8/2/6/10/1/1
eq "seed: conteggi attesi" "2/3/4/8/2/6/10/1/1" "${SNAP2%/*}"
sq "select count(*) from auth.users"; eq_out "seed: non inserisce utenti" 0
sq "select count(*) from public.profiles"; eq_out "seed: non inserisce profili" 0

# contenuto del seed (valori attesi scritti a mano dalle decisioni §4)
sq "select orders_enabled::text || orders_supported::text || delivery_fee::text || (opening_hours->'mon')::text from public.locations where name='Lecce'"
eq_out "seed: Lecce non prende ordini, consegna 0, lunedì chiuso" "falsefalse0.00[]"
sq "select orders_enabled::text || orders_supported::text || delivery_fee::text || min_lead_minutes::text from public.locations where name='Lequile'"
eq_out "seed: Lequile aperta agli ordini, consegna 2.00, preavviso 30" "truetrue2.0030"
sq "select (opening_hours = '{\"mon\":[],\"tue\":[[\"12:00\",\"15:00\"],[\"19:00\",\"23:30\"]],\"wed\":[[\"12:00\",\"15:00\"],[\"19:00\",\"23:30\"]],\"thu\":[[\"12:00\",\"15:00\"],[\"19:00\",\"23:30\"]],\"fri\":[[\"12:00\",\"15:00\"],[\"19:00\",\"23:30\"]],\"sat\":[[\"12:00\",\"15:00\"],[\"19:00\",\"23:30\"]],\"sun\":[[\"12:00\",\"15:00\"],[\"19:00\",\"23:30\"]]}'::jsonb)::text from public.locations where name='Lequile'"
eq_out "seed: orari Lequile (mar-dom 12-15 e 19-23:30, lunedì chiuso)" true
sq "select string_agg(name, ',' order by sort_order) from public.categories"
eq_out "seed: categorie" "Panini,Contorni,Bevande"
sq "select count(*) from public.option_groups g join public.products p on p.id=g.product_id join public.categories c on c.id=p.category_id where c.name='Panini' and g.name='Extra' and g.max_select=3"
eq_out "seed: due panini con gruppo Extra (max 3)" 2
sq "select string_agg(o.name || '=' || o.extra_price, ',' order by o.extra_price, o.name) from public.options o where o.group_id='40000000-0000-4000-8000-000000000001'"
eq_out "seed: Extra = bacon 1.50, uovo 1.00, doppio hamburger 3.00" "uovo=1.00,bacon=1.50,doppio hamburger=3.00"
sq "select string_agg(name, ',' order by name) from public.product_ingredients where removable and product_id='$P_CLASSIC'"
eq_out "seed: ingredienti rimovibili del Classic" "cipolla,insalata,salsa BBQ"
sq "select string_agg(name, ',' order by name) from public.product_ingredients where not removable and product_id='$P_CLASSIC'"
eq_out "seed: ingredienti fissi del Classic" "carne,pane"
sq "select mode || points_per_unit::text || active::text from public.loyalty_rules"
eq_out "seed: regola per_euro 1 punto/euro attiva" "per_euro1true"
sq "select name || points_cost::text from public.rewards"
eq_out "seed: premio Bibita in omaggio 100 punti" "Bibita in omaggio100"

# --------------------------------------------------------------------------------------------
# FIXTURE (superutente, etichettate): utenti nello stub auth.users, ruoli e sede su profiles
# (in produzione lo fa il service role, vedi README), Lequile aperta 24/7 così lo scenario non
# dipende dall'orologio.
# --------------------------------------------------------------------------------------------
sq "
insert into auth.users (id, email, raw_user_meta_data) values
  ('$CUST',      'cliente@e2e.invalid',  '{\"full_name\":\"Cliente Uno\"}'),
  ('$CUST2',     'cliente2@e2e.invalid', '{\"full_name\":\"Cliente Due\"}'),
  ('$STAFF_LEQ', 'staff-lequile@e2e.invalid', '{}'),
  ('$STAFF_LEC', 'staff-lecce@e2e.invalid',   '{}'),
  ('$ADMIN',     'admin@e2e.invalid',    '{}');
update public.profiles set role='staff', location_id='$LEQUILE' where id='$STAFF_LEQ';
update public.profiles set role='staff', location_id='$LECCE'   where id='$STAFF_LEC';
update public.profiles set role='admin' where id='$ADMIN';
-- FIXTURE: Lequile aperta 24/7 (gli orari reali del seed sono già stati verificati sopra)
update public.locations set opening_hours = '$ALWAYS_OPEN'::jsonb where id='$LEQUILE';"
ok_rc "fixture: utenti, ruoli e orari di prova creati"
sq "select string_agg(role::text || coalesce(location_id::text, '-'), ',' order by id) from public.profiles"
eq_out "fixture: profili creati da handle_new_user con i ruoli attesi" "admin-,customer-,customer-,staff$LEQUILE,staff$LECCE"

# --------------------------------------------------------------------------------------------
# (a) token push dello staff
# --------------------------------------------------------------------------------------------
TOK_LEQ=e2e-fcm-token-tablet-lequile
TOK_LEC=e2e-fcm-token-tablet-lecce
TOK_ADM=e2e-fcm-token-admin
aq authenticated "$STAFF_LEQ" "select public.register_push_token('$TOK_LEQ','android','staff');"; ok_rc "(a) staff Lequile registra il token del tablet"
aq authenticated "$STAFF_LEC" "select public.register_push_token('$TOK_LEC','android','staff');"; ok_rc "(a) staff Lecce registra il suo token"
aq authenticated "$ADMIN"     "select public.register_push_token('$TOK_ADM','android','staff');"; ok_rc "(a) admin registra il token staff"
aq authenticated "$CUST"      "select public.register_push_token('e2e-fcm-token-cliente','android','staff');"
err "(a) un cliente non può registrare un token staff" P0001 forbidden
aq authenticated "$CUST"      "select public.register_push_token('e2e-fcm-token-cliente','android','customer');"; ok_rc "(a) il cliente registra un token customer"
sq "select count(*) from public.push_tokens where app='staff'"; eq_out "(a) esattamente 3 token staff (il tentativo del cliente non ha scritto nulla)" 3
sq "select count(*) from public.push_tokens where token='e2e-fcm-token-cliente' and app='customer' and user_id='$CUST'"; eq_out "(a) token customer del cliente salvato" 1

# --------------------------------------------------------------------------------------------
# (b) ordine asap in consegna a Lequile con aggiunte, ingrediente tolto, nota
#   2 x Classic Burger (8.00 + bacon 1.50 + uovo 1.00) = 2 x 10.50 = 21.00
#   1 x Patatine fritte 3.00 + 1 x Coca-Cola 2.50           -> subtotale 26.50
#   consegna Lequile 2.00                                    -> totale 28.50
# --------------------------------------------------------------------------------------------
K1=e2e00000-0000-4000-8000-000000000a01
ITEMS_B="[{\"product_id\":\"$P_CLASSIC\",\"quantity\":2,\"option_ids\":[\"$O_BACON\",\"$O_UOVO\"],\"removed_ingredient_ids\":[\"$I_CIPOLLA\"]},
          {\"product_id\":\"$P_FRIES\",\"quantity\":1},
          {\"product_id\":\"$P_COLA\",\"quantity\":1}]"
aq authenticated "$CUST" "select public.place_order('$K1','$LEQUILE','delivery','asap',null,'333 1234567',null,'Via Fittizia 1, Lequile','Citofono rotto','$ITEMS_B'::jsonb);"
ok_rc "(b) il cliente crea l'ordine asap in consegna"
O1="$OUT"
aq authenticated "$CUST" "select subtotal::text || '|' || delivery_fee::text || '|' || total::text || '|' || status::text || '|' || type::text || '|' || time_mode::text || '|' || coalesce(requested_time::text,'null') || '|' || coalesce(note,'') from public.orders where id='$O1'"
eq_out "(b) subtotale 26.50, consegna 2.00, totale 28.50, stato nuovo, asap senza orario richiesto, nota salvata" "26.50|2.00|28.50|nuovo|delivery|asap|null|Citofono rotto"
aq authenticated "$CUST" "select string_agg(product_name || 'x' || quantity || '@' || unit_price, ',' order by position) from public.order_items where order_id='$O1'"
eq_out "(b) righe con nome, quantità e prezzo del momento" "Classic Burgerx2@8.00,Patatine frittex1@3.00,Coca-Cola 33clx1@2.50"
aq authenticated "$CUST" "select (select string_agg(a->>'name', ',' order by a->>'name') from jsonb_array_elements(addons) a) || '|' || removed_ingredients::text from public.order_items where order_id='$O1' and position=1"
eq_out "(b) aggiunte e ingrediente tolto salvati sulla riga" 'bacon,uovo|["cipolla"]'
aq authenticated "$CUST"      "select count(*) from public.orders where id='$O1'"; eq_out "(b) visibile al cliente" 1
aq authenticated "$STAFF_LEQ" "select count(*) from public.orders where id='$O1'"; eq_out "(b) visibile allo staff Lequile" 1
aq authenticated "$STAFF_LEQ" "select count(*) from public.order_items where order_id='$O1'"; eq_out "(b) righe visibili allo staff Lequile" 3
aq authenticated "$STAFF_LEC" "select count(*) from public.orders where id='$O1'"; eq_out "(b) invisibile allo staff Lecce" 0
aq authenticated "$STAFF_LEC" "select count(*) from public.order_items where order_id='$O1'"; eq_out "(b) righe invisibili allo staff Lecce" 0
aq authenticated "$CUST2"     "select count(*) from public.orders where id='$O1'"; eq_out "(b) invisibile all'altro cliente" 0
aq authenticated "$ADMIN"     "select count(*) from public.orders where id='$O1'"; eq_out "(b) visibile all'admin" 1
aq authenticated "$CUST" "select public.place_order('$K1','$LEQUILE','delivery','asap',null,'333 1234567',null,'Via Fittizia 1, Lequile','Citofono rotto','$ITEMS_B'::jsonb);"
eq_out "(b) stessa chiave di idempotenza: restituisce lo stesso ordine" "$O1"
sq "select count(*) from public.orders"; eq_out "(b) nessun ordine duplicato dal retry" 1

# --------------------------------------------------------------------------------------------
# (c) coda notifiche: new_order per staff Lequile + admin; claim / finish
# --------------------------------------------------------------------------------------------
sq "select string_agg(user_id::text, ',' order by user_id) from public.notifications_outbox where kind='new_order' and payload->>'order_id'='$O1'"
eq_out "(c) new_order accodato esattamente per staff Lequile e admin (non Lecce, non il cliente)" "$(sorted_csv "$STAFF_LEQ" "$ADMIN")"
sq "select count(*) || '|' || count(*) filter (where app='staff') from public.notifications_outbox where kind='new_order' and payload->>'order_id'='$O1'"
eq_out "(c) 2 righe, tutte app staff" "2|2"
sq "select string_agg(k, ',' order by k collate \"C\") from (select distinct jsonb_object_keys(payload) k from public.notifications_outbox where kind='new_order') s"
eq_out "(c) chiavi del payload esatte" "items_count,location_id,location_name,order_id,requested_time,time_mode,total,type"
sq "select (payload->>'items_count') || '|' || (payload->>'location_name') || '|' || (payload->>'type') || '|' || (payload->>'time_mode') || '|' || ((payload->>'total')::numeric) from public.notifications_outbox where kind='new_order' limit 1"
eq_out "(c) valori del payload (3 righe, Lequile, delivery, asap, 28.50)" "3|Lequile|delivery|asap|28.50"
sq "select count(*) from public.notifications_outbox where (payload - 'order_id' - 'location_id' - 'promised_time' - 'requested_time')::text ~* '(333|Fittizia|Citofono|@|Cliente)'"
eq_out "(c) nessun dato personale nel payload (telefono, indirizzo, nota, email, nome)" 0
sq "select (last_alert_at is not null)::text from public.orders where id='$O1'"; eq_out "(c) last_alert_at impostato dall'accodamento" true

aq service_role "" "select count(*) || '|' || min(attempts) || '|' || max(attempts) from public.claim_outbox_batch(50);"
eq_out "(c) claim_outbox_batch (service_role) restituisce 3 righe (2 new_order + order_received del cliente, 0029) con attempts=1" "3|1|1"
sq "select id::text from public.notifications_outbox where kind='new_order' order by user_id limit 1"; N1="$OUT"
sq "select id::text from public.notifications_outbox where kind='new_order' order by user_id desc limit 1"; N2="$OUT"
aq service_role "" "select public.finish_outbox('$N1', 99, true);"
eq_out "(c) finish_outbox con gettone sbagliato restituisce false" f
sq "select (sent_at is null)::text from public.notifications_outbox where id='$N1'"; eq_out "(c) il gettone sbagliato non ha chiuso la riga" true
aq service_role "" "select public.finish_outbox('$N1', 1, true);"; eq_out "(c) finish_outbox con il gettone giusto restituisce true" t
aq service_role "" "select public.finish_outbox('$N2', 1, true);"; eq_out "(c) seconda riga chiusa" t
aq service_role "" "select public.finish_outbox('$N1', 1, true);"; eq_out "(c) una seconda chiusura con lo stesso gettone restituisce false" f
sq "select count(*) from public.notifications_outbox where kind='new_order' and sent_at is not null and locked_until is null"
eq_out "(c) entrambe le righe new_order risultano inviate" 2
aq service_role "" "select count(*) from public.claim_outbox_batch(50);"; eq_out "(c) niente più da prendere" 0
aq authenticated "$STAFF_LEQ" "select count(*) from public.claim_outbox_batch(50);"
err "(c) un client non può eseguire claim_outbox_batch" 42501 "permission denied for function claim_outbox_batch"

# --------------------------------------------------------------------------------------------
# (d) accettazione
# --------------------------------------------------------------------------------------------
aq authenticated "$STAFF_LEQ" "select public.accept_order('$O1');"
err "(d) accettare un ordine asap senza orario è rifiutato" P0001 promised_time_required
sq "select status::text from public.orders where id='$O1'"; eq_out "(d) l'ordine è ancora nuovo dopo il rifiuto" nuovo
aq authenticated "$STAFF_LEQ" "select public.accept_order('$O1', now() + interval '40 minutes');"; ok_rc "(d) accettazione con orario futuro"
sq "select string_agg(kind || ':' || app || ':' || user_id::text, ',' order by created_at, id) from public.notifications_outbox where user_id='$CUST' and payload->>'order_id'='$O1'"
eq_out "(d) per il cliente: order_received (alla creazione, 0029) poi esattamente una riga order_accepted (app customer)" "order_received:customer:$CUST,order_accepted:customer:$CUST"
sq "select status::text || '|' || (promised_time > now() + interval '30 minutes' and promised_time < now() + interval '50 minutes')::text from public.orders where id='$O1'"
eq_out "(d) stato accettato e orario promesso ~ +40 minuti" "accettato|true"
aq authenticated "$STAFF_LEC" "select public.accept_order('$O1', now() + interval '40 minutes');"
err "(d) lo staff di un'altra sede non può accettare" P0001 forbidden
aq authenticated "$CUST" "select public.accept_order('$O1', now() + interval '40 minutes');"
err "(d) il cliente non può chiamare accept_order" P0001 forbidden

# --------------------------------------------------------------------------------------------
# (e) percorso degli stati fino a completato e punti
# --------------------------------------------------------------------------------------------
for s in in_preparazione pronto in_consegna completato; do
  aq authenticated "$STAFF_LEQ" "select public.set_order_status('$O1', '$s');"; ok_rc "(e) stato $s"
done
sq "select status::text from public.orders where id='$O1'"; eq_out "(e) ordine completato" completato
sq "select count(*) from public.notifications_outbox where user_id='$CUST' and kind='order_status' and payload->>'order_id'='$O1'"
eq_out "(e) 4 notifiche order_status al cliente" 4
# punti: floor(subtotale 26.50 x 1) = 26 (consegna esclusa, aggiunte incluse)
aq authenticated "$CUST" "select public.loyalty_balance('$CUST');"; eq_out "(e) saldo punti = 26" 26
aq authenticated "$CUST2" "select public.loyalty_balance('$CUST');"; err "(e) un altro cliente non legge il saldo altrui" P0001 forbidden
aq authenticated "$STAFF_LEQ" "select public.set_order_status('$O1', 'in_preparazione');"
err "(e) da completato non si torna indietro" P0001 invalid_transition
aq authenticated "$STAFF_LEQ" "select public.set_order_status('$O1', 'annullato');"
err "(e) un ordine completato non è annullabile" P0001 invalid_transition
aq authenticated "$CUST" "select public.loyalty_balance('$CUST');"; eq_out "(e) saldo ancora 26" 26

# --------------------------------------------------------------------------------------------
# (f) riscatto del premio e annullo
# --------------------------------------------------------------------------------------------
# FIXTURE: 100 punti regalati al cliente da superutente (movimento senza ordine)
sq "insert into public.loyalty_ledger (user_id, order_id, delta, reason) values ('$CUST', null, 100, 'order_earn');"
ok_rc "(f) fixture: 100 punti accreditati al cliente"
aq authenticated "$CUST" "select public.loyalty_balance('$CUST');"; eq_out "(f) saldo 126 (26 guadagnati + 100 di fixture)" 126
K2=e2e00000-0000-4000-8000-000000000a02
ITEMS_F="[{\"product_id\":\"$P_COLA\",\"quantity\":1}]"
aq authenticated "$CUST" "select public.place_order('$K2','$LEQUILE','pickup','asap',null,'333 1234567',null,null,null,'$ITEMS_F'::jsonb,'$REWARD');"
ok_rc "(f) ordine in asporto con riscatto del premio"; O2="$OUT"
aq authenticated "$CUST" "select total::text || '|' || (select count(*) from public.order_items where order_id='$O2' and is_reward and unit_price=0 and product_name='Bibita in omaggio') from public.orders where id='$O2'"
eq_out "(f) totale 2.50 (il premio costa 0) con una riga premio" "2.50|1"
aq authenticated "$CUST" "select public.loyalty_balance('$CUST');"; eq_out "(f) saldo dopo il riscatto = 26" 26
aq authenticated "$STAFF_LEQ" "select public.cancel_order('$O2');"; ok_rc "(f) lo staff annulla l'ordine"
aq authenticated "$CUST" "select public.loyalty_balance('$CUST');"; eq_out "(f) punti rimborsati: saldo 126" 126
aq authenticated "$STAFF_LEQ" "select public.cancel_order('$O2');"; err "(f) secondo annullo respinto" P0001 invalid_transition
aq authenticated "$CUST" "select public.loyalty_balance('$CUST');"; eq_out "(f) il rimborso non si ripete: saldo 126" 126
sq "select string_agg(reason || ':' || delta, ',' order by delta) from public.loyalty_ledger where order_id='$O2'"
eq_out "(f) registro dell'ordine: un riscatto (-100) e un solo rimborso (+100)" "reward_redeem:-100,reward_refund:100"

# --------------------------------------------------------------------------------------------
# (g) sede non operativa
# --------------------------------------------------------------------------------------------
K3=e2e00000-0000-4000-8000-000000000a03
aq authenticated "$CUST" "select public.place_order('$K3','$LECCE','pickup','asap',null,'333 1234567',null,null,null,'[{\"product_id\":\"$P_COLA\",\"quantity\":1}]'::jsonb);"
err "(g) ordine a Lecce rifiutato" P0001 orders_disabled
aq authenticated "$STAFF_LEC" "select public.set_orders_enabled('$LECCE', true);"
err "(g) lo staff di Lecce non può abilitare gli ordini (sede non supportata)" P0001 orders_not_supported
aq authenticated "$ADMIN" "select public.set_orders_enabled('$LECCE', true);"
err "(g) nemmeno l'admin (orders_supported = false)" P0001 orders_not_supported
sq "select orders_enabled::text from public.locations where id='$LECCE'"; eq_out "(g) Lecce resta con gli ordini disattivati" false

# --------------------------------------------------------------------------------------------
# (h) sospensione e riattivazione da parte dello staff
# --------------------------------------------------------------------------------------------
aq authenticated "$STAFF_LEC" "select public.set_orders_enabled('$LEQUILE', false);"; err "(h) lo staff di un'altra sede non sospende Lequile" P0001 forbidden
aq authenticated "$STAFF_LEQ" "select public.set_orders_enabled('$LEQUILE', false);"; ok_rc "(h) lo staff Lequile sospende gli ordini"
K4=e2e00000-0000-4000-8000-000000000a04
aq authenticated "$CUST" "select public.place_order('$K4','$LEQUILE','pickup','asap',null,'333 1234567',null,null,null,'[{\"product_id\":\"$P_COLA\",\"quantity\":1}]'::jsonb);"
err "(h) con gli ordini sospesi place_order è rifiutato" P0001 orders_disabled
aq authenticated "$STAFF_LEQ" "select public.set_orders_enabled('$LEQUILE', true);"; ok_rc "(h) lo staff Lequile riattiva gli ordini"
sq "select orders_enabled::text from public.locations where id='$LEQUILE'"; eq_out "(h) Lequile di nuovo attiva" true

# --------------------------------------------------------------------------------------------
# (i) menu: save_product (admin) e set_product_availability (staff)
# --------------------------------------------------------------------------------------------
PRODUCT_JSON="{\"category_id\":\"$CAT_SIDES\",\"name\":\"Anelli di cipolla\",\"description\":\"Fritti\",\"base_price\":3.50,\"available\":true,\"groups\":[],\"ingredients\":[]}"
aq authenticated "$STAFF_LEQ" "select public.save_product('$PRODUCT_JSON'::jsonb);"; err "(i) lo staff non può salvare prodotti" P0001 forbidden
aq authenticated "$CUST" "select public.save_product('$PRODUCT_JSON'::jsonb);"; err "(i) il cliente non può salvare prodotti" P0001 forbidden
aq authenticated "$ADMIN" "select public.save_product('$PRODUCT_JSON'::jsonb);"; ok_rc "(i) l'admin crea il prodotto"; PNEW="$OUT"
aq anon "" "select name || '|' || base_price::text || '|' || category_id::text from public.products where id='$PNEW'"
eq_out "(i) il nuovo prodotto compare nel menu (lettura pubblica)" "Anelli di cipolla|3.50|$CAT_SIDES"
sq "select count(*) from public.products"; eq_out "(i) 5 prodotti in totale" 5

aq authenticated "$STAFF_LEC" "select public.set_product_availability('$LEQUILE', '$P_COLA', false);"; err "(i) staff Lecce non può toccare la disponibilità di Lequile" P0001 forbidden
aq authenticated "$STAFF_LEQ" "select public.set_product_availability('$LEQUILE', '$P_COLA', false);"; ok_rc "(i) lo staff Lequile segna la Coca-Cola esaurita"
K5=e2e00000-0000-4000-8000-000000000a05
aq authenticated "$CUST" "select public.place_order('$K5','$LEQUILE','pickup','asap',null,'333 1234567',null,null,null,'[{\"product_id\":\"$P_COLA\",\"quantity\":1}]'::jsonb);"
err "(i) prodotto esaurito: place_order rifiutato" P0001 product_unavailable
aq authenticated "$STAFF_LEQ" "select public.set_product_availability('$LEQUILE', '$P_COLA', true);"; ok_rc "(i) la Coca-Cola torna disponibile"
sq "select available::text from public.location_products where location_id='$LEQUILE' and product_id='$P_COLA'"; eq_out "(i) disponibilità ripristinata" true

# --------------------------------------------------------------------------------------------
# (j) rinvio degli ordini non visti
# --------------------------------------------------------------------------------------------
K6=e2e00000-0000-4000-8000-000000000a06
aq authenticated "$CUST2" "select public.place_order('$K6','$LEQUILE','pickup','asap',null,'333 7654321',null,null,null,'[{\"product_id\":\"$P_FRIES\",\"quantity\":1}]'::jsonb);"
ok_rc "(j) il secondo cliente crea un ordine asporto"; O3="$OUT"
aq service_role "" "select public.unseen_reminder_minutes();"; eq_out "(j) soglia predefinita dei rinvii = 5 minuti" 5
aq service_role "" "select public.enqueue_unseen_order_reminders(5);"; eq_out "(j) subito dopo l'avviso nessun rinvio" 0
# FIXTURE: l'ordine risale a 10 minuti fa e l'ultimo avviso pure
sq "update public.orders set created_at = now() - interval '10 minutes', last_alert_at = now() - interval '10 minutes' where id='$O3';"
ok_rc "(j) fixture: ordine invecchiato di 10 minuti"
aq service_role "" "select public.enqueue_unseen_order_reminders(5);"; eq_out "(j) un ordine non visto => 1 rinvio" 1
sq "select string_agg(user_id::text, ',' order by user_id) || '|' || count(*) || '|' || min(app) || '|' || min((payload->>'minutes_waiting')::int) from public.notifications_outbox where kind='order_unseen' and payload->>'order_id'='$O3'"
eq_out "(j) order_unseen per staff Lequile + admin, app staff, 10 minuti di attesa" "$(sorted_csv "$STAFF_LEQ" "$ADMIN")|2|staff|10"
aq service_role "" "select public.enqueue_unseen_order_reminders(5);"; eq_out "(j) seconda chiamata: 0 (last_alert_at aggiornato)" 0
sq "select count(*) from public.notifications_outbox where kind='order_unseen'"; eq_out "(j) nessuna riga duplicata" 2
aq authenticated "$STAFF_LEQ" "select public.enqueue_unseen_order_reminders(5);"
err "(j) un client non può eseguire enqueue_unseen_order_reminders" 42501 "permission denied for function enqueue_unseen_order_reminders"
# rinvii in SECONDI (0023, decisions §28): soglia predefinita 10 s, il job passa tolleranza 2
aq service_role "" "select public.unseen_reminder_seconds();"; eq_out "(j) soglia predefinita dei rinvii = 10 secondi" 10
sq "update public.orders set last_alert_at = now() - interval '7 seconds' where id='$O3';"; ok_rc "(j) fixture: ultimo avviso 7 s fa"
aq service_role "" "select public.enqueue_unseen_order_reminders_seconds(public.unseen_reminder_seconds(), 2);"; eq_out "(j) a 7 s (soglia 10 s, tolleranza 2) nessun rinvio" 0
sq "update public.orders set last_alert_at = now() - interval '9 seconds' where id='$O3';"; ok_rc "(j) fixture: ultimo avviso 9 s fa"
aq service_role "" "select public.enqueue_unseen_order_reminders_seconds(public.unseen_reminder_seconds(), 2);"; eq_out "(j) a 9 s il rinvio parte" 1
aq service_role "" "select public.enqueue_unseen_order_reminders_seconds(public.unseen_reminder_seconds(), 2);"; eq_out "(j) subito dopo nessun altro rinvio" 0
sq "select count(*) from public.notifications_outbox where kind='order_unseen' and payload->>'order_id'='$O3'"; eq_out "(j) 2 rinvii x 2 destinatari = 4 righe per l'ordine" 4
aq authenticated "$STAFF_LEQ" "select public.enqueue_unseen_order_reminders_seconds(10, 2);"
err "(j) un client non può eseguire enqueue_unseen_order_reminders_seconds" 42501 "permission denied for function enqueue_unseen_order_reminders_seconds"
aq authenticated "$CUST2" "select public.cancel_order('$O3');"; ok_rc "(j) il cliente annulla il proprio ordine nuovo"

# --------------------------------------------------------------------------------------------
# (k) i client non scrivono su ordini, registro punti e coda
# --------------------------------------------------------------------------------------------
aq authenticated "$CUST" "update public.orders set status='completato' where id='$O3';"
err "(k) il cliente non può fare UPDATE su orders" 42501 "permission denied for table orders"
aq authenticated "$STAFF_LEQ" "update public.orders set total=0 where id='$O1';"
err "(k) nemmeno lo staff può fare UPDATE su orders" 42501 "permission denied for table orders"
sq "select total::text from public.orders where id='$O1'"; eq_out "(k) il totale dell'ordine è intatto" 28.50
aq authenticated "$CUST" "insert into public.loyalty_ledger (user_id, delta, reason) values ('$CUST', 1000, 'order_earn');"
err "(k) il cliente non può inserire nel registro punti" 42501 "permission denied for table loyalty_ledger"
aq authenticated "$CUST" "insert into public.notifications_outbox (user_id, kind) values ('$CUST', 'order_status');"
err "(k) il cliente non può inserire nella coda notifiche" 42501 "permission denied for table notifications_outbox"
aq authenticated "$CUST" "select public.accept_order('$O3', now() + interval '1 hour');"
err "(k) il cliente non può accettare ordini" P0001 forbidden
aq authenticated "$CUST" "select public.loyalty_balance('$CUST');"; eq_out "(k) saldo ancora 126" 126

# --------------------------------------------------------------------------------------------
# (l) tablet condiviso: la proprietà del token passa a chi lo registra per ultimo
# --------------------------------------------------------------------------------------------
aq authenticated "$STAFF_LEC" "select public.register_push_token('$TOK_LEQ','android','staff');"; ok_rc "(l) lo staff Lecce registra lo stesso token del tablet"
sq "select user_id::text from public.push_tokens where token='$TOK_LEQ'"; eq_out "(l) il token è passato allo staff Lecce" "$STAFF_LEC"
sq "select count(*) from public.push_tokens where token='$TOK_LEQ'"; eq_out "(l) il token resta unico" 1
K7=e2e00000-0000-4000-8000-000000000a07
aq authenticated "$CUST2" "select public.place_order('$K7','$LEQUILE','pickup','asap',null,'333 7654321',null,null,null,'[{\"product_id\":\"$P_FRIES\",\"quantity\":1}]'::jsonb);"
ok_rc "(l) nuovo ordine a Lequile dopo lo spostamento"; O4="$OUT"
sq "select string_agg(user_id::text, ',' order by user_id) from public.notifications_outbox where kind='new_order' and payload->>'order_id'='$O4'"
eq_out "(l) ora il new_order va solo all'admin (lo staff Lequile non ha più token)" "$ADMIN"
aq authenticated "$STAFF_LEQ" "select public.register_push_token('$TOK_LEQ','android','staff');"; ok_rc "(l) lo staff Lequile riprende il tablet"
K8=e2e00000-0000-4000-8000-000000000a08
aq authenticated "$CUST2" "select public.place_order('$K8','$LEQUILE','pickup','asap',null,'333 7654321',null,null,null,'[{\"product_id\":\"$P_FRIES\",\"quantity\":1}]'::jsonb);"
ok_rc "(l) ancora un ordine a Lequile"; O5="$OUT"
sq "select string_agg(user_id::text, ',' order by user_id) from public.notifications_outbox where kind='new_order' and payload->>'order_id'='$O5'"
eq_out "(l) i destinatari tornano staff Lequile + admin" "$(sorted_csv "$STAFF_LEQ" "$ADMIN")"
aq authenticated "$CUST" "select public.register_push_token('$TOK_LEQ','android','customer');"
err "(l) un cliente non può impossessarsi del token del tablet registrandolo come customer" P0001 forbidden
sq "select user_id::text from public.push_tokens where token='$TOK_LEQ'"; eq_out "(l) il token è ancora dello staff Lequile" "$STAFF_LEQ"

# --------------------------------------------------------------------------------------------
# (m) rider: turni, elenco con dati minimi, corse reali fra sessioni su claim_delivery,
#     consegna con pagamento, rilascio, turno vs presa in carico
# --------------------------------------------------------------------------------------------
RIDER1=e2e00000-0000-4000-8000-0000000000b1
RIDER2=e2e00000-0000-4000-8000-0000000000b2
TMPD="$(mktemp -d)"
# bgq <nome> <uid> <sql>: sessione in background come authenticated (application_name = <nome>);
# scrive $TMPD/<nome>.out/.err/.rc. bgwait <nome...>: attende e carica OUT/ERR/RC dell'ultima.
declare -A BGPID
bgq() {
  local name=$1 uid=$2 sql=$3
  ( printf "set application_name = '%s';\nset role authenticated;\nset request.jwt.claim.sub = '%s';\n%s\n" "$name" "$uid" "$sql" \
      | pgsql -d "$DB" -A -t -v ON_ERROR_STOP=1 -v VERBOSITY=verbose -f - >"$TMPD/$name.out" 2>"$TMPD/$name.err"
    echo $? >"$TMPD/$name.rc" ) &
  BGPID[$name]=$!
}
# eq_last <nome> <atteso>: confronta l'ultima riga di OUT (le RPC void stampano una riga vuota)
eq_last() { if [ "$RC" -ne 0 ]; then fail "$1" "errore SQL: $ERR"; else eq "$1" "$2" "$(printf '%s\n' "$OUT" | tail -n 1)"; fi; }
bgwait() { local n; for n in "$@"; do wait "${BGPID[$n]}"; OUT="$(cat "$TMPD/$n.out")"; ERR="$(cat "$TMPD/$n.err")"; RC="$(cat "$TMPD/$n.rc")"; done; }
# until_true <nome> <sql>: ripete la query (superutente) finché restituisce t, per al massimo 30 s
until_true() {
  local deadline=$((SECONDS + 30))
  until sq "$2"; [ "$OUT" = t ]; do
    if [ "$SECONDS" -ge "$deadline" ]; then fail "$1" "condizione mai vera in 30 s: $2"; return 1; fi
    sq "select pg_sleep(0.01)"
  done
  pass "$1"
}
# Frammento SQL per la sessione che tiene aperta la transazione: torna superutente e aspetta (max
# ~30 s) che la sessione <nome> sia in attesa di un blocco di riga, poi stampa se l'ha vista.
# pg_stat_clear_snapshot: dentro una transazione pg_stat_activity resta fotografato al primo uso.
hold_until_waiting() {
  printf "reset role;\ndo \$\$ begin for i in 1..1500 loop exit when exists (select 1 from pg_stat_activity where application_name = '%s' and wait_event_type = 'Lock'); perform pg_sleep(0.02); perform pg_stat_clear_snapshot(); end loop; end \$\$;\nselect exists (select 1 from pg_stat_activity where application_name = '%s' and wait_event_type = 'Lock');\n" "$1" "$1"
}

sq "
insert into auth.users (id, email, raw_user_meta_data) values
  ('$RIDER1', 'rider1@e2e.invalid', '{}'), ('$RIDER2', 'rider2@e2e.invalid', '{}');
update public.profiles set role='rider', location_id='$LEQUILE' where id in ('$RIDER1','$RIDER2');"
ok_rc "(m) fixture: due rider di Lequile"
aq authenticated "$RIDER1" "select public.register_push_token('e2e-fcm-token-rider1','android','rider');"; ok_rc "(m) il rider registra un token rider"
aq authenticated "$CUST" "select public.register_push_token('e2e-fcm-token-cliente-r','android','rider');"; err "(m) un cliente non può registrare un token rider" P0001 forbidden
aq authenticated "$RIDER1" "select * from public.available_deliveries();"; err "(m) fuori turno: elenco negato" P0001 not_in_shift
aq authenticated "$RIDER1" "select public.start_shift() is not null;"; eq_out "(m) rider 1 apre il turno" t
aq authenticated "$RIDER2" "select public.start_shift() is not null;"; eq_out "(m) rider 2 apre il turno" t
aq authenticated "$RIDER1" "select public.start_shift();"; err "(m) secondo turno aperto rifiutato" P0001 shift_already_open

# ordine OR1: 1 Classic 8.00 + 1 Coca-Cola 2.50 = 10.50 + consegna 2.00 = 12.50
KR1=e2e00000-0000-4000-8000-000000000b01
ITEMS_R="[{\"product_id\":\"$P_CLASSIC\",\"quantity\":1},{\"product_id\":\"$P_COLA\",\"quantity\":1}]"
po_rider() { # po_rider <utente> <chiave> : ordine in consegna con nome, note e coordinate
  aq authenticated "$1" "select public.place_order(p_idempotency_key => '$2', p_location_id => '$LEQUILE', p_type => 'delivery', p_time_mode => 'asap',
    p_requested_time => null, p_phone => '333 9990001', p_email => null, p_address => 'Via dei Rider 5, Lequile', p_note => 'Portare resto da 50',
    p_items => '$ITEMS_R'::jsonb, p_customer_name => ' Anna Verdi ', p_address_notes => 'Interno 3, citofono Verdi', p_dest_lat => 40.3051, p_dest_lng => 18.1342);"
}
to_ready() { # to_ready <ordine>: percorso dello staff fino a 'pronto'
  aq authenticated "$STAFF_LEQ" "select public.accept_order('$1', now() + interval '30 minutes'); select public.set_order_status('$1','in_preparazione'); select public.set_order_status('$1','pronto');"
}
po_rider "$CUST" "$KR1"; ok_rc "(m) il cliente crea l'ordine in consegna con nome, note e coordinate"; OR1="$OUT"
sq "select total::text || '|' || customer_name || '|' || address_notes || '|' || dest_lat || '|' || dest_lng from public.orders where id='$OR1'"
eq_out "(m) totale 12.50, nome ripulito, note e coordinate salvate" "12.50|Anna Verdi|Interno 3, citofono Verdi|40.3051|18.1342"
aq authenticated "$RIDER1" "select count(*) from public.available_deliveries();"; eq_out "(m) ordine non ancora pronto: elenco vuoto" 0
to_ready "$OR1"; ok_rc "(m) lo staff porta l'ordine a pronto"
aq authenticated "$RIDER1" "select id || '|' || customer_name || '|' || address || '|' || items_count || '|' || total from public.available_deliveries();"
eq_out "(m) elenco: id, nome, via (senza note), 2 righe, totale" "$OR1|Anna Verdi|Via dei Rider 5, Lequile|2|12.50"
aq authenticated "$RIDER1" "select count(*) from public.available_deliveries() d where to_jsonb(d)::text ~ '(9990001|Interno|citofono|resto|@)';"
eq_out "(m) elenco senza telefono, note indirizzo, nota, email" 0
aq authenticated "$RIDER1" "select count(*) from public.orders;"; eq_out "(m) il rider non legge direttamente gli ordini non assegnati" 0
aq authenticated "$STAFF_LEQ" "select public.claim_delivery('$OR1');"; err "(m) lo staff non può prendere consegne" P0001 forbidden

# --- corsa 1 (interleaving forzato): A prende e tiene aperta la transazione finché B non è in
#     attesa sul blocco della riga; poi A conferma e B deve ricevere already_claimed
sq "select count(*) from public.notifications_outbox where payload->>'order_id'='$OR1'"; OB_BEFORE="$OUT"
bgq race_a "$RIDER1" "begin;
select public.claim_delivery('$OR1');
$(hold_until_waiting race_b)
commit;"
until_true "(m) corsa 1: A ha preso l'ordine e tiene la transazione aperta" \
  "select exists (select 1 from pg_stat_activity where application_name = 'race_a' and state = 'active' and query ~ 'pg_sleep|for i in')"
bgq race_b "$RIDER2" "select public.claim_delivery('$OR1');"
bgwait race_a; eq_last "(m) corsa 1: B è rimasto in attesa del blocco di A (osservato da A)" t
bgwait race_b; err "(m) corsa 1: B riceve already_claimed dopo il commit di A" P0001 already_claimed
sq "select right(rider_id::text, 2) || '|' || status from public.orders where id='$OR1'"; eq_out "(m) corsa 1: l'ordine è di A, in_consegna" "b1|in_consegna"
sq "select count(*) from public.rider_events where order_id='$OR1' and kind='claim'"; eq_out "(m) corsa 1: un solo evento claim" 1
sq "select (count(*) - $OB_BEFORE) || '|' || string_agg(kind || ':' || (payload->>'status'), ',') filter (where payload->>'status'='in_consegna') from public.notifications_outbox where payload->>'order_id'='$OR1'"
eq_out "(m) corsa 1: una sola notifica in_consegna al cliente" "1|order_status:in_consegna"

aq authenticated "$RIDER1" "select phone || '|' || address_notes from public.my_deliveries() where id='$OR1'"
eq_out "(m) il rider assegnato legge telefono e note da my_deliveries (0024)" "333 9990001|Interno 3, citofono Verdi"
aq authenticated "$RIDER1" "select count(*) from public.orders where id='$OR1'"; eq_out "(m) dal 0024 nemmeno il rider assegnato legge orders direttamente" 0
aq authenticated "$RIDER2" "select count(*) from public.orders where id='$OR1'"; eq_out "(m) l'altro rider non legge l'ordine" 0
aq authenticated "$RIDER1" "select public.end_shift();"; err "(m) con una consegna in corso il turno non si chiude" P0001 delivery_in_progress
aq authenticated "$RIDER1" "select public.complete_delivery('$OR1', 'card');"; err "(m) pagamento non valido" P0001 invalid_payment
aq authenticated "$RIDER2" "select public.complete_delivery('$OR1', 'cash');"; err "(m) un altro rider non può completare" P0001 forbidden
aq authenticated "$CUST" "select public.loyalty_balance('$CUST');"; eq_out "(m) saldo punti prima della consegna = 126" 126
aq authenticated "$RIDER1" "select public.complete_delivery('$OR1', 'cash');"; ok_rc "(m) il rider consegna: pagato in contanti"
sq "select status || '|' || paid_with || '|' || (delivered_at is not null) || '|' || (delivered_at >= rider_claimed_at) from public.orders where id='$OR1'"
eq_out "(m) completato, contanti, orario di consegna dopo la presa" "completato|cash|true|true"
# punti: floor(10.50 x 1) = 10 (consegna esclusa)
aq authenticated "$CUST" "select public.loyalty_balance('$CUST');"; eq_out "(m) punti accreditati: 126 + 10 = 136" 136
sq "select string_agg(kind || ':' || (payload->>'status'), ',' order by payload->>'status') from public.notifications_outbox where user_id='$CUST' and payload->>'order_id'='$OR1' and kind='order_status'"
eq_out "(m) notifiche al cliente come nel percorso staff" "order_status:completato,order_status:in_consegna,order_status:in_preparazione,order_status:pronto"
sq "select string_agg(kind || ':' || right(rider_id::text,2) || ':' || right(actor_id::text,2), ',' order by kind) from public.rider_events where order_id='$OR1'"
eq_out "(m) registro: claim e complete del rider 1" "claim:b1:b1,complete:b1:b1"

# --- corsa 2 (simultanea): un cancello (lock consultivo) libera A e B nello stesso istante
KR2=e2e00000-0000-4000-8000-000000000b02
po_rider "$CUST" "$KR2"; ok_rc "(m) secondo ordine in consegna"; OR2="$OUT"
to_ready "$OR2"; ok_rc "(m) secondo ordine pronto"
( printf "set application_name = 'race_gate';\nselect pg_advisory_lock(4242);\ndo \$\$ begin for i in 1..1500 loop exit when (select count(*) from pg_stat_activity where application_name in ('race_c','race_d') and wait_event = 'advisory') = 2; perform pg_sleep(0.02); perform pg_stat_clear_snapshot(); end loop; end \$\$;\nselect (select count(*) from pg_stat_activity where application_name in ('race_c','race_d') and wait_event = 'advisory') = 2;\nselect pg_advisory_unlock(4242);\n" \
    | pgsql -d "$DB" -A -t -v ON_ERROR_STOP=1 -f - >"$TMPD/gate.out" 2>&1 ) &
GATE=$!
until_true "(m) corsa 2: cancello chiuso" "select exists (select 1 from pg_locks where locktype = 'advisory' and objid = 4242 and granted)"
bgq race_c "$RIDER1" "select pg_advisory_lock_shared(4242); select public.claim_delivery('$OR2');"
bgq race_d "$RIDER2" "select pg_advisory_lock_shared(4242); select public.claim_delivery('$OR2');"
wait "$GATE"; eq "(m) corsa 2: A e B erano entrambi fermi al cancello" "t" "$(sed -n 2p "$TMPD/gate.out")"
bgwait race_c; RC_C=$RC; ERR_C=$ERR
bgwait race_d; RC_D=$RC; ERR_D=$ERR
if { [ "$RC_C" -eq 0 ] && [ "$RC_D" -ne 0 ] && printf '%s' "$ERR_D" | grep -q 'P0001: already_claimed'; } \
   || { [ "$RC_D" -eq 0 ] && [ "$RC_C" -ne 0 ] && printf '%s' "$ERR_C" | grep -q 'P0001: already_claimed'; }; then
  pass "(m) corsa 2: esattamente un vincitore, l'altro riceve already_claimed"
else fail "(m) corsa 2: esattamente un vincitore" "C: rc=$RC_C $ERR_C | D: rc=$RC_D $ERR_D"; fi
if [ "$RC_C" -eq 0 ]; then WIN=$RIDER1; else WIN=$RIDER2; fi
sq "select rider_id::text || '|' || (select count(*) from public.rider_events where order_id='$OR2' and kind='claim') from public.orders where id='$OR2'"
eq_out "(m) corsa 2: ordine al vincitore, un solo evento claim" "$WIN|1"

# rilascio: torna pronto, nessuna notifica al cliente
sq "select count(*) from public.notifications_outbox where payload->>'order_id'='$OR2' and app <> 'rider'"; OB_BEFORE="$OUT"
aq authenticated "$CUST" "select public.release_delivery('$OR2');"; err "(m) il cliente non può rilasciare" P0001 forbidden
aq authenticated "$STAFF_LEC" "select public.release_delivery('$OR2');"; err "(m) lo staff di un'altra sede non può rilasciare" P0001 forbidden
aq authenticated "$STAFF_LEQ" "select public.release_delivery('$OR2');"; ok_rc "(m) lo staff della sede sblocca la consegna"
sq "select status || '|' || coalesce(rider_id::text, 'null') || '|' || ((select count(*) from public.notifications_outbox where payload->>'order_id'='$OR2' and app <> 'rider') - $OB_BEFORE) from public.orders where id='$OR2'"
eq_out "(m) rilascio: di nuovo pronto, senza rider, nessuna notifica al cliente" "pronto|null|0"
# dal Blocco C (0016): il rilascio dello staff avvisa il rider che l'aveva, se ha un token rider (solo rider 1)
if [ "$WIN" = "$RIDER1" ]; then EXP_REL="$RIDER1"; else EXP_REL=""; fi
sq "select coalesce(string_agg(user_id::text, ','), '') from public.notifications_outbox where kind = 'delivery_released' and payload->>'order_id'='$OR2'"
eq_out "(m) rilascio dello staff: delivery_released solo al vincitore se ha un token rider" "$EXP_REL"
sq "select string_agg(kind || ':' || right(actor_id::text,2), ',' order by kind) from public.rider_events where order_id='$OR2'"
eq_out "(m) registro: claim del vincitore e release dello staff" "claim:${WIN: -2},release:e1"

# --- corsa 3: presa in carico aperta contro end_shift dello stesso rider -> delivery_in_progress
bgq race_e "$RIDER2" "begin;
select public.claim_delivery('$OR2');
$(hold_until_waiting race_f)
commit;"
until_true "(m) corsa 3: la presa di rider 2 è in corso" \
  "select exists (select 1 from pg_stat_activity where application_name = 'race_e' and state = 'active' and query ~ 'pg_sleep|for i in')"
bgq race_f "$RIDER2" "select public.end_shift();"
bgwait race_e; eq_last "(m) corsa 3: end_shift ha aspettato la presa in carico" t
bgwait race_f; err "(m) corsa 3: poi end_shift vede la consegna in corso" P0001 delivery_in_progress
aq authenticated "$RIDER2" "select public.complete_delivery('$OR2', 'pos');"; ok_rc "(m) rider 2 consegna: pagato con POS"
sq "select status || '|' || paid_with from public.orders where id='$OR2'"; eq_out "(m) secondo ordine completato con POS" "completato|pos"

# --- corsa 4: end_shift aperto contro una presa in carico dello stesso rider -> not_in_shift
KR3=e2e00000-0000-4000-8000-000000000b03
po_rider "$CUST2" "$KR3"; ok_rc "(m) terzo ordine in consegna"; OR3="$OUT"
to_ready "$OR3"; ok_rc "(m) terzo ordine pronto"
bgq race_g "$RIDER2" "begin;
select public.end_shift();
$(hold_until_waiting race_h)
commit;"
until_true "(m) corsa 4: la chiusura del turno di rider 2 è in corso" \
  "select exists (select 1 from pg_stat_activity where application_name = 'race_g' and state = 'active' and query ~ 'pg_sleep|for i in')"
bgq race_h "$RIDER2" "select public.claim_delivery('$OR3');"
bgwait race_g; eq_last "(m) corsa 4: la presa ha aspettato la chiusura del turno" t
bgwait race_h; err "(m) corsa 4: poi la presa trova il turno chiuso" P0001 not_in_shift
sq "select status || '|' || coalesce(rider_id::text, 'null') from public.orders where id='$OR3'"; eq_out "(m) corsa 4: il terzo ordine resta libero" "pronto|null"
aq authenticated "$RIDER1" "select public.claim_delivery('$OR3');"; ok_rc "(m) rider 1 (in turno) prende il terzo ordine"

# --- corse sui blocchi di release / complete / cancel: chi arriva secondo aspetta il FOR UPDATE
#     dell'ordine e poi ricontrolla la riga aggiornata (senza quel blocco ricontrollerebbe solo l'id
#     e sovrascriverebbe lo stato già cambiato)
# corsa 5: complete_delivery aperto contro release_delivery dello staff -> invalid_transition
bgq race_i "$RIDER1" "begin;
select public.complete_delivery('$OR3', 'cash');
$(hold_until_waiting race_j)
commit;"
until_true "(m) corsa 5: il completamento di rider 1 è in corso" \
  "select exists (select 1 from pg_stat_activity where application_name = 'race_i' and state = 'active' and query ~ 'pg_sleep|for i in')"
bgq race_j "$STAFF_LEQ" "select public.release_delivery('$OR3');"
bgwait race_i; eq_last "(m) corsa 5: il rilascio dello staff ha aspettato il completamento" t
bgwait race_j; err "(m) corsa 5: poi il rilascio trova l'ordine completato" P0001 invalid_transition
sq "select status || '|' || paid_with || '|' || right(rider_id::text, 2) || '|' || (select string_agg(kind, ',' order by kind) from public.rider_events where order_id='$OR3') from public.orders where id='$OR3'"
eq_out "(m) corsa 5: completato in contanti, rider 1, nessun evento release" "completato|cash|b1|claim,complete"

# corsa 6: release_delivery dello staff aperto contro complete_delivery -> forbidden (non è più suo)
KR4=e2e00000-0000-4000-8000-000000000b04
aq authenticated "$CUST" "select public.place_order(p_idempotency_key => '$KR4', p_location_id => '$LEQUILE', p_type => 'delivery', p_time_mode => 'asap',
  p_requested_time => null, p_phone => '333 9990001', p_email => null, p_address => 'Via dei Rider 5, Lequile', p_note => null,
  p_items => '$ITEMS_R'::jsonb, p_reward_id => '$REWARD');"
ok_rc "(m) quarto ordine in consegna con riscatto del premio (100 punti)"; OR4="$OUT"
aq authenticated "$CUST" "select public.loyalty_balance('$CUST');"; eq_out "(m) saldo dopo il riscatto: 136 + 10 (secondo ordine, POS) - 100 = 46" 46
to_ready "$OR4"; ok_rc "(m) quarto ordine pronto"
aq authenticated "$RIDER1" "select public.claim_delivery('$OR4');"; ok_rc "(m) rider 1 prende il quarto ordine"
bgq race_k "$STAFF_LEQ" "begin;
select public.release_delivery('$OR4');
$(hold_until_waiting race_l)
commit;"
until_true "(m) corsa 6: il rilascio dello staff è in corso" \
  "select exists (select 1 from pg_stat_activity where application_name = 'race_k' and state = 'active' and query ~ 'pg_sleep|for i in')"
bgq race_l "$RIDER1" "select public.complete_delivery('$OR4', 'cash');"
bgwait race_k; eq_last "(m) corsa 6: il completamento ha aspettato il rilascio" t
bgwait race_l; err "(m) corsa 6: poi il completamento trova l'ordine non più suo" P0001 forbidden
sq "select status || '|' || coalesce(rider_id::text, 'null') || '|' || coalesce(paid_with, 'null') from public.orders where id='$OR4'"
eq_out "(m) corsa 6: l'ordine resta pronto, senza rider né pagamento" "pronto|null|null"

# corsa 7: complete_delivery aperto contro cancel_order dello staff -> invalid_transition, nessun rimborso
aq authenticated "$RIDER1" "select public.claim_delivery('$OR4');"; ok_rc "(m) rider 1 riprende il quarto ordine"
bgq race_m "$RIDER1" "begin;
select public.complete_delivery('$OR4', 'pos');
$(hold_until_waiting race_n)
commit;"
until_true "(m) corsa 7: il completamento di rider 1 è in corso" \
  "select exists (select 1 from pg_stat_activity where application_name = 'race_m' and state = 'active' and query ~ 'pg_sleep|for i in')"
bgq race_n "$STAFF_LEQ" "select public.cancel_order('$OR4');"
bgwait race_m; eq_last "(m) corsa 7: l'annullo ha aspettato il completamento" t
bgwait race_n; err "(m) corsa 7: poi l'annullo trova l'ordine completato" P0001 invalid_transition
sq "select string_agg(reason || ':' || delta, ',' order by reason) from public.loyalty_ledger where order_id='$OR4'"
eq_out "(m) corsa 7: punti accreditati una volta, riscatto senza rimborso" "order_earn:10,reward_redeem:-100"
aq authenticated "$CUST" "select public.loyalty_balance('$CUST');"; eq_out "(m) corsa 7: saldo 46 + 10 = 56" 56

# corsa 8: cancel_order dello staff aperto contro complete_delivery -> invalid_transition, nessun punto
KR5=e2e00000-0000-4000-8000-000000000b05
po_rider "$CUST2" "$KR5"; ok_rc "(m) quinto ordine in consegna"; OR5="$OUT"
to_ready "$OR5"; ok_rc "(m) quinto ordine pronto"
aq authenticated "$RIDER1" "select public.claim_delivery('$OR5');"; ok_rc "(m) rider 1 prende il quinto ordine"
bgq race_o "$STAFF_LEQ" "begin;
select public.cancel_order('$OR5');
$(hold_until_waiting race_p)
commit;"
until_true "(m) corsa 8: l'annullo dello staff è in corso" \
  "select exists (select 1 from pg_stat_activity where application_name = 'race_o' and state = 'active' and query ~ 'pg_sleep|for i in')"
bgq race_p "$RIDER1" "select public.complete_delivery('$OR5', 'cash');"
bgwait race_o; eq_last "(m) corsa 8: il completamento ha aspettato l'annullo" t
bgwait race_p; err "(m) corsa 8: poi il completamento trova l'ordine annullato" P0001 invalid_transition
sq "select status || '|' || coalesce(paid_with, 'null') || '|' || (select count(*) from public.loyalty_ledger where order_id='$OR5') || '|' || (select string_agg(kind || ':' || right(actor_id::text, 2), ',' order by kind) from public.rider_events where order_id='$OR5') from public.orders where id='$OR5'"
eq_out "(m) corsa 8: annullato, nessun pagamento né punti, evento cancel dello staff" "annullato|null|0|cancel:e1,claim:b1"

# coda: nessun dato personale nei payload del flusso rider
sq "select count(*) from public.notifications_outbox where payload->>'order_id' in ('$OR1','$OR2','$OR3','$OR4','$OR5') and payload::text ~* '(9990001|Rider 5|Interno|citofono|resto|Anna|Verdi|@)'"
eq_out "(m) nessun dato personale nelle notifiche del flusso rider" 0

# --------------------------------------------------------------------------------------------
# (n) posizione del rider in tempo reale, avviso "rider vicino" con corse reali, report del turno
#     Destinazione degli ordini po_rider: (40.3051, 18.1342). 40.29,18.13 è a circa 3 km.
# --------------------------------------------------------------------------------------------
KR6=e2e00000-0000-4000-8000-000000000b06
po_rider "$CUST" "$KR6"; ok_rc "(n) sesto ordine in consegna (con coordinate)"; OR6="$OUT"
to_ready "$OR6"; ok_rc "(n) sesto ordine pronto"
aq authenticated "$RIDER1" "select public.push_location('$OR6', 40.29, 18.13);"; err "(n) prima della presa in carico: nessuna posizione" P0001 forbidden
aq authenticated "$RIDER1" "select public.claim_delivery('$OR6');"; ok_rc "(n) rider 1 prende il sesto ordine"
aq authenticated "$RIDER1" "select public.push_location('$OR6', 91, 18.13);"; err "(n) coordinate non valide" P0001 invalid_location
aq authenticated "$RIDER2" "select public.push_location('$OR6', 40.29, 18.13);"; err "(n) un altro rider non invia posizioni" P0001 forbidden
aq authenticated "$CUST" "select public.push_location('$OR6', 40.29, 18.13);"; err "(n) il cliente non invia posizioni" P0001 forbidden
aq anon "" "select public.push_location('$OR6', 40.29, 18.13);"; err "(n) anon: push_location negato" 42501 "permission denied for function push_location"
aq authenticated "$RIDER1" "select public.push_location('$OR6', 40.29, 18.13, 8, 45, 6.5); select public.push_location('$OR6', 40.295, 18.132);"
ok_rc "(n) rider 1 invia la posizione (lontano) e subito dopo una seconda: nessun errore"
sq "select lat || '|' || lng || '|' || accuracy_m || '|' || heading || '|' || speed_mps from public.rider_locations where order_id='$OR6'"
eq_out "(n) posizione salvata; la seconda (meno di 3 s) è stata ignorata" "40.29|18.13|8|45|6.5"
aq authenticated "$CUST" "select count(*) from public.rider_locations"; eq_out "(n) il cliente non legge la tabella delle posizioni (0019)" 0
aq authenticated "$CUST" "select (select string_agg(k, ',' order by k) from jsonb_object_keys(t->'rider') k) || '|' || (t::text ~ '40\.29([^0-9]|$)|18\.13([^0-9]|$)|accuracy|heading|speed|rider_id')::text from public.my_order_tracking('$OR6') t"
eq_out "(n) il cliente da my_order_tracking riceve solo l'ora della posizione: nessuna coordinata, direzione o rider_id (0026)" "recorded_at|false"
aq authenticated "$CUST2" "select count(*) from public.rider_locations"; eq_out "(n) un altro cliente non legge la posizione" 0
aq authenticated "$STAFF_LEC" "select count(*) from public.rider_locations"; eq_out "(n) lo staff di un'altra sede non legge la posizione" 0
aq authenticated "$STAFF_LEQ" "select count(*) from public.rider_locations where order_id='$OR6'"; eq_out "(n) lo staff della sede legge la posizione" 1
aq authenticated "$CUST" "update public.rider_locations set lat = 1"; err "(n) il cliente non scrive posizioni" 42501 "permission denied for table rider_locations"
sq "select count(*) from public.notifications_outbox where kind='rider_near'"; eq_out "(n) lontano: nessun rider_near" 0

# --- corsa 9 (interleaving forzato): due sessioni dello stesso rider (app in primo piano e servizio
#     in background) inviano una posizione vicina; A tiene aperta la transazione finché B non è in
#     attesa del blocco dell'ordine. Un solo rider_near.
sq "update public.rider_locations set recorded_at = now() - interval '10 seconds' where order_id='$OR6'"; ok_rc "(n) FIXTURE: ultima posizione di 10 s fa"
bgq race_q "$RIDER1" "begin;
select public.push_location('$OR6', 40.3052, 18.1342);
select 'T=' || extract(epoch from now());
$(hold_until_waiting race_r)
commit;"
until_true "(n) corsa 9: A ha inviato la posizione vicina e tiene la transazione aperta" \
  "select exists (select 1 from pg_stat_activity where application_name = 'race_q' and state = 'active' and query ~ 'pg_sleep|for i in')"
bgq race_r "$RIDER1" "begin; select public.push_location('$OR6', 40.3051, 18.1343); select 'T=' || extract(epoch from now()); commit;"
bgwait race_q; eq_last "(n) corsa 9: B è rimasto in attesa del blocco di A" t; T_A="$(printf '%s\n' "$OUT" | sed -n 's/^T=//p')"
bgwait race_r; ok_rc "(n) corsa 9: B termina senza errori"; T_B="$(printf '%s\n' "$OUT" | sed -n 's/^T=//p')"
# limite di frequenza ricontrollato SOTTO blocco: B ha letto la riga vecchia (10 s) senza blocchi,
# quindi passa il primo controllo; dopo il blocco vede la posizione di A. Atteso (calcolato dagli
# istanti di inizio delle due transazioni): B ignorata se iniziata meno di 3 s dopo A (il caso
# normale), salvata altrimenti (macchina molto lenta).
if awk -v a="$T_A" -v b="$T_B" 'BEGIN { exit !(b - a < 3) }'; then EXP_POS="40.3052,18.1342"; else EXP_POS="40.3051,18.1343"; fi
sq "select lat || ',' || lng from public.rider_locations where order_id='$OR6'"
eq_out "(n) corsa 9: limite dei 3 s ricontrollato sotto blocco (B a $(awk -v a="$T_A" -v b="$T_B" 'BEGIN { printf "%.2f", b - a }') s da A)" "$EXP_POS"
sq "select count(*) || '|' || min(app) || '|' || min(user_id::text) || '|' || min(payload::text) from public.notifications_outbox where kind='rider_near' and payload->>'order_id'='$OR6'"
eq_out "(n) corsa 9: un solo rider_near, al cliente, payload solo order_id" "1|customer|$CUST|{\"order_id\": \"$OR6\"}"
sq "select (near_notified_at is not null)::text || '|' || (select count(*) from public.rider_locations where order_id='$OR6') from public.orders where id='$OR6'"
eq_out "(n) corsa 9: avviso segnato, una sola riga di posizione" "true|1"

# --- corsa 10 (simultanea): un cancello (lock consultivo) libera due invii vicini nello stesso
#     istante, su un ordine non ancora avvisato. Un solo rider_near.
KR7=e2e00000-0000-4000-8000-000000000b07
po_rider "$CUST" "$KR7"; ok_rc "(n) settimo ordine in consegna"; OR7="$OUT"
to_ready "$OR7"; ok_rc "(n) settimo ordine pronto"
aq authenticated "$RIDER1" "select public.claim_delivery('$OR7');"; ok_rc "(n) rider 1 prende anche il settimo ordine"
( printf "set application_name = 'race_gate2';\nselect pg_advisory_lock(4243);\ndo \$\$ begin for i in 1..1500 loop exit when (select count(*) from pg_stat_activity where application_name in ('race_s','race_t') and wait_event = 'advisory') = 2; perform pg_sleep(0.02); perform pg_stat_clear_snapshot(); end loop; end \$\$;\nselect (select count(*) from pg_stat_activity where application_name in ('race_s','race_t') and wait_event = 'advisory') = 2;\nselect pg_advisory_unlock(4243);\n" \
    | pgsql -d "$DB" -A -t -v ON_ERROR_STOP=1 -f - >"$TMPD/gate2.out" 2>&1 ) &
GATE2=$!
until_true "(n) corsa 10: cancello chiuso" "select exists (select 1 from pg_locks where locktype = 'advisory' and objid = 4243 and granted)"
bgq race_s "$RIDER1" "select pg_advisory_lock_shared(4243); select public.push_location('$OR7', 40.3052, 18.1342);"
bgq race_t "$RIDER1" "select pg_advisory_lock_shared(4243); select public.push_location('$OR7', 40.3051, 18.1343);"
wait "$GATE2"; eq "(n) corsa 10: i due invii erano entrambi fermi al cancello" "t" "$(sed -n 2p "$TMPD/gate2.out")"
bgwait race_s; ok_rc "(n) corsa 10: primo invio senza errori"
bgwait race_t; ok_rc "(n) corsa 10: secondo invio senza errori"
sq "select count(*) from public.notifications_outbox where kind='rider_near' and payload->>'order_id'='$OR7'"
eq_out "(n) corsa 10: un solo rider_near" 1
sq "select count(*) from public.rider_locations where order_id='$OR7'"; eq_out "(n) corsa 10: una sola riga di posizione" 1

# fine consegna: la posizione sparisce (rider e staff)
aq authenticated "$RIDER1" "select public.complete_delivery('$OR6', 'cash');"; ok_rc "(n) rider 1 consegna il sesto ordine (contanti)"
sq "select count(*) from public.rider_locations where order_id='$OR6'"; eq_out "(n) consegna completata: posizione cancellata" 0
aq authenticated "$RIDER1" "select public.push_location('$OR6', 40.3051, 18.1342);"; err "(n) dopo la consegna: nessuna posizione" P0001 not_in_delivery
aq authenticated "$STAFF_LEQ" "select public.set_order_status('$OR7', 'completato');"; ok_rc "(n) lo staff completa il settimo ordine dal pannello"
sq "select count(*) from public.rider_locations"; eq_out "(n) nessuna posizione rimasta" 0
sq "select count(*) from public.notifications_outbox where kind='rider_near' and payload::text ~* '(9990001|Rider 5|Interno|citofono|resto|Anna|Verdi|@)'"
eq_out "(n) rider_near senza dati personali" 0

# report del turno di rider 1 (calcolato a mano). Ordini del turno: OR1 contanti 12.50, OR3
# contanti 12.50, OR4 POS 12.50 (riscatto: la riga premio vale 0), OR5 annullato (escluso), OR6
# contanti 12.50, OR7 completato dallo staff (non indicato) 12.50. OR2 è nel turno di rider 2.
sq "select id from public.rider_shifts where rider_id='$RIDER1' and ended_at is null"; SHIFT1="$OUT"
aq authenticated "$RIDER1" "select s->>'deliveries' || '|' || (s->>'cash_total') || '|' || (s->>'pos_total') || '|' || (s->>'unspecified_total') || '|' || (s->>'cancelled') || '|' || (s->>'in_progress') || '|' || (s->>'partial') || '|' || ((s->>'avg_duration_seconds')::int >= 0) from public.shift_report_summary('$SHIFT1') s"
eq_out "(n) report di rider 1 (turno aperto): 5 consegne, contanti 37.50, POS 12.50, non indicato 12.50, 1 annullata, parziale" "5|37.50|12.50|12.50|1|0|true|true"
aq authenticated "$RIDER1" "select string_agg(status || ':' || customer_name || ':' || total || ':' || coalesce(paid_with, '-'), ',' order by claimed_at, order_id) from public.shift_report_rows('$SHIFT1')"
eq_out "(n) righe del report in ordine di presa" "completato:Anna Verdi:12.50:cash,completato:Anna Verdi:12.50:cash,completato:Cliente Uno:12.50:pos,annullato:Anna Verdi:12.50:-,completato:Anna Verdi:12.50:cash,completato:Anna Verdi:12.50:-"
aq authenticated "$RIDER1" "select count(*) from public.shift_report_rows('$SHIFT1') r where (to_jsonb(r) - 'order_id' - 'claimed_at' - 'delivered_at')::text ~ '(9990001|Interno|citofono|resto|@)'"
eq_out "(n) righe del report senza telefono, note, email" 0
aq authenticated "$STAFF_LEQ" "select count(*) from public.shift_report_rows('$SHIFT1')"; eq_out "(n) lo staff della sede legge il report" 6
aq authenticated "$STAFF_LEC" "select public.shift_report_summary('$SHIFT1')"; err "(n) lo staff di un'altra sede non legge il report" P0001 forbidden
aq authenticated "$RIDER2" "select public.shift_report_summary('$SHIFT1')"; err "(n) un altro rider non legge il report" P0001 forbidden
aq authenticated "$CUST" "select count(*) from public.shift_report_rows('$SHIFT1')"; err "(n) il cliente non legge il report" P0001 forbidden
aq authenticated "$RIDER1" "select public.end_shift();"; ok_rc "(n) rider 1 chiude il turno"
aq authenticated "$RIDER1" "select (s->>'partial') || '|' || (s->>'cash_total') from public.shift_report_summary('$SHIFT1') s"
eq_out "(n) turno chiuso: report definitivo" "false|37.50"

# --- corsa 11: la prima transazione dura oltre 3 s (pg_sleep PRIMA dell'invio: now() è l'inizio
#     della transazione). La seconda supera quindi il limite di frequenza e si ferma solo sulla
#     rilettura di near_notified_at sotto blocco: un solo rider_near, due posizioni salvate.
KR8=e2e00000-0000-4000-8000-000000000b08
po_rider "$CUST" "$KR8"; ok_rc "(n) ottavo ordine in consegna"; OR8="$OUT"
to_ready "$OR8"; ok_rc "(n) ottavo ordine pronto"
aq authenticated "$RIDER1" "select public.start_shift() is not null; select public.claim_delivery('$OR8');"; ok_rc "(n) rider 1 riapre il turno e prende l'ottavo ordine"
bgq race_u "$RIDER1" "begin;
select pg_sleep(3.2);
select public.push_location('$OR8', 40.3052, 18.1342);
$(hold_until_waiting race_v)
commit;"
until_true "(n) corsa 11: A (transazione iniziata da oltre 3 s) ha inviato e tiene il blocco" \
  "select exists (select 1 from pg_stat_activity where application_name = 'race_u' and state = 'active' and query ~ 'for i in')"
bgq race_v "$RIDER1" "select public.push_location('$OR8', 40.3051, 18.1343);"
bgwait race_u; eq_last "(n) corsa 11: B è rimasto in attesa del blocco di A" t
bgwait race_v; ok_rc "(n) corsa 11: B termina senza errori"
sq "select count(*) from public.notifications_outbox where kind='rider_near' and payload->>'order_id'='$OR8'"
eq_out "(n) corsa 11: un solo rider_near (B ha riletto near_notified_at sotto blocco)" 1
sq "select lat || ',' || lng from public.rider_locations where order_id='$OR8'"
eq_out "(n) corsa 11: la posizione di B (oltre 3 s dopo l'inizio di A) è stata salvata" "40.3051,18.1343"
aq authenticated "$RIDER1" "select public.complete_delivery('$OR8', 'cash'); select public.end_shift();"; ok_rc "(n) rider 1 consegna l'ottavo ordine e chiude il turno"

# --------------------------------------------------------------------------------------------
# (o) promozioni e avvisi (Blocco C): consenso e registro, autorizzazioni, anteprima, limite
#     morbido con e senza "Invia comunque", invio programmato (cron simulato), privilegi di
#     service_role, notifiche ai rider (solo in turno, sede giusta, nessun doppione, annullo)
# --------------------------------------------------------------------------------------------
CUST3=e2e00000-0000-4000-8000-0000000000c3
RIDER3=e2e00000-0000-4000-8000-0000000000b3
sq "
insert into auth.users (id, email, raw_user_meta_data) values
  ('$CUST3', 'cliente3@e2e.invalid', '{\"full_name\":\"Lucia Bianchi\",\"phone\":\"3330003333\"}'),
  ('$RIDER3', 'rider3@e2e.invalid', '{}');
update public.profiles set role='rider', location_id='$LECCE' where id='$RIDER3';"
ok_rc "(o) fixture: un terzo cliente e un rider di Lecce"
# dal 0020 il consenso si concede solo con set_marketing_consent e la versione in vigore
# (app.settings.marketing_policy_version, qui impostata nella sessione come per le immagini)
POLV="set app.settings.marketing_policy_version = 'e2e-informativa-1';"
aq authenticated "$CUST"  "select public.register_push_token('e2e-fcm-token-cliente','android','customer', true);"
err "(o) register_push_token con consenso true: rifiutato" P0001 invalid_request
aq authenticated "$CUST"  "select public.register_push_token('e2e-fcm-token-cliente','android','customer');
  $POLV select public.set_marketing_consent('e2e-fcm-token-cliente', true, 'e2e-informativa-1');"; ok_rc "(o) il cliente dà il consenso marketing"
aq authenticated "$CUST3" "select public.register_push_token('e2e-fcm-token-cliente3','ios','customer');
  $POLV select public.set_marketing_consent('e2e-fcm-token-cliente3', true, 'e2e-informativa-1');"; ok_rc "(o) il terzo cliente registra un token con consenso"
aq authenticated "$CUST2" "select public.register_push_token('e2e-fcm-token-cliente2','android','customer');"; ok_rc "(o) il secondo cliente registra un token senza consenso"
aq authenticated "$CUST"  "select public.register_push_token('e2e-fcm-token-cliente','android','customer', null);
  select public.register_push_token('e2e-fcm-token-cliente','android','customer', false);
  $POLV select public.set_marketing_consent('e2e-fcm-token-cliente', true, 'e2e-informativa-1');"; ok_rc "(o) il cliente rinnova, ritira e ridà il consenso"
sq "select coalesce(string_agg(granted::text, ',' order by created_at), '') from public.consent_log where user_id='$CUST'"
eq_out "(o) registro del cliente: concesso, ritirato, concesso (il rinnovo senza cambiamento non scrive)" "true,false,true"
sq "select (select count(*) from public.consent_log where user_id='$CUST2') || '|' || (select count(*) from public.consent_log where user_id='$CUST3')"
eq_out "(o) registro: nessuna riga per chi non ha dato il consenso, una per il terzo cliente" "0|1"
aq authenticated "$CUST" "select count(*) from public.consent_log;"; eq_out "(o) il cliente legge solo le proprie 3 righe del registro" 3
aq authenticated "$CUST" "insert into public.consent_log (user_id, granted) values ('$CUST', true);"
err "(o) il cliente non scrive nel registro" 42501 "permission denied for table consent_log"

aq authenticated "$ADMIN" "insert into public.campaigns (kind, title, body, deep_link) values ('promotion', 'Menu della settimana', 'Panino del giorno a prezzo speciale', 'hamburgeria://menu?location=$LEQUILE') returning id;"
ok_rc "(o) l'admin crea una promozione"; PROMO1="$OUT"
aq authenticated "$ADMIN" "insert into public.campaigns (kind, title, body, image_url) values ('promotion', 'x', 'y', 'https://evil.example/x.png');"
err "(o) immagini non configurate (né impostazione né Vault): images_not_configured" P0001 images_not_configured
aq authenticated "$ADMIN" "set app.settings.promo_images_base_url = 'https://e2e.supabase.co/storage/v1/object/public/promo-images'; insert into public.campaigns (kind, title, body, image_url) values ('promotion', 'x', 'y', 'https://evil.example/x.png');"
err "(o) immagine fuori dal bucket respinta" P0001 invalid_image_url
aq authenticated "$STAFF_LEQ" "select public.preview_campaign('$PROMO1');"; err "(o) lo staff non vede l'anteprima" P0001 forbidden
aq authenticated "$STAFF_LEQ" "insert into public.campaigns (kind, title, body) values ('info', 'Staff', 'x');"; err "(o) lo staff non crea campagne" 42501 "new row violates row-level security policy for table \"campaigns\""
aq authenticated "$CUST" "select public.send_campaign('$PROMO1', true);"; err "(o) il cliente non invia campagne" P0001 forbidden
aq authenticated "$CUST" "select count(*) from public.campaigns;"; eq_out "(o) il cliente non legge le campagne" 0
aq authenticated "$RIDER1" "select public.send_campaign('$PROMO1');"; err "(o) il rider non invia campagne" P0001 forbidden
aq anon "" "select public.send_campaign('$PROMO1');"; err "(o) anon non invia campagne" 42501 "permission denied for function send_campaign"
aq authenticated "" "select public.send_campaign('$PROMO1');"; err "(o) senza sessione: not_authenticated" P0001 not_authenticated
aq authenticated "$ADMIN" "select public.preview_campaign('$PROMO1');"; eq_out "(o) anteprima: 2 destinatari (con consenso), nessuno già raggiunto" '{"recipients": 2, "already_received_24h": 0}'
aq authenticated "$ADMIN" "select public.send_campaign('$PROMO1');"
eq_out "(o) invio: 2 righe, campagna inviata" '{"status": "sent", "enqueued": 2, "recipients": 2, "limit_overridden": false, "already_received_24h": 0}'
sq "select string_agg(user_id::text || ':' || app || ':' || kind, ',' order by user_id) from public.notifications_outbox where payload->>'campaign_id'='$PROMO1'"
eq_out "(o) righe campaign_promotion (app customer) al cliente e al terzo cliente, non al secondo" "$CUST:customer:campaign_promotion,$CUST3:customer:campaign_promotion"
sq "select payload::text from public.notifications_outbox where payload->>'campaign_id'='$PROMO1' limit 1"
eq_out "(o) payload esatto, senza dati personali" "{\"body\": \"Panino del giorno a prezzo speciale\", \"title\": \"Menu della settimana\", \"deep_link\": \"hamburgeria://menu?location=$LEQUILE\", \"image_url\": null, \"campaign_id\": \"$PROMO1\"}"
aq authenticated "$ADMIN" "insert into public.campaigns (kind, title, body) values ('promotion', 'Seconda', 'Patatine in omaggio') returning id;"; ok_rc "(o) seconda promozione"; PROMO2="$OUT"
aq authenticated "$ADMIN" "select public.send_campaign('$PROMO2');"
err "(o) seconda promozione lo stesso giorno: frequency_limit_exceeded" P0001 frequency_limit_exceeded
if printf '%s' "$ERR" | grep -q 'DETAIL:  {"recipients": 2, "already_received_24h": 2}'; then pass "(o) i conteggi sono nel DETAIL"; else fail "(o) i conteggi sono nel DETAIL" "$ERR"; fi
sq "select status || '|' || (select count(*) from public.notifications_outbox where payload->>'campaign_id'='$PROMO2') from public.campaigns where id='$PROMO2'"
eq_out "(o) limite superato: resta bozza, nessuna riga" "draft|0"
aq authenticated "$ADMIN" "select (r->>'enqueued') || '|' || (r->>'limit_overridden') from public.send_campaign('$PROMO2', true) r;"
eq_out "(o) Invia comunque: 2 righe e limit_overridden" "2|true"
aq authenticated "$ADMIN" "insert into public.campaigns (kind, title, body) values ('info', 'Chiusura', 'Lunedì siamo chiusi') returning id;"; INFO1="$OUT"
aq authenticated "$ADMIN" "select (r->>'recipients') || '|' || (r->>'enqueued') from public.send_campaign('$INFO1') r;"
eq_out "(o) avviso informativo: nessun limite, 3 clienti con notifiche (anche senza consenso)" "3|3"
# invio programmato: il cron (simulato chiamando run_campaign_batches) lo avvia all'orario
aq authenticated "$ADMIN" "insert into public.campaigns (kind, title, body, scheduled_at) values ('info', 'Domani', 'Nuovi orari', now() + interval '1 day') returning id;"; INFO2="$OUT"
aq authenticated "$ADMIN" "select r->>'status' from public.send_campaign('$INFO2') r;"; eq_out "(o) invio programmato: scheduled" scheduled
sq "select public.run_campaign_batches()"; eq_out "(o) prima dell'orario il cron non invia" 0
sq "update public.campaigns set scheduled_at = now() - interval '1 minute' where id='$INFO2'; select public.run_campaign_batches()"
eq_last "(o) all'orario il cron accoda 3 righe" 3
sq "select status || '|' || recipients_count from public.campaigns where id='$INFO2'"; eq_out "(o) campagna programmata inviata" "sent|3"
sq "select count(*) from public.notifications_outbox where kind like 'campaign_%' and (payload - 'campaign_id')::text ~* '(@|333|Anna|Verdi|Lucia|Bianchi|e2e00000)'"
eq_out "(o) nessun dato personale nei payload delle campagne" 0
# service_role: solo ciò che serve a send-push
aq service_role "" "select count(*) > 0 from public.orders where status = 'completato';"; eq_out "(o) service_role legge lo stato degli ordini" t
aq service_role "" "select phone from public.orders limit 1;"; err "(o) service_role non legge il telefono" 42501 "permission denied for table orders"
aq service_role "" "select count(*) from public.campaigns;"; err "(o) service_role non legge le campagne" 42501 "permission denied for table campaigns"
aq service_role "" "select count(*) from public.profiles;"; err "(o) service_role non legge i profili" 42501 "permission denied for table profiles"

# notifiche ai rider: rider 1 (Lequile, token), rider 2 (Lequile, senza token), rider 3 (Lecce, token)
aq authenticated "$RIDER3" "select public.register_push_token('e2e-fcm-token-rider3','android','rider');"; ok_rc "(o) rider 3 registra un token"
for r in "$RIDER1" "$RIDER2" "$RIDER3"; do aq authenticated "$r" "select public.start_shift() is not null;"; eq_out "(o) rider in turno" t; done
KO1=e2e00000-0000-4000-8000-000000000c01
po_rider "$CUST" "$KO1"; ok_rc "(o) nuovo ordine in consegna"; OO1="$OUT"
sq "select count(*) from public.notifications_outbox where kind='delivery_available' and payload->>'order_id'='$OO1'"; eq_out "(o) ordine nuovo: nessun avviso ai rider" 0
to_ready "$OO1"; ok_rc "(o) lo staff porta l'ordine a pronto"
sq "select string_agg(user_id::text || ':' || app, ',') from public.notifications_outbox where kind='delivery_available' and payload->>'order_id'='$OO1'"
eq_out "(o) delivery_available solo a rider 1 (in turno a Lequile con token; non rider 2 senza token, non rider 3 di Lecce)" "$RIDER1:rider"
sq "select payload::text from public.notifications_outbox where kind='delivery_available' and payload->>'order_id'='$OO1'"
eq_out "(o) payload delivery_available: solo ordine e sede" "{\"order_id\": \"$OO1\", \"location_id\": \"$LEQUILE\"}"
aq authenticated "$RIDER1" "select public.claim_delivery('$OO1'); select public.release_delivery('$OO1');"; ok_rc "(o) rider 1 prende e rilascia (torna pronto)"
sq "select count(*) from public.notifications_outbox where kind='delivery_available' and payload->>'order_id'='$OO1'"; eq_out "(o) nessun doppione dopo il rilascio" 1
aq authenticated "$RIDER1" "select public.claim_delivery('$OO1');"; ok_rc "(o) rider 1 riprende la consegna"
sq "select count(*) from public.notifications_outbox where kind='delivery_released' and payload->>'order_id'='$OO1'"; eq_out "(o) rilascio volontario: nessun delivery_released" 0
aq authenticated "$STAFF_LEQ" "select public.release_delivery('$OO1');"; ok_rc "(o) lo staff rilascia forzatamente la consegna di rider 1"
sq "select string_agg(user_id::text || ':' || app || ':' || payload::text, ',') from public.notifications_outbox where kind='delivery_released' and payload->>'order_id'='$OO1'"
eq_out "(o) delivery_released al rider 1 con il solo order_id" "$RIDER1:rider:{\"order_id\": \"$OO1\"}"
aq authenticated "$RIDER1" "select public.claim_delivery('$OO1');"; ok_rc "(o) rider 1 riprende di nuovo la consegna"
aq authenticated "$STAFF_LEQ" "select public.set_order_status('$OO1', 'annullato');"; ok_rc "(o) lo staff annulla la consegna in corso"
sq "select string_agg(user_id::text || ':' || app || ':' || payload::text, ',') from public.notifications_outbox where kind='delivery_cancelled' and payload->>'order_id'='$OO1'"
eq_out "(o) delivery_cancelled al rider 1 con il solo order_id" "$RIDER1:rider:{\"order_id\": \"$OO1\"}"
sq "select count(*) from public.notifications_outbox where kind in ('delivery_available','delivery_cancelled','delivery_released') and (app <> 'rider' or (payload - 'order_id' - 'location_id')::text ~* '(@|333|Anna|Verdi|Via |Interno|citofono|resto)')"
eq_out "(o) avvisi ai rider: solo app rider, nessun dato personale (tutto lo scenario)" 0
for r in "$RIDER1" "$RIDER2" "$RIDER3"; do aq authenticated "$r" "select public.end_shift();"; ok_rc "(o) il rider chiude il turno"; done
KO2=e2e00000-0000-4000-8000-000000000c02
po_rider "$CUST" "$KO2"; ok_rc "(o) un altro ordine"; OO2="$OUT"
to_ready "$OO2"; ok_rc "(o) pronto con nessun rider in turno"
sq "select count(*) from public.notifications_outbox where kind='delivery_available' and payload->>'order_id'='$OO2'"; eq_out "(o) nessun rider in turno: nessun avviso" 0
aq authenticated "$STAFF_LEQ" "select public.set_order_status('$OO2', 'annullato');"; ok_rc "(o) lo staff annulla l'ordine pronto"
sq "select count(*) from public.notifications_outbox where kind in ('delivery_cancelled', 'delivery_released') and payload->>'order_id'='$OO2'"
eq_out "(o) annullo di un ordine pronto: nessun avviso ai rider" 0

# --- corse sulle promozioni (I1): il lock consultivo serializza il conteggio dei già raggiunti
# bgsq <nome> <sql>: sessione in background come superutente (il cron)
bgsq() {
  local name=$1 sql=$2
  ( printf "set application_name = '%s';\n%s\n" "$name" "$sql" \
      | pgsql -d "$DB" -A -t -v ON_ERROR_STOP=1 -v VERBOSITY=verbose -f - >"$TMPD/$name.out" 2>"$TMPD/$name.err"
    echo $? >"$TMPD/$name.rc" ) &
  BGPID[$name]=$!
}
sq "update public.notifications_outbox set created_at = now() - interval '2 days' where kind = 'campaign_promotion'"; ok_rc "(o) corse: promozioni precedenti invecchiate"
aq authenticated "$ADMIN" "insert into public.campaigns (kind, title, body) values ('promotion', 'Corsa A', 'a') returning id;"; PA="$OUT"
aq authenticated "$ADMIN" "insert into public.campaigns (kind, title, body) values ('promotion', 'Corsa B', 'b') returning id;"; PB="$OUT"
bgq race_pa "$ADMIN" "begin;
select public.send_campaign('$PA') ->> 'enqueued';
$(hold_until_waiting race_pb)
commit;"
until_true "(o) corsa 1: l'invio di A è in corso e tiene la transazione aperta" \
  "select exists (select 1 from pg_stat_activity where application_name = 'race_pa' and state = 'active' and query ~ 'pg_sleep|for i in')"
bgq race_pb "$ADMIN" "select public.send_campaign('$PB');"
bgwait race_pa; eq_last "(o) corsa 1: l'invio di B ha atteso il lock di A" t
eq "(o) corsa 1: A ha accodato 2 righe" 2 "$(sed -n 1p "$TMPD/race_pa.out")"
bgwait race_pb; err "(o) corsa 1: B vede le righe di A e riceve frequency_limit_exceeded" P0001 frequency_limit_exceeded
if printf '%s' "$ERR" | grep -q 'DETAIL:  {"recipients": 2, "already_received_24h": 2}'; then pass "(o) corsa 1: DETAIL con 2 già raggiunti"; else fail "(o) corsa 1: DETAIL con 2 già raggiunti" "$ERR"; fi
sq "update public.notifications_outbox set created_at = now() - interval '2 days' where kind = 'campaign_promotion'"; ok_rc "(o) corsa 2: promozioni precedenti invecchiate"
aq authenticated "$ADMIN" "insert into public.campaigns (kind, title, body) values ('promotion', 'Corsa C', 'c') returning id;"; PC="$OUT"
aq authenticated "$ADMIN" "insert into public.campaigns (kind, title, body, scheduled_at) values ('promotion', 'Corsa D', 'd', now() + interval '1 day') returning id;"; PD="$OUT"
aq authenticated "$ADMIN" "select public.send_campaign('$PD') ->> 'status';"; eq_out "(o) corsa 2: D programmata" scheduled
sq "update public.campaigns set scheduled_at = now() - interval '1 minute' where id = '$PD'"; ok_rc "(o) corsa 2: D scaduta"
bgq race_pc "$ADMIN" "begin;
select public.send_campaign('$PC') ->> 'enqueued';
$(hold_until_waiting race_pd)
commit;"
until_true "(o) corsa 2: l'invio di C è in corso e tiene la transazione aperta" \
  "select exists (select 1 from pg_stat_activity where application_name = 'race_pc' and state = 'active' and query ~ 'pg_sleep|for i in')"
bgsq race_pd "select public.run_campaign_batches();"
bgwait race_pc; eq_last "(o) corsa 2: il cron ha atteso il lock dell'invio di C" t
bgwait race_pd; eq_last "(o) corsa 2: il cron non accoda nulla per D" 0
sq "select status || '|' || recipients_count || '|' || skipped_recent from public.campaigns where id = '$PD'"
eq_out "(o) corsa 2: D inviata saltando i 2 clienti appena raggiunti da C" "sent|0|2"

# --------------------------------------------------------------------------------------------
# (p) app clienti (0019-0020): il cliente ordina, legge con my_orders, segue la consegna con
#     my_order_tracking, esporta i dati, prova a eliminare l'account con un ordine aperto
#     (open_orders) e lo elimina dopo la consegna. Due corse reali sul blocco del profilo:
#     place_order tenuta aperta vs delete_my_account (-> open_orders) e delete_my_account tenuta
#     aperta vs place_order (-> not_authenticated).
# --------------------------------------------------------------------------------------------
CUST4=e2e00000-0000-4000-8000-0000000000c4
sq "insert into auth.users (id, email, raw_user_meta_data) values ('$CUST4', 'cliente4@e2e.invalid', '{\"full_name\":\"Sara Gialli\",\"phone\":\"3405556666\"}');"
ok_rc "(p) fixture: cliente 4 registrato"
aq authenticated "$CUST4" "select public.register_push_token('e2e-fcm-token-cliente4','android','customer',null);"; ok_rc "(p) il cliente registra il token senza consenso"
aq authenticated "$CUST4" "select public.set_marketing_consent('e2e-fcm-token-cliente4', true, 'marketing-2026-12-v1');"
err "(p) versione non pubblicata: invalid_policy_version" P0001 invalid_policy_version
aq authenticated "$CUST4" "set app.settings.marketing_policy_version = 'marketing-2026-12-v1'; select public.set_marketing_consent('e2e-fcm-token-cliente4', true, 'marketing-2026-12-v1');"; ok_rc "(p) il cliente concede il consenso dall'app con la versione in vigore"
sq "select string_agg(granted || ':' || policy_version, ',') from public.consent_log where user_id='$CUST4'"; eq_out "(p) registro con la versione mostrata dall'app" "true:marketing-2026-12-v1"
aq anon "" "select (public.loyalty_program()->'rule'->>'mode') || '|' || jsonb_array_length(public.loyalty_program()->'rewards')"; eq_out "(p) ospite: regola fedeltà del seed e un premio" "per_euro|1"
# ordine PO1: 1 Classic 8.00 + 1 Coca-Cola 2.50 = 10.50 + consegna 2.00 = 12.50
KP1=e2e00000-0000-4000-8000-000000000d01
po_cust4() { # po_cust4 <chiave>
  aq authenticated "$CUST4" "select public.place_order(p_idempotency_key => '$1', p_location_id => '$LEQUILE', p_type => 'delivery', p_time_mode => 'asap',
    p_requested_time => null, p_phone => '340 5556666', p_email => null, p_address => 'Via Gialla 7, Lequile', p_note => 'Senza fretta',
    p_items => '$ITEMS_R'::jsonb, p_customer_name => null, p_address_notes => 'Piano 2', p_dest_lat => 40.3051, p_dest_lng => 18.1342);"
}
po_cust4 "$KP1"; ok_rc "(p) il cliente ordina in consegna"; OP1="$OUT"
aq authenticated "$CUST4" "select id || '|' || status || '|' || total || '|' || rider_assigned || '|' || jsonb_array_length(items) || '|' || customer_name from public.my_orders()"
eq_out "(p) my_orders: l'ordine, nuovo, 12.50, nessun rider, 2 righe, nome dal profilo" "$OP1|nuovo|12.50|false|2|Sara Gialli"
aq authenticated "$CUST2" "select count(*) from public.my_orders() where id='$OP1'"; eq_out "(p) un altro cliente non vede l'ordine" 0
aq authenticated "$CUST2" "select * from public.my_order('$OP1')"; err "(p) un altro cliente: my_order -> order_not_found" P0001 order_not_found
aq authenticated "$CUST4" "select public.delete_my_account();"; err "(p) con l'ordine aperto: open_orders" P0001 open_orders
to_ready "$OP1"; ok_rc "(p) lo staff porta l'ordine a pronto"
aq authenticated "$CUST4" "select (t->>'status') || '|' || (t->'rider')::text || '|' || (t->'dest'->>'lat') from public.my_order_tracking('$OP1') t"
eq_out "(p) pronto: nessuna posizione, destinazione presente" "pronto|null|40.3051"
aq authenticated "$RIDER1" "select public.start_shift() is not null;"; eq_out "(p) rider 1 apre il turno" t
aq authenticated "$RIDER1" "select public.claim_delivery('$OP1');"; ok_rc "(p) rider 1 prende la consegna"
aq authenticated "$CUST4" "select (t->>'status') || '|' || (t->'rider')::text || '|' || (t->>'reason') from public.my_order_tracking('$OP1') t"; eq_out "(p) in consegna, nessuna posizione ancora (reason none)" "in_consegna|null|none"
aq authenticated "$RIDER1" "select public.push_location('$OP1', 40.29, 18.13, 12, 90, 5);"; ok_rc "(p) il rider invia la posizione"
aq authenticated "$CUST4" "select (select string_agg(k, ',' order by k) from jsonb_object_keys(t->'rider') k) || '|' || (t::text ~ '$RIDER1')::text || '|' || (t::text ~ '40\.29([^0-9]|$)|18\.13([^0-9]|$)|accuracy|heading|speed')::text || '|' || coalesce(t->>'reason', 'null') from public.my_order_tracking('$OP1') t"
eq_out "(p) il cliente segue il rider: solo l'ora, nessuna coordinata né id (unica consegna, posizione recente: reason null)" "recorded_at|false|false|null"
aq authenticated "$CUST4" "select rider_assigned from public.my_order('$OP1')"; eq_out "(p) my_order: rider assegnato" t
aq authenticated "$CUST4" "select count(*) from public.rider_locations"; eq_out "(p) il cliente non legge la tabella delle posizioni" 0
aq authenticated "$CUST2" "select public.my_order_tracking('$OP1')"; err "(p) un altro cliente non segue la consegna" P0001 order_not_found
aq authenticated "$CUST4" "select public.delete_my_account();"; err "(p) in consegna: open_orders" P0001 open_orders
aq authenticated "$RIDER1" "select public.complete_delivery('$OP1', 'pos'); select public.end_shift();"; ok_rc "(p) il rider consegna (POS) e chiude il turno"
aq authenticated "$CUST4" "select (t->>'status') || '|' || (t->'rider')::text from public.my_order_tracking('$OP1') t"; eq_out "(p) completato: nessuna posizione" "completato|null"
aq authenticated "$CUST4" "select jsonb_array_length(e->'orders') || '|' || (e->'loyalty'->>'balance') || '|' || jsonb_array_length(e->'devices') || '|' || (e::text ~ 'e2e-fcm-token')::text || '|' || (e->'profile'->>'full_name') from public.export_my_data() e"
eq_out "(p) esportazione: 1 ordine, 10 punti, 1 dispositivo, nessun token, profilo" "1|10|1|false|Sara Gialli"

# --- corsa 12: place_order di un nuovo ordine tenuta aperta (ha il blocco del profilo) mentre il
#     cliente chiede l'eliminazione: delete_my_account attende il blocco e poi vede l'ordine
#     aperto -> open_orders; l'account resta.
KP2=e2e00000-0000-4000-8000-000000000d02
bgq race_po1 "$CUST4" "begin;
select public.place_order(p_idempotency_key => '$KP2', p_location_id => '$LEQUILE', p_type => 'pickup', p_time_mode => 'asap',
  p_requested_time => null, p_phone => '340 5556666', p_email => null, p_address => null, p_note => null,
  p_items => '[{\"product_id\":\"$P_FRIES\",\"quantity\":1}]'::jsonb);
$(hold_until_waiting race_del1)
commit;"
until_true "(p) corsa 12: place_order tiene aperta la transazione" \
  "select exists (select 1 from pg_stat_activity where application_name = 'race_po1' and state = 'active' and query ~ 'pg_sleep|for i in')"
bgq race_del1 "$CUST4" "select public.delete_my_account();"
bgwait race_po1; eq_last "(p) corsa 12: l'eliminazione ha atteso il blocco dell'ordine" t
OP2="$(sed -n 1p "$TMPD/race_po1.out")"
bgwait race_del1; err "(p) corsa 12: poi vede il nuovo ordine aperto -> open_orders" P0001 open_orders
sq "select count(*) || '|' || (select status from public.orders where id='$OP2') from auth.users where id='$CUST4'"; eq_out "(p) corsa 12: account intatto, ordine nuovo" "1|nuovo"
aq authenticated "$CUST4" "select public.cancel_order('$OP2');"; ok_rc "(p) il cliente annulla l'ordine nuovo"

# --- corsa 13: delete_my_account tenuta aperta (ha il blocco del profilo) mentre lo stesso
#     cliente prova a ordinare: place_order attende e poi non trova più il profilo ->
#     not_authenticated; nessun ordine nuovo.
KP3=e2e00000-0000-4000-8000-000000000d03
bgq race_del2 "$CUST4" "begin;
select public.delete_my_account();
$(hold_until_waiting race_po2)
commit;"
until_true "(p) corsa 13: delete_my_account tiene aperta la transazione" \
  "select exists (select 1 from pg_stat_activity where application_name = 'race_del2' and state = 'active' and query ~ 'pg_sleep|for i in')"
bgq race_po2 "$CUST4" "select public.place_order(p_idempotency_key => '$KP3', p_location_id => '$LEQUILE', p_type => 'pickup', p_time_mode => 'asap',
  p_requested_time => null, p_phone => '340 5556666', p_email => null, p_address => null, p_note => null,
  p_items => '[{\"product_id\":\"$P_FRIES\",\"quantity\":1}]'::jsonb);"
bgwait race_del2; eq_last "(p) corsa 13: place_order ha atteso il blocco dell'eliminazione" t
bgwait race_po2; err "(p) corsa 13: poi place_order -> not_authenticated" P0001 not_authenticated
sq "select count(*) from public.orders where idempotency_key='$KP3'"; eq_out "(p) corsa 13: nessun ordine creato" 0
sq "select (select count(*) from auth.users where id='$CUST4') || '|' || (select count(*) from public.profiles where id='$CUST4') || '|' || (select count(*) from public.push_tokens where token='e2e-fcm-token-cliente4') || '|' || (select count(*) from public.consent_log where user_id='$CUST4') || '|' || (select count(*) from public.loyalty_ledger where order_id='$OP1')"
eq_out "(p) account, profilo, token, consensi e punti cancellati" "0|0|0|0|0"
sq "select string_agg(coalesce(user_id::text, 'null') || '|' || coalesce(customer_name, 'null') || '|' || phone || '|' || coalesce(address, 'null') || '|' || coalesce(address_notes, 'null') || '|' || coalesce(note, 'null') || '|' || coalesce(dest_lat::text, 'null') || '|' || total || '|' || status, ',' order by created_at) from public.orders where id in ('$OP1', '$OP2')"
eq_out "(p) ordini anonimizzati, importi e stati intatti" "null|null||null|null|null|null|12.50|completato,null|null||null|null|null|null|3.00|annullato"
sq "select count(*) from public.orders where id in ('$OP1', '$OP2') and (orders::text ~* '(Sara|Gialli|5556666|Gialla|Piano 2|fretta|cliente4)')"; eq_out "(p) nessun dato personale rimasto sugli ordini" 0
aq authenticated "$STAFF_LEQ" "select coalesce(customer_name, 'null') || '|' || total || '|' || paid_with from public.shift_report_rows((select rider_shift_id from public.orders where id='$OP1'))"
eq_out "(p) il report del turno resta leggibile senza il nome" "null|12.50|pos"

# --------------------------------------------------------------------------------------------
# (q) zone di consegna (0021): l'admin crea una zona per Lequile, il cliente la legge e ordina
#     sotto il minimo (below_minimum), senza zona (invalid_zone), poi sopra il minimo (tariffa
#     della zona); orario di consegna che esclude adesso (delivery_closed) e asporto accettato;
#     zone tutte sospese (delivery_unavailable).
# --------------------------------------------------------------------------------------------
aq authenticated "$ADMIN" "insert into public.delivery_zones (location_id, name, fee, min_order, sort_order) values ('$LEQUILE', 'E2E Lequile', 3.00, 20.00, 1) returning id;"
ok_rc "(q) l'admin crea una zona per Lequile"; ZQ="$OUT"
aq anon "" "select string_agg(name || ':' || fee || ':' || min_order, ',') from public.delivery_zones where location_id='$LEQUILE'"; eq_out "(q) l'ospite legge la zona" "E2E Lequile:3.00:20.00"
aq authenticated "$CUST3" "insert into public.delivery_zones (location_id, name, fee) values ('$LEQUILE', 'x', 0);"
err "(q) il cliente non crea zone" 42501 'new row violates row-level security policy for table "delivery_zones"'
po_zone() { # po_zone <chiave> <tipo> <zona|null>
  aq authenticated "$CUST3" "select public.place_order(p_idempotency_key => '$1', p_location_id => '$LEQUILE', p_type => '$2', p_time_mode => 'asap',
    p_requested_time => null, p_phone => '333 0003333', p_email => null, p_address => 'Via Zona 1, Lequile', p_note => null,
    p_items => '$ITEMS_R'::jsonb, p_zone_id => $3);"
}
po_zone e2e00000-0000-4000-8000-000000000e01 delivery "'$ZQ'"; err "(q) 10.50 € sotto il minimo di 20 €: below_minimum" P0001 below_minimum
po_zone e2e00000-0000-4000-8000-000000000e02 delivery null; err "(q) Lequile ha zone: senza zona invalid_zone" P0001 invalid_zone
aq authenticated "$ADMIN" "update public.delivery_zones set min_order = 10.00 where id = '$ZQ';"; ok_rc "(q) l'admin abbassa il minimo a 10 €"
po_zone e2e00000-0000-4000-8000-000000000e03 delivery "'$ZQ'"; ok_rc "(q) sopra il minimo: ordine accettato"; OQ1="$OUT"
sq "select delivery_fee || '|' || total from public.orders where id='$OQ1'"; eq_out "(q) tariffa della zona sull'ordine" "3.00|13.50"
aq authenticated "$CUST3" "select public.cancel_order('$OQ1');"; ok_rc "(q) il cliente annulla l'ordine"
aq authenticated "$ADMIN" "update public.locations set delivery_hours = '{}' where id = '$LEQUILE';"; ok_rc "(q) l'admin sospende le consegne (delivery_hours vuoto)"
po_zone e2e00000-0000-4000-8000-000000000e04 delivery "'$ZQ'"; err "(q) consegna fuori orario: delivery_closed" P0001 delivery_closed
po_zone e2e00000-0000-4000-8000-000000000e05 pickup null; ok_rc "(q) l'asporto resta sull'orario di apertura"; OQ2="$OUT"
sq "select delivery_fee || '|' || total from public.orders where id='$OQ2'"; eq_out "(q) asporto: nessuna tariffa" "0.00|10.50"
aq authenticated "$CUST3" "select public.cancel_order('$OQ2');"; ok_rc "(q) il cliente annulla l'asporto"
aq authenticated "$ADMIN" "update public.locations set delivery_hours = null where id = '$LEQUILE'; update public.delivery_zones set active = false where id = '$ZQ';"
ok_rc "(q) l'admin riapre l'orario e sospende l'unica zona"
po_zone e2e00000-0000-4000-8000-000000000e06 delivery "'$ZQ'"; err "(q) nessuna zona attiva: delivery_unavailable" P0001 delivery_unavailable
aq authenticated "$ADMIN" "delete from public.delivery_zones where id = '$ZQ';"
ok_rc "(q) l'admin ripristina orario e zone"

# --------------------------------------------------------------------------------------------
# (r) Fase 3 Blocco A (0024-0025): app rider con sessioni reali. Elenco senza coordinate, job dei
#     rinvii eseguito due volte insieme (nessun doppione), skip locked, presa contesa fra due
#     rider, my_deliveries solo al vincitore, posizione, chiusura con contanti, report; chiusura
#     automatica dei turni dimenticati contro una presa in corso (nei due versi).
# --------------------------------------------------------------------------------------------
CUST_R=e2e00000-0000-4000-8000-0000000000c9
RA=e2e00000-0000-4000-8000-0000000000ba
RB=e2e00000-0000-4000-8000-0000000000bb
bgs() { # bgs <nome> <sql>: sessione da superutente in background (job pg_cron simulato)
  local name=$1 sql=$2
  ( printf "set application_name = '%s';\n%s\n" "$name" "$sql" \
      | pgsql -d "$DB" -A -t -v ON_ERROR_STOP=1 -v VERBOSITY=verbose -f - >"$TMPD/$name.out" 2>"$TMPD/$name.err"
    echo $? >"$TMPD/$name.rc" ) &
  BGPID[$name]=$!
}
# frammento: la sessione aspetta (max ~30 s) che il test scriva il segnale <nome> in e2e_r.flag
wait_flag() { printf "do \$\$ begin for i in 1..1500 loop exit when exists (select 1 from e2e_r.flag where name = '%s'); perform pg_sleep(0.02); end loop; end \$\$;\n" "$1"; }
# cancello: <nome> lock consultivo <id> <sessione1> <sessione2>; tiene chiuso finché entrambe aspettano
gate() {
  ( printf "set application_name = '%s';\nselect pg_advisory_lock(%s);\ndo \$\$ begin for i in 1..1500 loop exit when (select count(*) from pg_stat_activity where application_name in ('%s','%s') and wait_event = 'advisory') = 2; perform pg_sleep(0.02); perform pg_stat_clear_snapshot(); end loop; end \$\$;\nselect (select count(*) from pg_stat_activity where application_name in ('%s','%s') and wait_event = 'advisory') = 2;\nselect pg_advisory_unlock(%s);\n" "$1" "$2" "$3" "$4" "$3" "$4" "$2" \
      | pgsql -d "$DB" -A -t -v ON_ERROR_STOP=1 -f - >"$TMPD/$1.out" 2>&1 ) &
  GATE=$!
}
sq "create schema e2e_r; create table e2e_r.flag (name text primary key);
    grant usage on schema e2e_r to authenticated; grant select on e2e_r.flag to authenticated;
    insert into auth.users (id, email, raw_user_meta_data) values
      ('$CUST_R', 'cliente-r@e2e.invalid', '{\"full_name\":\"Cliente Erre\"}'), ('$RA', 'rider-a@e2e.invalid', '{}'), ('$RB', 'rider-b@e2e.invalid', '{}');
    update public.profiles set role = 'rider', location_id = '$LEQUILE' where id in ('$RA', '$RB');
    -- FIXTURE: Lequile senza altri rider in turno né altre consegne libere (conteggi esatti)
    update public.rider_shifts set ended_at = now() where ended_at is null;
    update public.orders set status = 'annullato' where type = 'delivery' and status = 'pronto';"
ok_rc "(r) fixture: rider A e B, cliente, Lequile senza altri turni né consegne libere"
for R in "$RA" "$RB"; do
  aq authenticated "$R" "select public.register_push_token('e2e-tok-${R: -2}', 'android', 'rider');"; ok_rc "(r) rider ${R: -2}: token rider"
  aq authenticated "$R" "select public.start_shift() is not null;"; eq_out "(r) rider ${R: -2}: apre il turno" t
done
po_rider "$CUST_R" e2e00000-0000-4000-8000-000000000f01; ok_rc "(r) ordine 1 in consegna"; ORR1="$OUT"
to_ready "$ORR1"; ok_rc "(r) ordine 1 pronto"
sq "select (ready_at = (select max(at) from (select now() as at) x) or ready_at > now() - interval '1 minute')::text from public.orders where id = '$ORR1'"
eq_out "(r) ready_at impostata al passaggio a pronto" true
aq authenticated "$RA" "select string_agg(k, ',' order by k) from public.available_deliveries() d, jsonb_object_keys(to_jsonb(d)) k where d.id = '$ORR1';"
eq_out "(r) elenco: solo le chiavi del contratto (niente coordinate)" "address,customer_name,id,items_count,promised_time,ready_at,requested_time,total"
aq authenticated "$RA" "select count(*) from public.available_deliveries() d where to_jsonb(d)::text ~ '(40\\.3051|18\\.1342|9990001|Interno|resto|@)';"
eq_out "(r) elenco senza coordinate, telefono, note, email" 0

# --- rinvii: due esecuzioni del job nello stesso istante (cancello) -> una sola serie di righe
sq "update public.orders set ready_at = now() - interval '60 seconds', rider_alert_at = null where id = '$ORR1'"
gate gate_r1 4244 job_a job_b
until_true "(r) rinvii: cancello chiuso" "select exists (select 1 from pg_locks where locktype = 'advisory' and objid = 4244 and granted)"
bgs job_a "select pg_advisory_lock_shared(4244); select public.enqueue_unclaimed_delivery_reminders(public.unclaimed_reminder_seconds(), 2);"
bgs job_b "select pg_advisory_lock_shared(4244); select public.enqueue_unclaimed_delivery_reminders(public.unclaimed_reminder_seconds(), 2);"
wait "$GATE"; eq "(r) rinvii: le due esecuzioni erano ferme al cancello" t "$(sed -n 2p "$TMPD/gate_r1.out")"
bgwait job_a; JA="$(printf '%s\n' "$OUT" | tail -n 1)"; RCA=$RC
bgwait job_b; JB="$(printf '%s\n' "$OUT" | tail -n 1)"; RCB=$RC
eq "(r) rinvii: entrambe senza errori, la consegna contata una sola volta" "0|0|1" "$RCA|$RCB|$((JA + JB))"
sq "select string_agg(right(user_id::text, 2) || ':' || n, ',' order by 1) from (select user_id, count(*) n from public.notifications_outbox
     where kind = 'delivery_waiting' and payload ->> 'order_id' = '$ORR1' group by user_id) s"
eq_out "(r) rinvii: una riga per rider in turno, nessun doppione" "ba:1,bb:1"
sq "select payload - 'order_id' from public.notifications_outbox where kind = 'delivery_waiting' and payload ->> 'order_id' = '$ORR1' limit 1"
eq_out "(r) rinvio: solo sede e minuti (nessun dato personale)" "{\"location_id\": \"$LEQUILE\", \"minutes_waiting\": 1}"
aq service_role "" "select public.enqueue_unclaimed_delivery_reminders();"; err "(r) service_role non esegue i rinvii" 42501 "permission denied for function enqueue_unclaimed_delivery_reminders"
aq authenticated "$RA" "select public.close_stale_shifts();"; err "(r) un rider non esegue la chiusura dei turni" 42501 "permission denied for function close_stale_shifts"

# --- skip locked: una riga d'ordine bloccata non ferma il job (nessuna attesa), viene ripresa dopo
sq "update public.orders set rider_alert_at = now() - interval '60 seconds' where id = '$ORR1'"
bgs hold_r1 "begin; select 1 from public.orders where id = '$ORR1' for update;
$(wait_flag go_r1)
commit;"
until_true "(r) skip locked: la riga dell'ordine è bloccata da un'altra sessione" \
  "select exists (select 1 from pg_stat_activity where application_name = 'hold_r1' and state = 'active' and query ~ 'for i in')"
sq "set lock_timeout = '5s'; select public.enqueue_unclaimed_delivery_reminders(public.unclaimed_reminder_seconds(), 2);"
eq_out "(r) skip locked: il job salta la riga bloccata senza aspettare" 0
sq "insert into e2e_r.flag values ('go_r1')"; bgwait hold_r1; ok_rc "(r) skip locked: la sessione che bloccava conclude"
sq "select public.enqueue_unclaimed_delivery_reminders(public.unclaimed_reminder_seconds(), 2);"; eq_out "(r) skip locked: al giro dopo la consegna è avvisata" 1

# --- presa contesa: A e B toccano insieme, una sola vince
gate gate_r2 4245 claim_a claim_b
until_true "(r) presa: cancello chiuso" "select exists (select 1 from pg_locks where locktype = 'advisory' and objid = 4245 and granted)"
bgq claim_a "$RA" "select pg_advisory_lock_shared(4245); select public.claim_delivery('$ORR1');"
bgq claim_b "$RB" "select pg_advisory_lock_shared(4245); select public.claim_delivery('$ORR1');"
wait "$GATE"; eq "(r) presa: A e B erano fermi al cancello" t "$(sed -n 2p "$TMPD/gate_r2.out")"
bgwait claim_a; RC_A=$RC; ERR_A=$ERR
bgwait claim_b; RC_B=$RC; ERR_B=$ERR
if { [ "$RC_A" -eq 0 ] && [ "$RC_B" -ne 0 ] && printf '%s' "$ERR_B" | grep -q 'P0001: already_claimed'; } \
   || { [ "$RC_B" -eq 0 ] && [ "$RC_A" -ne 0 ] && printf '%s' "$ERR_A" | grep -q 'P0001: already_claimed'; }; then
  pass "(r) presa: esattamente un vincitore, l'altro riceve already_claimed"
else fail "(r) presa: esattamente un vincitore" "A: rc=$RC_A $ERR_A | B: rc=$RC_B $ERR_B"; fi
if [ "$RC_A" -eq 0 ]; then W=$RA; L=$RB; else W=$RB; L=$RA; fi
aq authenticated "$W" "select id || '|' || status || '|' || customer_name || '|' || phone || '|' || address_notes || '|' || dest_lat || '|' || jsonb_array_length(items) from public.my_deliveries();"
eq_out "(r) my_deliveries del vincitore: dati per la consegna" "$ORR1|in_consegna|Anna Verdi|333 9990001|Interno 3, citofono Verdi|40.3051|2"
aq authenticated "$W" "select count(*) from public.my_deliveries() d where to_jsonb(d)::text ~ '(resto|cliente-r@|$CUST_R)';"
eq_out "(r) my_deliveries: niente nota per la cucina, email, user_id" 0
aq authenticated "$W" "select count(*) from public.orders;"; eq_out "(r) il vincitore non legge orders direttamente" 0
aq authenticated "$L" "select count(*) from public.my_deliveries();"; eq_out "(r) my_deliveries dell'altro rider: vuoto" 0
aq authenticated "$STAFF_LEQ" "select count(*) from public.my_deliveries();"; eq_out "(r) my_deliveries dello staff: vuoto" 0
aq authenticated "$CUST_R" "select count(*) from public.my_deliveries();"; eq_out "(r) my_deliveries del cliente: vuoto" 0
aq anon "" "select count(*) from public.my_deliveries();"; err "(r) anon: my_deliveries negato" 42501 "permission denied for function my_deliveries"
sq "update public.orders set rider_alert_at = now() - interval '10 minutes' where id = '$ORR1';
    select count(*) from public.notifications_outbox where kind = 'delivery_waiting' and payload ->> 'order_id' = '$ORR1'"; NDW="$OUT"
sq "select public.enqueue_unclaimed_delivery_reminders();
    select count(*) - $NDW from public.notifications_outbox where kind = 'delivery_waiting' and payload ->> 'order_id' = '$ORR1'"
eq_last "(r) consegna presa: i rinvii si fermano" 0
aq authenticated "$W" "select public.push_location('$ORR1', 40.31, 18.14, 10, 0, 3);"; ok_rc "(r) il vincitore invia la posizione"
aq authenticated "$W" "select public.complete_delivery('$ORR1', 'cash');"; ok_rc "(r) il vincitore consegna: contanti"
aq authenticated "$W" "select status || '|' || paid_with || '|' || (delivered_at is not null) from public.my_deliveries() where id = '$ORR1';"
eq_out "(r) my_deliveries: consegna conclusa con contanti" "completato|cash|true"
sq "select count(*) from public.rider_locations where order_id = '$ORR1'"; eq_out "(r) posizione cancellata a consegna conclusa" 0
aq authenticated "$W" "select r ->> 'deliveries' || '|' || (r ->> 'cash_total') || '|' || (r ->> 'pos_total') from (select public.shift_report_summary(s.id) r from public.rider_shifts s where s.rider_id = '$W' and s.ended_at is null) x;"
eq_out "(r) report del turno: una consegna, 12.50 in contanti" "1|12.50|0.00"

# --- turno dimenticato: presa in corso (FOR SHARE del turno) contro close_stale_shifts -> saltato
po_rider "$CUST_R" e2e00000-0000-4000-8000-000000000f02; ok_rc "(r) ordine 2 in consegna"; ORR2="$OUT"
to_ready "$ORR2"; ok_rc "(r) ordine 2 pronto"
sq "update public.rider_shifts set started_at = now() - interval '15 hours' where rider_id = '$L' and ended_at is null"; ok_rc "(r) fixture: turno di L aperto da 15 ore"
bgq hold_claim "$L" "begin;
select public.claim_delivery('$ORR2');
$(wait_flag go_r2)
commit;"
until_true "(r) turni: la presa di L è in corso (turno tenuto FOR SHARE)" \
  "select exists (select 1 from pg_stat_activity where application_name = 'hold_claim' and state = 'active' and query ~ 'for i in')"
sq "set lock_timeout = '5s'; select public.close_stale_shifts();"; eq_out "(r) turni: la chiusura automatica salta il turno bloccato senza aspettare" 0
sq "select count(*) from public.rider_shifts where rider_id = '$L' and ended_at is null"; eq_out "(r) turni: il turno di L resta aperto" 1
sq "insert into e2e_r.flag values ('go_r2')"; bgwait hold_claim; ok_rc "(r) turni: la presa di L va a buon fine"
sq "select public.close_stale_shifts();"; eq_out "(r) turni: con una consegna in corso il turno non si chiude" 0
aq authenticated "$L" "select public.complete_delivery('$ORR2', 'pos');"; ok_rc "(r) L consegna con POS"
sq "select public.close_stale_shifts();"; eq_out "(r) turni: consegna conclusa, il turno dimenticato si chiude" 1
aq authenticated "$L" "select * from public.available_deliveries();"; err "(r) L non è più in turno" P0001 not_in_shift

# --- verso opposto: chiusura automatica tenuta aperta contro una presa -> not_in_shift
po_rider "$CUST_R" e2e00000-0000-4000-8000-000000000f03; ok_rc "(r) ordine 3 in consegna"; ORR3="$OUT"
to_ready "$ORR3"; ok_rc "(r) ordine 3 pronto"
sq "update public.rider_shifts set started_at = now() - interval '15 hours' where rider_id = '$W' and ended_at is null"; ok_rc "(r) fixture: turno di W aperto da 15 ore"
bgs hold_close "begin;
select public.close_stale_shifts();
$(hold_until_waiting claim_w)
commit;"
until_true "(r) turni: la chiusura automatica del turno di W è in corso" \
  "select exists (select 1 from pg_stat_activity where application_name = 'hold_close' and state = 'active' and query ~ 'pg_sleep|for i in')"
bgq claim_w "$W" "select public.claim_delivery('$ORR3');"
bgwait hold_close; eq_last "(r) turni: la presa ha aspettato la chiusura" t
bgwait claim_w; err "(r) turni: poi la presa trova il turno chiuso" P0001 not_in_shift
sq "select status || '|' || coalesce(rider_id::text, 'null') from public.orders where id = '$ORR3'"; eq_out "(r) turni: l'ordine 3 resta libero" "pronto|null"
sq "drop schema e2e_r cascade"

# --------------------------------------------------------------------------------------------
# (s) ordine a sede chiusa (0032): nessun avviso allo staff finché è chiusa, new_order una volta
#     sola all'apertura anche con due giri del job insieme. Apertura simulata cambiando gli orari.
# --------------------------------------------------------------------------------------------
CUST_S=e2e00000-0000-4000-8000-0000000000d9
sq "insert into auth.users (id, email, raw_user_meta_data) values ('$CUST_S', 'cliente-s@e2e.invalid', '{\"full_name\":\"Sara Notte\"}');
update public.orders set status = 'annullato' where status = 'nuovo';
-- FIXTURE: Lequile apre domani alle 18:00 (ora di Roma), chiusa adesso; nessun orario di consegna
update public.locations set delivery_hours = null, opening_hours = jsonb_build_object(
  (array['mon','tue','wed','thu','fri','sat','sun'])[extract(isodow from (now() at time zone 'Europe/Rome')::date + 1)::int], '[[\"18:00\",\"23:30\"]]'::jsonb) where id = '$LEQUILE';"
ok_rc "(s) fixture: Lequile chiusa, apre domani alle 18:00"
sq "select ((now() at time zone 'Europe/Rome')::date + 1 + time '18:00') at time zone 'Europe/Rome'"; OPENS="$OUT"
s_po() { aq authenticated "$CUST_S" "select public.place_order('$1','$LEQUILE','pickup','$2',$3,'333 1112223',null,null,null,'[{\"product_id\":\"$P_FRIES\",\"quantity\":1}]'::jsonb);"; }
s_po e2e00000-0000-4000-8000-000000000f11 asap null; err "(s) asap senza conferma dell'apertura" P0001 location_closed
s_po e2e00000-0000-4000-8000-000000000f11 scheduled "'$OPENS'"; err "(s) orario all'apertura esatta" P0001 invalid_time
s_po e2e00000-0000-4000-8000-000000000f11 asap "'$OPENS'"; ok_rc "(s) «appena aprite»: ordine inviato"; OS1="$OUT"
s_po e2e00000-0000-4000-8000-000000000f12 scheduled "'$OPENS'::timestamptz + interval '1 hour'"; ok_rc "(s) ordine per le 19:00 di domani"; OS2="$OUT"
s_po e2e00000-0000-4000-8000-000000000f13 asap "'$OPENS'"; ok_rc "(s) terzo ordine"; OS3="$OUT"
aq authenticated "$CUST_S" "select public.cancel_order('$OS3');"; ok_rc "(s) il cliente annulla prima dell'apertura"
aq authenticated "$CUST_S" "select status || '|' || (opens_at = '$OPENS'::timestamptz) from public.my_order('$OS1');"; eq_out "(s) il cliente vede l'ordine in attesa e l'apertura" "nuovo|true"
sq "update public.orders set created_at = now() - interval '2 hours' where id in ('$OS1','$OS2','$OS3');
    select public.enqueue_unseen_order_reminders_seconds(10, 2);"; eq_last "(s) sede chiusa: il job non avvisa" 0
SQL_S="from public.notifications_outbox where app = 'staff' and payload ->> 'order_id' in ('$OS1','$OS2','$OS3')"
sq "select count(*) $SQL_S"; eq_out "(s) sede chiusa: nessun avviso allo staff" 0
sq "select string_agg(distinct payload ->> 'outside_hours', ',') || '|' || count(*) from public.notifications_outbox where kind = 'order_received' and user_id = '$CUST_S'"
eq_out "(s) il cliente riceve la conferma «fuori orario»" "true|3"
sq "update public.locations set opening_hours = '$ALWAYS_OPEN'::jsonb where id = '$LEQUILE'"; ok_rc "(s) la sede apre"
pgsql -d "$DB" -A -t -c "select public.enqueue_unseen_order_reminders_seconds(10, 2)" >/dev/null 2>&1 & JS1=$!
pgsql -d "$DB" -A -t -c "select public.enqueue_unseen_order_reminders_seconds(10, 2)" >/dev/null 2>&1 & JS2=$!
wait "$JS1"; RCA=$?; wait "$JS2"; RCB=$?
eq "(s) due giri del job insieme senza errori" "0|0" "$RCA|$RCB"
sq "select string_agg(k || ':' || n, ',' order by k) from (select kind || '-' || case payload ->> 'order_id' when '$OS1' then 1 when '$OS2' then 2 else 3 end k, count(*) n $SQL_S group by 1) x"
eq_out "(s) apertura: un new_order per destinatario (staff e admin), niente per l'annullato" "new_order-1:2,new_order-2:2"

# --------------------------------------------------------------------------------------------
echo
echo "Risultato: $PASS asserzioni riuscite, $FAIL fallite" | tee -a "$E2E_LOG"
if [ "$FAIL" -ne 0 ]; then
  SAVED="${E2E_LOG_DIR:-${TMPDIR:-/tmp}}/e2e-fail-$(date +%Y%m%d-%H%M%S).log"
  { cat "$E2E_LOG"
    for f in "${TMPD:-/nonexistent}"/*; do [ -f "$f" ] && { echo "=== $(basename "$f")"; cat "$f"; }; done
  } > "$SAVED"
  echo "Output completo salvato in $SAVED"
fi
rm -rf "$E2E_LOG" "${TMPD:-}"
[ "$FAIL" -eq 0 ]
