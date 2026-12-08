# Fase 1 — Backend e pannello admin: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

> **IMPORTANT — leggere prima:** `docs/superpowers/decisions.md` contiene le decisioni (rulings) prese durante la prima esecuzione di questo piano, comprese le correzioni emerse dalle revisioni. Dove il piano e `decisions.md` divergono, **vale `decisions.md`**.

**Goal:** Un backend Supabase con menu, ordini, fedeltà e avvisi Pushover, più un pannello web Flutter con cui lo staff riceve e gestisce gli ordini e l'admin gestisce menu, fedeltà e novità.

**Architecture:** Tutta la logica che tocca soldi, punti e stati vive in funzioni SQL (`security definer`) testate con pgTAP; le tabelle sono protette da Row Level Security e i client non scrivono mai direttamente su ordini e registro punti. Un'Edge Function invia gli avvisi Pushover. Il pannello è una app Flutter web che parla solo con Supabase (tabelle di menu via PostgREST, ordini via RPC e realtime).

**Tech Stack:** Supabase (Postgres, RLS, Edge Functions in Deno, pg_cron, Realtime), pgTAP, Flutter web, `supabase_flutter`, `flutter_riverpod`, `audioplayers` (go_router NON usato: vedi decisions.md).

**Spec:** `docs/superpowers/specs/2026-10-20-hamburgeria-app-design.md`

## Global Constraints

- Progetto Supabase in **regione UE**; chiavi (`PUSHOVER_TOKEN`, `PUSHOVER_USER`, in futuro FCM/iPratico) solo come secrets, mai nel repository.
- Il **totale ordine è calcolato solo dal server** sui prezzi del database; il client non può scrivere su `orders`, `order_items` o `loyalty_ledger`.
- Ruoli: `customer`, `staff` (legato a una sede), `admin`. Lo staff vede e gestisce solo gli ordini della propria sede.
- Stati ordine: `nuovo → accettato → in_preparazione → pronto → in_consegna (solo delivery) → completato`, oppure `annullato`.
- Orario: `time_mode` ∈ {`scheduled`,`asap`}. Un ordine `asap` **non può** diventare `accettato` senza `promised_time`. `scheduled` conferma `requested_time` (modificabile dallo staff, con notifica).
- Telefono obbligatorio sull'ordine; indirizzo obbligatorio se `delivery`; telefono, email e indirizzo sono copiati sull'ordine.
- Togliere un ingrediente è gratis e consentito solo se `removable`. Le aggiunte rispettano `min`/`max` del gruppo.
- Punti accreditati solo al passaggio a `completato`; riscatto = riga a prezzo 0 + movimento negativo nel registro; annullo ripristina i punti riscattati.
- Ordini consentiti solo se `locations.orders_enabled` (Lecce `false`, Lequile `true`).
- Idempotenza: `place_order` con la stessa `p_idempotency_key` restituisce lo stesso ordine.
- Nomi di stati, ruoli e campi in snake_case inglese nel codice; testi UI del pannello in italiano.

## Review Focus

1. Un cliente che fa `UPDATE` diretto sul proprio ordine (stato, totale, `promised_time`) via API → negato.
2. Staff di Lecce che legge o accetta un ordine di Lequile → negato.
3. Ordine su sede con `orders_enabled=false`, prodotto non in menu per la sede o non disponibile → rifiutato con errore chiaro.
4. Ingrediente non rimovibile tolto, opzione di un altro prodotto, gruppo oltre `max` o sotto `min` → rifiutato.
5. Completare due volte o annullare un ordine già `completato` → nessun doppio accredito/storno di punti.
6. `promised_time` nel passato, o `requested_time` fuori orario o troppo vicino → rifiutato.

---

## File Structure

