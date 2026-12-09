/// Con RLS un UPDATE/DELETE senza permesso (o su una riga già sparita) tocca 0 righe
/// senza errore: diventa un errore (messaggio generico in UI) invece di un finto successo.
/// La richiesta deve terminare con `.select(...)` per restituire le righe toccate.
Future<void> expectRow(Future<List<Map<String, dynamic>>> request) async {
  final rows = await request;
  if (rows.isEmpty) throw StateError('nessuna riga modificata');
}
