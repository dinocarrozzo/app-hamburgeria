-- 0030 report e segmenti dei clienti, uso dei segmenti nelle campagne (decisions §45).
--
--   customer_segment_config()   le COSTANTI delle regole dei segmenti (si cambiano solo qui)
--   customer_metrics()          interna: una riga per cliente con tutti gli indicatori
--   customer_segment_rows()     interna: (chiave del segmento, cliente), unica definizione delle regole
--   customer_dashboard(...)     RPC admin: indicatori per periodo e sede
--   customer_list(...)          RPC admin: elenco paginato con ricerca e filtri
--   customer_detail(uuid)       RPC admin: scheda di un cliente
--   customer_segments()         RPC admin: segmenti con regola e numerosità
--   preview_audience(kind, seg) RPC admin: destinatari di una bozza non ancora salvata
--   campaign_segment_ok, campaign_recipients   ridefinite: nuovo tipo {type:'preset', key, location_id?}
--
-- Regole comuni (decisions §1): security definer con search_path vuoto, nomi qualificati, errori
-- P0001 con il codice nudo, solo lettura (stable). EXECUTE revocato a tutti; le RPC sono concesse
-- solo ad authenticated e rifiutano chi non è admin (not_authenticated, forbidden) PRIMA di leggere
-- qualunque cosa. Nessuna tabella nuova e nessuna policy cambiata: lo staff non ottiene accessi.
--
-- Chi è un «cliente»: profilo con ruolo 'customer' (admin, staff e rider che ordinano dall'app
-- restano fuori dai numeri). Un account eliminato (0020) non ha più profilo e i suoi ordini hanno
-- user_id nullo: sparisce da ogni numero, anche dei periodi passati.
-- Ordini contati: tutti tranne 'annullato' (un ordine in corso conta già: chi sta aspettando il
-- panino non deve risultare «mai ordinato» o «dormiente»). La regola sta solo in
-- customer_order_counts. Importi = orders.total, consegna compresa.
-- Giorni: giorni di calendario a Europe/Rome, così il numero mostrato e la regola coincidono.
-- Consenso marketing = almeno un dispositivo dell'app clienti con consenso ADESSO: la stessa regola
-- con cui una promozione viene davvero consegnata (0015). Chi esce dall'app non risulta con consenso.

create index orders_created_at_idx on public.orders (created_at);
create index loyalty_ledger_created_at_idx on public.loyalty_ledger (created_at);

-- ---------------------------------------------------------------------------
-- COSTANTI delle regole dei segmenti. Per cambiarle: create or replace di questa funzione in una
-- migrazione nuova (stessa firma). Il testo mostrato nel pannello si aggiorna da solo.
-- ---------------------------------------------------------------------------
create function public.customer_segment_config()
returns table (new_days int, regular_days int, regular_min_orders int, dormant_from_days int, dormant_to_days int,
               top_percent numeric, near_reward_percent numeric)
language sql immutable set search_path = '' as $$
  select 30,    -- nuovi: registrati da al massimo N giorni
         90,    -- abituali: finestra in giorni...
         3,     -- ...e numero minimo di ordini nella finestra
         45,    -- dormienti: ultimo ordine da almeno N giorni...
         120,   -- ...e da al massimo N giorni; oltre sono «persi»
         10.0,  -- grandi clienti: primi N per cento per spesa, fra chi ha speso qualcosa
         80.0   -- vicini a un premio: almeno N per cento dei punti del premio attivo meno costoso
$$;
revoke all on function public.customer_segment_config() from public, anon, authenticated, service_role;

-- Senza «set search_path» di proposito: così Postgres la incorpora nelle query (usa solo un operatore
-- di pg_catalog ed è chiamata solo da funzioni con search_path vuoto).
create function public.customer_order_counts(p_status public.order_status) returns boolean
language sql immutable as $$ select p_status <> 'annullato' $$;
revoke all on function public.customer_order_counts(public.order_status) from public, anon, authenticated, service_role;

create function public.customer_days_ago(p_at timestamptz) returns int
language sql stable set search_path = '' as $$
  select (now() at time zone 'Europe/Rome')::date - (p_at at time zone 'Europe/Rome')::date
$$;
revoke all on function public.customer_days_ago(timestamptz) from public, anon, authenticated, service_role;