```
supabase/
  config.toml
  migrations/
    0001_menu.sql            # sedi, categorie, prodotti, opzioni, ingredienti + RLS
    0002_profiles_roles.sql  # profiles, enum ruoli, is_admin(), staff_location()
    0003_orders.sql          # orders, order_items, outbox, place_order()
    0004_order_workflow.sql  # accept_order(), set_order_status(), cancel_order()
    0005_loyalty.sql         # rules, rewards, ledger, accrual/redeem/reversal
    0006_news_push.sql       # news, push_tokens
    0007_alerts.sql          # unseen_orders() + cron reminder (guardato)
  tests/                     # pgTAP: 01_menu.sql ... 06_news_push.sql
  functions/
    _shared/pushover.ts      # sendPushover(), formatOrderMessage()
    notify-order/index.ts
    remind-unseen-orders/index.ts
  seed.sql                   # Lecce, Lequile, categorie e menu di esempio
apps/admin/                  # Flutter web
  lib/main.dart
  lib/core/supabase_client.dart
  lib/auth/{auth_gate.dart,login_page.dart,role_provider.dart}
  lib/orders/{order_models.dart,orders_repository.dart,orders_page.dart,
              accept_order_dialog.dart,new_order_alert.dart}
  lib/menu/{menu_repository.dart,menu_page.dart,product_editor.dart}
  lib/loyalty/{loyalty_repository.dart,loyalty_page.dart}
  lib/news/{news_repository.dart,news_page.dart}
  test/...
README.md                    # setup, secrets, deploy
```

---

### Task 1: Scaffold e strumenti

**Files:**
- Create: `supabase/config.toml` (via `supabase init`), `apps/admin/` (via `flutter create`), `README.md`, `.gitignore`

**Interfaces:**
- Produces: comandi `supabase start`, `supabase test db`, `supabase functions serve`, `flutter test` funzionanti in locale.

- [ ] **Step 1:** Verifica gli strumenti: `supabase --version`, `docker --version`, `flutter --version`, `deno --version`. Se manca qualcosa, fermati e segnalalo all'utente con il comando di installazione.
- [ ] **Step 2:** Esegui `supabase init` nella radice e `flutter create --platforms=web apps/admin`. Aggiungi dipendenze in `apps/admin/pubspec.yaml`: `supabase_flutter`, `flutter_riverpod`, `go_router`, `audioplayers`; dev: `mocktail`.
- [ ] **Step 3:** `.gitignore` per `.env*`, `supabase/.temp`, `build/`; `README.md` con i comandi di sviluppo e l'elenco dei secrets (`PUSHOVER_TOKEN`, `PUSHOVER_USER`).
- [ ] **Step 4:** Verifica: `supabase start` termina senza errori e `flutter test` in `apps/admin` passa (test di default o rimosso).
- [ ] **Step 5:** Commit `chore: scaffold supabase and flutter admin`.

---

### Task 2: Schema del menu e RLS

**Files:**
- Create: `supabase/migrations/0001_menu.sql`, `supabase/tests/01_menu.sql`

**Interfaces:**
- Produces: tabelle `locations(id, name, address, opening_hours jsonb, orders_enabled bool, delivery_fee numeric, min_lead_minutes int default 30)`, `categories(id, name, sort_order)`, `products(id, category_id, name, description, image_url, base_price numeric, available bool)`, `location_products(location_id, product_id, price_override numeric null, available bool)`, `option_groups(id, product_id, name, min_select int, max_select int)`, `options(id, group_id, name, extra_price numeric, available bool)`, `product_ingredients(id, product_id, name, removable bool)`.
  `opening_hours` ha forma `{"mon":[["12:00","15:00"],["19:00","23:30"]], ...}` (chiavi `mon..sun`, orari locali Europe/Rome).

- [ ] **Step 1: Test pgTAP** `01_menu.sql`: (a) un utente anonimo può `select` da `products` e `location_products`; (b) un `insert` in `products` come anonimo o come `customer` fallisce con `42501`; (c) `has_table` per le sette tabelle.
- [ ] **Step 2:** `supabase test db` → FAIL (tabelle assenti).
- [ ] **Step 3:** Scrivi la migrazione con le tabelle sopra, vincoli (`base_price >= 0`, `min_select <= max_select`) e RLS: lettura pubblica, scrittura riservata a `is_admin()` (la funzione arriva nel Task 3: qui dichiarala come stub `create function public.is_admin() returns boolean language sql as $$ select false $$;` e sostituiscila nel Task 3 con `create or replace`).
- [ ] **Step 4:** `supabase test db` → PASS.
- [ ] **Step 5:** Commit `feat(db): menu schema with rls`.

---

### Task 3: Profili e ruoli

**Files:**
- Create: `supabase/migrations/0002_profiles_roles.sql`, `supabase/tests/02_roles.sql`

