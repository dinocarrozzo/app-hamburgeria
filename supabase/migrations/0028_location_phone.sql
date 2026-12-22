-- 0028 — Telefono della sede (decisions §43): serve al pulsante «Prenota un tavolo» dell'app
-- clienti (chiamata `tel:` o WhatsApp). Colonna facoltativa: se è vuota il pulsante non compare.
-- La colonna eredita i privilegi di tabella di locations (0001: lettura pubblica, scrittura solo
-- admin dalla RLS): il numero di un locale è pubblico per natura.
-- Formato accettato: cifre, spazi e . - ( ) /, con «+» solo all'inizio; da 6 a 25 caratteri
-- (la stringa vuota o di soli spazi non è un telefono: si usa null).
alter table public.locations add column phone text
  constraint locations_phone_format check (phone is null or phone ~ '^\+?[0-9 ().\/-]{6,25}$');