-- Una riga per cliente. Ogni tabella è aggregata una sola volta, poi unita.
create function public.customer_metrics()
returns table (user_id uuid, full_name text, email text, phone text, registered_at timestamptz,
               orders_count int, recent_orders int, pickup_count int, delivery_count int, total_spent numeric,
               first_order_at timestamptz, last_order_at timestamptz, points int, marketing_consent boolean)
language sql stable set search_path = '' as $$
  with recent as materialized (
    -- inizio della finestra degli «abituali»: mezzanotte di Roma di regular_days giorni fa
    select ((now() at time zone 'Europe/Rome')::date - c.regular_days)::timestamp at time zone 'Europe/Rome' as since
      from public.customer_segment_config() c
  ), ord as (
    select o.user_id, count(*)::int as n,
           (count(*) filter (where o.created_at >= recent.since))::int as n_recent,
           (count(*) filter (where o.type = 'pickup'))::int as n_pickup,
           (count(*) filter (where o.type = 'delivery'))::int as n_delivery,
           sum(o.total) as spent, min(o.created_at) as first_at, max(o.created_at) as last_at
      from public.orders o cross join recent
     where o.user_id is not null and public.customer_order_counts(o.status)
     group by o.user_id
  ), pts as (
    select l.user_id, sum(l.delta)::int as balance from public.loyalty_ledger l group by l.user_id
  ), cons as (
    select distinct t.user_id from public.push_tokens t where t.app = 'customer' and t.marketing_consent
  )
  select p.id, p.full_name, p.email, p.phone, u.created_at,
         coalesce(ord.n, 0), coalesce(ord.n_recent, 0), coalesce(ord.n_pickup, 0), coalesce(ord.n_delivery, 0),
         coalesce(ord.spent, 0), ord.first_at, ord.last_at, coalesce(pts.balance, 0), cons.user_id is not null
    from public.profiles p
    join auth.users u on u.id = p.id
    left join ord on ord.user_id = p.id
    left join pts on pts.user_id = p.id
    left join cons on cons.user_id = p.id
   where p.role = 'customer'
$$;
revoke all on function public.customer_metrics() from public, anon, authenticated, service_role;

-- UNICA definizione dei segmenti: la usano il pannello (numerosità, elenco, scheda) e le campagne.
-- Un cliente può stare in più segmenti. Grandi clienti: numero esatto (arrotondato per eccesso), a
-- parità di spesa prima chi ha più ordini. Vicini a un premio: chi ha già i punti per il premio meno
-- costoso è escluso; senza premi attivi il segmento è vuoto.
create function public.customer_segment_rows() returns table (key text, user_id uuid)
language sql stable set search_path = '' as $$
  with m as (
    select x.*, public.customer_days_ago(x.registered_at) as registered_days,
           public.customer_days_ago(x.last_order_at) as last_days,
           row_number() over (order by x.total_spent desc, x.orders_count desc, x.user_id) as spend_rank,
           count(*) filter (where x.total_spent > 0) over () as spenders
      from public.customer_metrics() x
  ), reward as (
    select min(r.points_cost) as cost from public.rewards r where r.active
  )
  select s.key, m.user_id
    from m cross join public.customer_segment_config() c cross join reward
   cross join lateral (values
     ('nuovi',          m.registered_days <= c.new_days),
     ('mai_ordinato',   m.orders_count = 0),
     ('abituali',       m.recent_orders >= c.regular_min_orders),
     ('dormienti',      m.last_days between c.dormant_from_days and c.dormant_to_days),
     ('persi',          m.last_days > c.dormant_to_days),
     ('grandi_clienti', m.spend_rank <= ceil(m.spenders * c.top_percent / 100)),
     ('solo_ritiro',    m.orders_count > 0 and m.delivery_count = 0),
     ('solo_consegna',  m.orders_count > 0 and m.pickup_count = 0),
     ('vicini_premio',  m.points < reward.cost and m.points >= reward.cost * c.near_reward_percent / 100)
   ) as s(key, ok)
   where s.ok
$$;
revoke all on function public.customer_segment_rows() from public, anon, authenticated, service_role;