**Interfaces:**
- Consumes: `locations`.
- Produces: enum `user_role('customer','staff','admin')`; tabella `profiles(id uuid pk references auth.users, full_name, phone, email, role user_role default 'customer', location_id uuid null)`; `public.is_admin() returns boolean`; `public.staff_location() returns uuid` (null se l'utente non è staff); trigger che crea il profilo alla registrazione.

- [ ] **Step 1: Test pgTAP:** (a) alla creazione di un utente in `auth.users` esiste un `profiles` con ruolo `customer`; (b) un `customer` che esegue `update profiles set role='admin'` sul proprio profilo non cambia nulla (RLS o `with check`); (c) `is_admin()` è `true` solo per un profilo `admin`; (d) `staff_location()` restituisce la sede dello staff e `null` per un cliente.
- [ ] **Step 2:** FAIL. **Step 3:** Implementa migrazione e trigger `handle_new_user`; il cliente può aggiornare solo `full_name` e `phone`; il ruolo si cambia solo con service role. Sostituisci lo stub di `is_admin()`.
- [ ] **Step 4:** `supabase test db` → PASS (anche `01_menu.sql`).
- [ ] **Step 5:** Commit `feat(db): profiles and roles`.

---

### Task 4: Ordini e `place_order`

**Files:**
- Create: `supabase/migrations/0003_orders.sql`, `supabase/tests/03_place_order.sql`

**Interfaces:**
- Consumes: menu, `is_admin()`, `staff_location()`.
- Produces: enum `order_type('delivery','pickup')`, `time_mode('scheduled','asap')`, `order_status('nuovo','accettato','in_preparazione','pronto','in_consegna','completato','annullato')`; tabelle `orders(id, idempotency_key uuid unique, user_id, location_id, type, time_mode, requested_time, promised_time, status, subtotal, delivery_fee, total, phone, email, address, note, created_at, last_alert_at)`, `order_items(id, order_id, product_id, product_name, quantity, unit_price, addons jsonb, removed_ingredients jsonb, is_reward bool default false)`, `notifications_outbox(id, user_id, kind text, payload jsonb, created_at, sent_at)`;
  `place_order(p_idempotency_key uuid, p_location_id uuid, p_type order_type, p_time_mode time_mode, p_requested_time timestamptz, p_phone text, p_email text, p_address text, p_note text, p_items jsonb, p_reward_id uuid default null) returns uuid`.
  `p_items` = `[{"product_id":uuid,"quantity":int,"option_ids":[uuid],"removed_ingredient_ids":[uuid]}]`.
  RLS: il cliente legge solo i propri ordini e righe; lo staff solo quelli di `staff_location()`; l'admin tutto; **nessuna** policy di insert/update/delete per i client.

- [ ] **Step 1: Test pgTAP** `03_place_order.sql`, con fixture di una sede abilitata (Lequile), una disabilitata (Lecce) e un panino con gruppo "Extra" (max 2, bacon +1,50, uovo +1,00) e ingredienti cipolla (removable) e pane (non removable). Casi:
  - `total` = base 8,00 + bacon 1,50 + uovo 1,00 + consegna 2,00 = `12.50` per un delivery con due extra;
  - stessa `p_idempotency_key` due volte → stesso `id`, una sola riga in `orders`;
  - sede con `orders_enabled=false` → errore `orders_disabled`;
  - prodotto fuori da `location_products` o `available=false` → errore `product_unavailable`;
  - ingrediente `pane` tolto → errore `ingredient_not_removable`; cipolla tolta → ok, prezzo invariato;
  - 3 extra su `max_select=2` → `option_limit`; opzione di un altro prodotto → `invalid_option`;
  - `delivery` senza `p_address` → `address_required`; telefono vuoto → `phone_required`;
  - `scheduled` con `requested_time` nel passato, prima di `now() + min_lead_minutes`, o fuori da `opening_hours` → `invalid_time`; `asap` con `requested_time` valorizzato viene ignorato (salvato `null`);
  - **(Review Focus 1)** come `customer`, `update orders set total=0` e `update orders set status='completato'` non modificano righe (0 righe) e `insert into orders` fallisce `42501`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementa migrazione e `place_order` come `security definer` con `set search_path = public`; legge `auth.uid()`; errori con `raise exception using errcode = 'P0001', message = '<codice>'`. Lo stato iniziale è `nuovo`. Le righe salvano nome prodotto e prezzo al momento dell'ordine. Il riscatto (`p_reward_id`) viene gestito nel Task 6: per ora il parametro è accettato e, se non nullo, solleva `reward_not_supported`.
- [ ] **Step 4:** `supabase test db` → PASS. **Step 5:** Commit `feat(db): orders and place_order`.

---

### Task 5: Workflow degli ordini

**Files:**
- Create: `supabase/migrations/0004_order_workflow.sql`, `supabase/tests/04_workflow.sql`

**Interfaces:**
- Consumes: `orders`, `notifications_outbox`.
- Produces: `accept_order(p_order_id uuid, p_promised_time timestamptz default null) returns void`; `set_order_status(p_order_id uuid, p_status order_status) returns void`; `cancel_order(p_order_id uuid) returns void`; `set_promised_time(p_order_id uuid, p_promised_time timestamptz) returns void`.
  Autorizzati: staff della sede dell'ordine e admin. Il cliente può chiamare solo `cancel_order` sul proprio ordine e solo se `nuovo`.
  Transizioni valide: `nuovo→accettato→in_preparazione→pronto→(in_consegna se delivery)→completato`; `annullato` da qualunque stato tranne `completato`.

- [ ] **Step 1: Test pgTAP:**
  - `asap` accettato senza `p_promised_time` → errore `promised_time_required`; con orario nel passato → `invalid_time`; con orario valido → stato `accettato`, `promised_time` salvato e una riga in `notifications_outbox` con `kind='order_accepted'` e `payload->>'promised_time'`;
  - `scheduled` accettato senza orario → `promised_time` = `requested_time`; con orario diverso → outbox `kind='order_time_changed'`;
  - `set_promised_time` su ordine accettato → nuova riga outbox `order_time_changed`;
  - salto di stato (`nuovo→pronto`) → `invalid_transition`; `pickup` verso `in_consegna` → `invalid_transition`;
  - **(Review Focus 2)** staff con `location_id` di Lecce che accetta un ordine di Lequile → errore `forbidden`, e `select` su quell'ordine restituisce 0 righe;
  - cliente: `cancel_order` su proprio ordine `nuovo` ok; su ordine `accettato` → `forbidden`; su ordine di un altro cliente → `forbidden`;
  - ogni cambio di stato scrive `notifications_outbox` con `kind='order_status'` e lo stato nel payload; accettare due volte lo stesso ordine → `invalid_transition` (nessuna seconda notifica).
- [ ] **Step 2:** FAIL. **Step 3:** Implementa con `select ... for update` sull'ordine per evitare race tra due membri dello staff. **Step 4:** PASS. **Step 5:** Commit `feat(db): order workflow`.

---

### Task 6: Fedeltà

**Files:**
- Create: `supabase/migrations/0005_loyalty.sql`, `supabase/tests/05_loyalty.sql`
- Modify: `supabase/migrations/0003_orders.sql` non va toccata: aggiorna `place_order` con `create or replace` in questa migrazione per gestire `p_reward_id`.

**Interfaces:**
- Consumes: `orders`, `order_items`, `set_order_status`, `cancel_order`.
- Produces: tabelle `loyalty_rules(id, mode text check in ('per_euro','per_item'), points_per_unit numeric, category_ids uuid[] null, active bool)` (al massimo una regola attiva), `rewards(id, name, points_cost int, active bool)`, `loyalty_ledger(id, user_id, order_id null, delta int, reason text, created_at)`; `loyalty_balance(p_user uuid) returns int`; `place_order` accetta `p_reward_id`: aggiunge riga con `is_reward=true`, `unit_price=0` e movimento `delta=-points_cost`.
  Accredito: `per_euro` → `floor(subtotale righe valide × points_per_unit)`; `per_item` → `sum(quantity) × points_per_unit` sulle righe delle categorie ammesse (tutte se `category_ids` è null); le righe `is_reward` non generano punti.

- [ ] **Step 1: Test pgTAP:**
  - regola `per_euro` 1 punto/euro, ordine da 12,50 con subtotale 10,50 → al `completato` accredito `10` punti (arrotondamento per difetto);
  - regola `per_item` 5 punti/panino, 2 panini + 1 contorno con `category_ids` = [panini] → `10` punti;
  - nessuna regola attiva → nessun movimento;
  - riscatto con saldo insufficiente → errore `insufficient_points`; con saldo sufficiente → riga a prezzo 0, saldo ridotto di `points_cost`;
  - **(Review Focus 5)** `completato` applicato due volte (o transizione ripetuta) → un solo accredito; `cancel_order`/annullo su ordine `completato` → `invalid_transition`; annullo di ordine con premio → movimento di storno `+points_cost`, ripetuto due volte non raddoppia (`reason='reward_refund'` unico per ordine);
  - cliente legge solo il proprio registro; nessuna policy di scrittura per i client; solo admin gestisce `loyalty_rules` e `rewards`, lettura di `rewards` attivi pubblica.
- [ ] **Step 2:** FAIL. **Step 3:** Implementa; l'accredito è chiamato da `set_order_status` quando il nuovo stato è `completato`, con vincolo `unique (order_id, reason)` sul registro per rendere idempotenti accredito e storno. **Step 4:** PASS (tutta la suite). **Step 5:** Commit `feat(db): loyalty`.

---

### Task 7: Novità e token push

**Files:**
- Create: `supabase/migrations/0006_news_push.sql`, `supabase/tests/06_news_push.sql`

**Interfaces:**
- Produces: `news(id, title, body, image_url, location_id null, published_at, created_at)`; `push_tokens(id, user_id, token unique, platform, marketing_consent bool, created_at)`.

- [ ] **Step 1: Test pgTAP:** lettura pubblica delle `news` con `published_at <= now()`; scrittura solo admin; un cliente inserisce/legge/cancella solo i propri `push_tokens`, non quelli altrui.
- [ ] **Step 2:** FAIL. **Step 3:** Implementa con RLS. **Step 4:** PASS. **Step 5:** Commit `feat(db): news and push tokens`.

---

### Task 8: Avvisi Pushover — **SOSTITUITO** (vedi `decisions.md` §9: invio FCM all'app di gestione; Pushover eliminato)

**Files:**
- Create: `supabase/functions/_shared/pushover.ts`, `supabase/functions/notify-order/index.ts`, `supabase/functions/remind-unseen-orders/index.ts`, `supabase/functions/_shared/pushover_test.ts`, `supabase/migrations/0007_alerts.sql`

**Interfaces:**
- Consumes: `orders`, `order_items`.
- Produces: `formatOrderMessage(order: OrderForAlert): string` e `sendPushover(msg: {title: string; message: string; priority?: 0 | 1 | 2}, fetchFn?: typeof fetch): Promise<void>` (POST a `https://api.pushover.net/1/messages.json` con `token`, `user`, `title`, `message`, `priority`); Edge Function `notify-order` chiamata da un database webhook su `insert` in `orders`; Edge Function `remind-unseen-orders` chiamata da `pg_cron` ogni minuto, che rinvia l'avviso per ordini `nuovo` con `last_alert_at` più vecchio di `UNSEEN_REMINDER_MINUTES` (default `5`, variabile d'ambiente).
  `OrderForAlert` = `{id, type, time_mode, requested_time, phone, address, note, items: {product_name, quantity, addons: {name, price}[], removed_ingredients: string[]}[]}`.

