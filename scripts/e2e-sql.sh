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
pass() { PASS=$((PASS+1)); printf 'PASS  %s\n' "$1"; }
fail() { FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '      %s\n' "$2"; }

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
sq "select count(*) from public.notifications_outbox where payload::text ~* '(333|Fittizia|Citofono|@|Cliente)'"
eq_out "(c) nessun dato personale nel payload (telefono, indirizzo, nota, email, nome)" 0
sq "select (last_alert_at is not null)::text from public.orders where id='$O1'"; eq_out "(c) last_alert_at impostato dall'accodamento" true

aq service_role "" "select count(*) || '|' || min(attempts) || '|' || max(attempts) from public.claim_outbox_batch(50);"
eq_out "(c) claim_outbox_batch (service_role) restituisce 2 righe con attempts=1" "2|1|1"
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
sq "select string_agg(kind || ':' || app || ':' || user_id::text, ',') from public.notifications_outbox where user_id='$CUST' and payload->>'order_id'='$O1'"
eq_out "(d) esattamente una riga order_accepted per il cliente (app customer)" "order_accepted:customer:$CUST"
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
echo
echo "Risultato: $PASS asserzioni riuscite, $FAIL fallite"
[ "$FAIL" -eq 0 ]