-- Elenco chiuso delle chiavi, con la regola in italiano costruita dalle costanti.
create function public.customer_segment_catalog() returns table (sort int, key text, rule text)
language sql immutable set search_path = '' as $$
  select v.sort, v.key, v.rule
    from public.customer_segment_config() c
   cross join lateral (values
     (1, 'nuovi',          format('Registrati da al massimo %s giorni', c.new_days)),
     (2, 'mai_ordinato',   'Registrati che non hanno mai ordinato (gli ordini annullati non contano)'),
     (3, 'abituali',       format('Almeno %s ordini negli ultimi %s giorni', c.regular_min_orders, c.regular_days)),
     (4, 'dormienti',      format('Ultimo ordine tra %s e %s giorni fa', c.dormant_from_days, c.dormant_to_days)),
     (5, 'persi',          format('Ultimo ordine più di %s giorni fa', c.dormant_to_days)),
     (6, 'grandi_clienti', format('Il %s%% che ha speso di più in totale', trim_scale(c.top_percent))),
     (7, 'solo_ritiro',    'Hanno ordinato soltanto con ritiro in sede'),
     (8, 'solo_consegna',  'Hanno ordinato soltanto con consegna a domicilio'),
     (9, 'vicini_premio',  format('Hanno almeno l''%s%% dei punti del premio meno costoso, ma non ancora tutti',
                                  trim_scale(c.near_reward_percent)))
   ) as v(sort, key, rule)
$$;
revoke all on function public.customer_segment_catalog() from public, anon, authenticated, service_role;

-- Guardia comune delle RPC (interna).
create function public.customer_stats_guard() returns void
language plpgsql stable set search_path = '' as $$
begin
  if auth.uid() is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  if not public.is_admin() then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
