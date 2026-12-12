-- 0017 elenco dei rider per il pannello (Fase 1b, chiusura del Blocco D): location_riders().
--
-- Perché: la RLS di profiles fa leggere allo staff solo il proprio profilo, quindi la pagina
-- "Rider" del pannello non poteva mostrare i nomi dei rider della sede (decisions.md §18).
-- Invece di allargare la RLS (che esporrebbe anche telefono ed email), una funzione dedicata
-- restituisce SOLO id, full_name e location_id dei profili con ruolo rider.
--
-- Regole comuni (decisions.md §1, §16): security definer con search_path vuoto; errori P0001 con
-- il codice nudo; EXECUTE solo ad authenticated. Sola lettura (stable).
-- Autorizzazione:
--   - admin: i rider di tutte le sedi;
--   - staff: solo i rider della propria sede (staff_location());
--   - clienti, rider e chiunque altro: forbidden; senza sessione: not_authenticated.
-- Ordine: per nome (senza nome in fondo), poi id.

create function public.location_riders()
returns table (id uuid, full_name text, location_id uuid)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_admin boolean;
  v_location uuid;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  v_admin := public.is_admin();
  v_location := public.staff_location();
  if not v_admin and v_location is null then
    raise exception using errcode = 'P0001', message = 'forbidden';
  end if;
  return query
    select p.id, p.full_name, p.location_id
      from public.profiles p
     where p.role = 'rider'
       and (v_admin or p.location_id = v_location)
     order by p.full_name nulls last, p.id;
end $$;

revoke all on function public.location_riders() from public, anon, service_role;
grant execute on function public.location_riders() to authenticated;
