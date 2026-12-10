-- 0009 ruolo rider (Fase 1b, Blocco A).
-- SOLO l'aggiunta del valore all'enum: un valore aggiunto con ALTER TYPE ... ADD VALUE non si può
-- usare nella stessa transazione in cui è stato aggiunto, quindi lo usano le migrazioni successive
-- (0010 vincolo sede, turni; 0011 consegne).
alter type public.user_role add value if not exists 'rider';