end $$;
revoke all on function public.customer_stats_guard() from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Cruscotto. Periodo [p_from, p_to] in giorni di Roma, estremi compresi. Con una sede i clienti
-- considerati sono quelli con almeno un ordine (non annullato, in qualunque data) in quella sede:
-- i clienti non hanno una sede nel profilo. Registrati e con consenso sono la situazione di ADESSO;
-- gli altri numeri riguardano il periodo.
--   recurring_customers  clienti con almeno 2 ordini nel periodo; repeat_rate = quota sui clienti che
--                        hanno ordinato (null se nessuno, come avg_ticket e orders_per_customer)
--   points_redeemed      punti dei premi riscattati nel periodo e non stornati (ordine annullato)
-- Errori: not_authenticated, forbidden, invalid_period (date mancanti, invertite o oltre 3660
-- giorni), location_not_found.
-- ---------------------------------------------------------------------------
create function public.customer_dashboard(p_from date, p_to date, p_location_id uuid default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_from timestamptz;
  v_to timestamptz;
begin
  perform public.customer_stats_guard();
  if p_from is null or p_to is null or not isfinite(p_from) or not isfinite(p_to) or p_from > p_to or p_to - p_from > 3660 then
    raise exception using errcode = 'P0001', message = 'invalid_period';
  end if;
  if p_location_id is not null and not exists (select 1 from public.locations l where l.id = p_location_id) then
    raise exception using errcode = 'P0001', message = 'location_not_found';
  end if;
  v_from := p_from::timestamp at time zone 'Europe/Rome';
  v_to := (p_to + 1)::timestamp at time zone 'Europe/Rome';
  return (
    with cust as (
      select m.user_id, m.registered_at, m.marketing_consent from public.customer_metrics() m
       where p_location_id is null
          or exists (select 1 from public.orders o where o.user_id = m.user_id and o.location_id = p_location_id
                        and public.customer_order_counts(o.status))
    ), per_customer as (
      select o.user_id, count(*) as n, sum(o.total) as spent
        from public.orders o join cust on cust.user_id = o.user_id
       where o.created_at >= v_from and o.created_at < v_to and public.customer_order_counts(o.status)
         and (p_location_id is null or o.location_id = p_location_id)
       group by o.user_id
    ), agg as (
      select count(*) as buyers, count(*) filter (where p.n >= 2) as recurring,
             coalesce(sum(p.n), 0) as orders, coalesce(sum(p.spent), 0) as revenue
        from per_customer p
    ), points as (
      select coalesce(sum(l.delta) filter (where l.reason = 'order_earn'), 0) as earned,
             coalesce(-sum(l.delta) filter (where l.reason = 'reward_redeem' and not exists (
               select 1 from public.loyalty_ledger b where b.order_id = l.order_id and b.reason = 'reward_refund')), 0) as redeemed
        from public.loyalty_ledger l
        join cust on cust.user_id = l.user_id
        left join public.orders o on o.id = l.order_id
       where l.created_at >= v_from and l.created_at < v_to
         and (p_location_id is null or o.location_id = p_location_id)
    )
    select jsonb_build_object(
      'registered_customers', (select count(*) from cust),
      'new_customers', (select count(*) from cust where cust.registered_at >= v_from and cust.registered_at < v_to),
      'consented_customers', (select count(*) from cust where cust.marketing_consent),
      'ordering_customers', a.buyers,
      'recurring_customers', a.recurring,
      'repeat_rate', round(a.recurring::numeric / nullif(a.buyers, 0), 4),
      'orders', a.orders,
      'revenue', a.revenue,
      'avg_ticket', round(a.revenue / nullif(a.orders, 0), 2),
      'orders_per_customer', round(a.orders::numeric / nullif(a.buyers, 0), 2),
      'points_earned', pt.earned,
      'points_redeemed', pt.redeemed)
      from agg a cross join points pt
  );
end $$;
revoke all on function public.customer_dashboard(date, date, uuid) from public, anon, authenticated, service_role;
grant execute on function public.customer_dashboard(date, date, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Elenco clienti: {total, rows}. Filtri facoltativi e combinabili: p_search (nome, email o telefono;
-- testo letterale, nessun carattere speciale; il telefono si confronta sulle sole cifre, da 3 in su),
-- p_location_id (chi ha ordinato in quella sede; i totali della riga restano complessivi), p_segment
-- (chiave), p_consent. p_sort: last_order | spent | orders | registered | name. Ordine sempre
-- determinato (ultimo criterio: id), p_limit 1..100. Sede e segmenti si calcolano solo per la pagina.
-- Errori: not_authenticated, forbidden, invalid_request.
-- ---------------------------------------------------------------------------
create function public.customer_list(p_search text default null, p_location_id uuid default null, p_segment text default null,
                                     p_consent boolean default null, p_sort text default 'last_order',
                                     p_limit int default 50, p_offset int default 0) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_search text := lower(nullif(btrim(p_search), ''));
  v_digits text;
begin
  perform public.customer_stats_guard();
  if p_limit is null or p_limit not between 1 and 100 or p_offset is null or p_offset < 0
     or char_length(v_search) > 100
     or p_sort is null or p_sort not in ('last_order', 'spent', 'orders', 'registered', 'name')
     or (p_segment is not null and not exists (select 1 from public.customer_segment_catalog() c where c.key = p_segment)) then
    raise exception using errcode = 'P0001', message = 'invalid_request';
  end if;
  -- il telefono si cerca solo se il testo ha l'aspetto di un numero
  if v_search ~ '^[0-9 +./()-]+$' then
    v_digits := regexp_replace(v_search, '[^0-9]', '', 'g');
    if char_length(v_digits) < 3 then v_digits := null; end if;
  end if;
  return (
    with seg as materialized (
      select s.key, s.user_id from public.customer_segment_rows() s
    ), hits as materialized (
      select m.* from public.customer_metrics() m
       where (v_search is null
              or strpos(lower(m.full_name), v_search) > 0
              or strpos(lower(m.email), v_search) > 0
              or strpos(regexp_replace(m.phone, '[^0-9]', '', 'g'), v_digits) > 0)
         and (p_consent is null or m.marketing_consent = p_consent)
         and (p_segment is null or m.user_id in (select seg.user_id from seg where seg.key = p_segment))
         and (p_location_id is null
              or exists (select 1 from public.orders o where o.user_id = m.user_id and o.location_id = p_location_id
                            and public.customer_order_counts(o.status)))
    ), page as (
      select h.*, row_number() over (order by
               case when p_sort = 'last_order' then h.last_order_at end desc nulls last,
               case when p_sort = 'spent' then h.total_spent end desc nulls last,
               case when p_sort = 'orders' then h.orders_count end desc nulls last,
               case when p_sort = 'registered' then h.registered_at end desc nulls last,
               case when p_sort = 'name' then lower(h.full_name) end asc nulls last,
               h.user_id) as rn
        from hits h
       order by rn limit p_limit offset p_offset
    )
    select jsonb_build_object(
      'total', (select count(*) from hits),
      'rows', coalesce((select jsonb_agg(jsonb_build_object(
          'user_id', p.user_id, 'full_name', p.full_name, 'email', p.email, 'phone', p.phone,
          'registered_at', p.registered_at, 'orders_count', p.orders_count, 'total_spent', p.total_spent,
          'last_order_at', p.last_order_at, 'days_since_last_order', public.customer_days_ago(p.last_order_at),
          'favorite_location', fav.name, 'points', p.points, 'marketing_consent', p.marketing_consent,
          'segments', coalesce((select jsonb_agg(c.key order by c.sort) from seg
                                  join public.customer_segment_catalog() c on c.key = seg.key
                                 where seg.user_id = p.user_id), '[]'::jsonb)) order by p.rn)
        from page p
        left join lateral (
          select l.name from public.orders o join public.locations l on l.id = o.location_id
           where o.user_id = p.user_id and public.customer_order_counts(o.status)
           group by l.id, l.name order by count(*) desc, max(o.created_at) desc, l.id limit 1) fav on true), '[]'::jsonb))
  );
end $$;
revoke all on function public.customer_list(text, uuid, text, boolean, text, int, int) from public, anon, authenticated, service_role;
grant execute on function public.customer_list(text, uuid, text, boolean, text, int, int) to authenticated;

-- ---------------------------------------------------------------------------
-- Scheda di un cliente. Sede e tipo preferiti: i più usati; a parità il più recente. Prodotti e
-- categorie: i 5 con più pezzi (premi esclusi); un prodotto cancellato dal menu resta con il nome
-- salvato nell'ordine ma non ha più una categoria. marketing_consent_at: con consenso, l'ultima
-- concessione registrata; senza, l'ultimo ritiro (null se non l'ha mai ritirato).
-- Errori: not_authenticated, forbidden, customer_not_found (anche per admin, staff e rider).
-- ---------------------------------------------------------------------------
create function public.customer_detail(p_user_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  m record;
begin
  perform public.customer_stats_guard();
  select * into m from public.customer_metrics() x where x.user_id = p_user_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'customer_not_found';
  end if;
  return (
    with ord as materialized (
      select o.id, o.type, o.location_id, o.created_at from public.orders o
       where o.user_id = p_user_id and public.customer_order_counts(o.status)
    ), items as materialized (
      select i.product_id, i.quantity, coalesce(p.name, i.product_name) as name, c.name as category, c.id as category_id
        from public.order_items i join ord on ord.id = i.order_id
        left join public.products p on p.id = i.product_id
        left join public.categories c on c.id = p.category_id
       where not i.is_reward
    )
    select jsonb_build_object(
      'user_id', m.user_id, 'full_name', m.full_name, 'email', m.email, 'phone', m.phone, 'registered_at', m.registered_at,
      'orders_count', m.orders_count, 'total_spent', m.total_spent,
      'avg_ticket', round(m.total_spent / nullif(m.orders_count, 0), 2),
      'first_order_at', m.first_order_at, 'last_order_at', m.last_order_at,
      'days_since_last_order', public.customer_days_ago(m.last_order_at),
      'pickup_count', m.pickup_count, 'delivery_count', m.delivery_count,
      'favorite_type', (select ord.type from ord group by ord.type order by count(*) desc, max(ord.created_at) desc, ord.type limit 1),
      'favorite_location', (select l.name from ord join public.locations l on l.id = ord.location_id
                             group by l.id, l.name order by count(*) desc, max(ord.created_at) desc, l.id limit 1),
      'points', m.points, 'marketing_consent', m.marketing_consent,
      'marketing_consent_at', (select max(g.created_at) from public.consent_log g
                                where g.user_id = p_user_id and g.kind = 'marketing' and g.granted = m.marketing_consent),
      'segments', coalesce((select jsonb_agg(c.key order by c.sort) from public.customer_segment_rows() s
                              join public.customer_segment_catalog() c on c.key = s.key where s.user_id = p_user_id), '[]'::jsonb),
      'top_products', coalesce((select jsonb_agg(jsonb_build_object('name', t.name, 'quantity', t.q) order by t.q desc, t.name)
          from (select items.name, sum(items.quantity) as q from items group by items.product_id, items.name
                 order by q desc, items.name limit 5) t), '[]'::jsonb),
      'top_categories', coalesce((select jsonb_agg(jsonb_build_object('name', t.category, 'quantity', t.q) order by t.q desc, t.category)
          from (select items.category, sum(items.quantity) as q from items where items.category_id is not null
                 group by items.category_id, items.category order by q desc, items.category limit 5) t), '[]'::jsonb))
  );
end $$;
revoke all on function public.customer_detail(uuid) from public, anon, authenticated, service_role;
grant execute on function public.customer_detail(uuid) to authenticated;

-- Segmenti: [{key, rule, total, consented}] nell'ordine del catalogo, anche se vuoti.
create function public.customer_segments() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.customer_stats_guard();
  return (
    with consented as (
      select distinct t.user_id from public.push_tokens t where t.app = 'customer' and t.marketing_consent
    ), counts as (
      select s.key, count(*) as total, count(k.user_id) as consented
        from public.customer_segment_rows() s left join consented k on k.user_id = s.user_id
       group by s.key
    )
    select jsonb_agg(jsonb_build_object('key', c.key, 'rule', c.rule, 'total', coalesce(n.total, 0),
                                        'consented', coalesce(n.consented, 0)) order by c.sort)
      from public.customer_segment_catalog() c left join counts n on n.key = c.key
  );
end $$;
revoke all on function public.customer_segments() from public, anon, authenticated, service_role;
grant execute on function public.customer_segments() to authenticated;

-- ---------------------------------------------------------------------------
-- Campagne: nuovo tipo di segmento 'preset' con key obbligatoria (elenco chiuso) e location_id
-- facoltativa. I tipi di prima ('all', 'consented') accettano e restituiscono le stesse cose.
-- Stesse firme, attributi e privilegi di 0015.
-- ---------------------------------------------------------------------------
create or replace function public.campaign_segment_ok(p_segment jsonb) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(
    jsonb_typeof(p_segment) = 'object'
    and p_segment ->> 'type' in ('all', 'consented', 'preset')
    and jsonb_typeof(p_segment -> 'type') = 'string'
    and not exists (select 1 from jsonb_object_keys(p_segment) k where k not in ('type', 'location_id', 'key'))
    and (p_segment ? 'key') = (p_segment ->> 'type' = 'preset')
    and (not (p_segment ? 'key')
         or (jsonb_typeof(p_segment -> 'key') = 'string'
             and exists (select 1 from public.customer_segment_catalog() c where c.key = p_segment ->> 'key')))
    and (not (p_segment ? 'location_id')
         or (jsonb_typeof(p_segment -> 'location_id') = 'string'
             and p_segment ->> 'location_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')),
    false)
$$;

-- La riga del consenso per le promozioni resta quella di 0015 e vale per OGNI segmento, preset
-- compresi. Avvisi: come prima, senza consenso.
create or replace function public.campaign_recipients(p_kind text, p_segment jsonb) returns setof uuid
language sql stable security definer set search_path = '' as $$
  select distinct t.user_id
    from public.push_tokens t
   where t.app = 'customer'
     and (p_kind = 'info' or (p_kind = 'promotion' and t.marketing_consent))
     and (p_segment ->> 'type' = 'all'
          or (p_segment ->> 'type' = 'consented' and t.marketing_consent)
          or (p_segment ->> 'type' = 'preset'
              and t.user_id in (select s.user_id from public.customer_segment_rows() s where s.key = p_segment ->> 'key')))
     and (p_segment ->> 'location_id' is null
          or exists (select 1 from public.orders o
                      where o.user_id = t.user_id and o.location_id = (p_segment ->> 'location_id')::uuid))
$$;

-- Destinatari di una bozza non ancora salvata (editor del pannello): stesso conteggio di
-- preview_campaign. Errori: not_authenticated, forbidden, invalid_request (tipo), invalid_segment.
create function public.preview_audience(p_kind text, p_segment jsonb) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  cmp public.campaigns%rowtype;
begin
  perform public.customer_stats_guard();
  if p_kind is null or p_kind not in ('promotion', 'info') then
    raise exception using errcode = 'P0001', message = 'invalid_request';
  end if;
  if not public.campaign_segment_ok(p_segment) then
    raise exception using errcode = 'P0001', message = 'invalid_segment';
  end if;
  cmp.kind := p_kind;
  cmp.segment := p_segment;
  return public.campaign_audience(cmp);
end $$;
revoke all on function public.preview_audience(text, jsonb) from public, anon, authenticated, service_role;
grant execute on function public.preview_audience(text, jsonb) to authenticated;