- [ ] **Step 1: Test Deno** `pushover_test.ts`:
  - `formatOrderMessage` produce `1× Bacon Burger — SENZA cipolla, salsa BBQ — CON uovo (+€1,00), bacon extra (+€1,50)` per l'esempio della spec;
  - un ordine `asap` contiene la riga `ORARIO: PRIMA POSSIBILE — indicare orario`; uno `scheduled` contiene `ORARIO: <hh:mm>`;
  - delivery include telefono e indirizzo, pickup include il telefono e `ASPORTO`;
  - il messaggio non supera 1024 caratteri (limite Pushover): oltre, tronca e aggiunge `… apri il pannello`;
  - `sendPushover` con `fetchFn` finto che risponde 500 non lancia (logga l'errore) e restituisce senza propagare (**ordine salvato comunque**).
- [ ] **Step 2:** `deno test supabase/functions` → FAIL. **Step 3:** Implementa i moduli. Le funzioni leggono `PUSHOVER_TOKEN` e `PUSHOVER_USER` da `Deno.env`. La migrazione `0007` crea il job `pg_cron` e aggiorna `last_alert_at` a ogni avviso. **Step 4:** PASS. **Step 5:** Commit `feat(functions): pushover alerts`.

---

### Task 9: Pannello — login e controllo del ruolo

**Files:**
- Create: `apps/admin/lib/core/supabase_client.dart`, `lib/auth/{role_provider.dart,login_page.dart,auth_gate.dart}`, `test/auth/auth_gate_test.dart`
- Modify: `apps/admin/lib/main.dart`

**Interfaces:**
- Produces: `enum AppRole { customer, staff, admin }`; `final currentProfileProvider = FutureProvider<Profile>` con `Profile{id, role, locationId}`; `AuthGate` che mostra `LoginPage` se non autenticato, un messaggio "Accesso non autorizzato" se `role == customer`, altrimenti la shell del pannello. URL e anon key letti da `--dart-define=SUPABASE_URL` / `SUPABASE_ANON_KEY`.

- [ ] **Step 1: Widget test:** con provider sovrascritti, `AuthGate` mostra `LoginPage` senza sessione, "Accesso non autorizzato" per `customer`, la shell per `staff` e `admin`.
- [ ] **Step 2:** `flutter test` → FAIL. **Step 3:** Implementa; login email/password via `supabase.auth.signInWithPassword`. **Step 4:** PASS. **Step 5:** Commit `feat(admin): login and role gate`.

---

### Task 10: Pannello — ordini in tempo reale

**Files:**
- Create: `lib/orders/{order_models.dart,orders_repository.dart,orders_page.dart,accept_order_dialog.dart,new_order_alert.dart}`, `test/orders/*_test.dart`

**Interfaces:**
- Consumes: RPC `accept_order`, `set_order_status`, `set_promised_time`, `cancel_order`; tabella `locations` (`orders_enabled`); realtime su `orders`.
- Produces: `abstract class OrdersRepository { Stream<List<Order>> watchOrders(); Future<void> accept(String orderId, {DateTime? promisedTime}); Future<void> setStatus(String orderId, OrderStatus status); Future<void> setPromisedTime(String orderId, DateTime time); Future<void> cancel(String orderId); Future<void> setOrdersEnabled(String locationId, bool enabled); }`; `Order`/`OrderItem` con addons e ingredienti tolti; `OrdersPage`; `AcceptOrderDialog(order)` che per `asap` richiede l'orario (pulsante "Accetta" disabilitato finché non è scelto, orario non nel passato); `NewOrderAlert` che suona (`audioplayers`) a ogni nuovo ordine `nuovo` e ripete finché ne resta uno non gestito.

- [ ] **Step 1: Widget test** con `FakeOrdersRepository`:
  - ordine `asap` → il dialogo ha "Accetta" disabilitato; scegliendo un orario valido chiama `accept(id, promisedTime: ...)`;
  - ordine `scheduled` → "Accetta" abilitato subito, mostra l'orario richiesto e permette di modificarlo;
  - la card mostra "SENZA cipolla" evidenziato e "CON uovo (+€1,00)", telefono, email, indirizzo e note;
  - gli ordini `asap` senza orario sono segnalati in cima;
  - l'interruttore "Ordini aperti" chiama `setOrdersEnabled`;
  - un nuovo ordine emesso dallo stream attiva `NewOrderAlert` (verifica con un finto player).
- [ ] **Step 2:** FAIL. **Step 3:** Implementa; lo staff vede solo la propria sede (garantito da RLS), l'admin ha un filtro per sede. **Step 4:** PASS. **Step 5:** Commit `feat(admin): realtime orders`.

---

### Task 11: Pannello — gestione del menu

**Files:**
- Create: `lib/menu/{menu_repository.dart,menu_page.dart,product_editor.dart}`, `test/menu/*_test.dart`

**Interfaces:**
- Produces: `abstract class MenuRepository { Future<List<Category>> categories(); Future<List<Product>> products(); Future<void> saveProduct(ProductDraft draft); Future<void> setAvailability({required String locationId, required String productId, required bool available}); Future<void> setLocationPrice(...); }`; `ProductDraft` con prodotto, gruppi di aggiunte (`min`, `max`, opzioni con sovrapprezzo) e ingredienti con flag `removable`; `ProductEditor`.

- [ ] **Step 1: Widget test:** l'editor impedisce di salvare con prezzo negativo o `min > max`; salva gruppi di aggiunte e ingredienti; l'interruttore di disponibilità per sede chiama `setAvailability`; l'accesso è consentito solo all'admin (lo staff vede il menu in sola lettura, con il solo interruttore "esaurito").
- [ ] **Step 2:** FAIL. **Step 3:** Implementa. **Step 4:** PASS. **Step 5:** Commit `feat(admin): menu management`.

---

### Task 12: Pannello — fedeltà e novità

**Files:**
- Create: `lib/loyalty/{loyalty_repository.dart,loyalty_page.dart}`, `lib/news/{news_repository.dart,news_page.dart}`, `test/loyalty/*_test.dart`, `test/news/*_test.dart`

**Interfaces:**
- Produces: `LoyaltyRepository { Future<LoyaltyRule?> activeRule(); Future<void> saveRule(LoyaltyRule rule); Future<List<Reward>> rewards(); Future<void> saveReward(Reward reward); }`; `NewsRepository { Future<List<NewsItem>> list(); Future<void> save(NewsItem item); Future<void> delete(String id); }`.

- [ ] **Step 1: Widget test:** il form della regola permette di scegliere "punti per euro" o "punti per panino" con valore > 0 e categorie opzionali; la creazione di un premio richiede nome e punti > 0; la pagina novità crea una novità per una sede o per tutte. Solo l'admin accede a queste pagine.
- [ ] **Step 2:** FAIL. **Step 3:** Implementa. **Step 4:** PASS. **Step 5:** Commit `feat(admin): loyalty and news`.

---

### Task 13: Seed, test di integrazione e pubblicazione

**Files:**
- Create: `supabase/seed.sql`
- Modify: `README.md`

**Interfaces:**
- Produces: dati di esempio e guida di deploy.

- [ ] **Step 1:** `seed.sql`: sedi Lecce (`orders_enabled=false`) e Lequile (`true`, con `opening_hours` e `min_lead_minutes=30`), tre categorie, due panini con aggiunte e ingredienti, una regola fedeltà `per_euro` 1 punto/euro e un premio da 100 punti.
- [ ] **Step 2:** Verifica end-to-end in locale: `supabase db reset`, crea un utente cliente e uno staff di Lequile, chiama `place_order` e controlla che l'ordine compaia nel pannello (`flutter run -d chrome`), che l'accettazione `asap` richieda l'orario e che una riga arrivi in `notifications_outbox`.
- [ ] **Step 3:** `README.md`: creazione del progetto Supabase **in regione UE**, `supabase link` e `supabase db push`, `supabase secrets set PUSHOVER_TOKEN=... PUSHOVER_USER=...`, deploy delle funzioni, configurazione del database webhook su `orders`, build del pannello con `flutter build web --dart-define=...`, creazione degli utenti staff/admin e cambio del ruolo con service role.
- [ ] **Step 4:** `supabase test db`, `deno test supabase/functions` e `flutter test` passano tutti.
- [ ] **Step 5:** Commit `docs: seed data and deployment guide`.

---

## Self-review

- **Copertura della spec (fase 1):** menu con aggiunte e ingredienti (T2, T4, T11), sedi con `orders_enabled` (T2, T4, T10), ordini e totale server-side (T4), scelta orario `scheduled`/`asap` con `promised_time` obbligatorio e notifica (T4, T5, T10), stati e ruoli (T3, T5), Pushover e rinvio ordine non visto (T8), fedeltà configurabile con premi e storni (T6, T12), novità e token (T7, T12), idempotenza e errori (T4), RLS e privacy (tutti i task), test (T2-T12), seed e deploy (T13).
- **Rinviato alla fase 2 (app cliente):** invio effettivo delle push FCM ai clienti (qui solo `notifications_outbox`), cancellazione account da app, schermate cliente.
- **Punti aperti della spec** diventano parametri: `UNSEEN_REMINDER_MINUTES` (default 5), `locations.min_lead_minutes` (default 30), `delivery_fee` per sede; le zone di consegna di Lequile non sono modellate in fase 1 (costo fisso per sede).
