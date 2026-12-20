import 'package:material_ui/material_ui.dart';

import '../core/key_value_store.dart';

/// Versione dell'informativa breve sulla posizione. Cambiandola, ogni rider la rivede.
/// **Testo segnaposto da far confermare** (piano D10, domanda aperta n. 2); il Blocco E aggiunge
/// l'informativa completa per i rider.
const locationNoticeVersion = 'posizione-2026-12-v1';

/// Chiave sul telefono, **per utente** (un altro account sullo stesso telefono la rivede).
/// Contiene solo la versione letta: nessun dato di posizione.
String locationNoticeKey(String userId) => 'location_notice_ack:$userId';

bool locationNoticeAcked(KeyValueStore store, String userId) =>
    store.getString(locationNoticeKey(userId)) == locationNoticeVersion;

Future<void> ackLocationNotice(KeyValueStore store, String userId) =>
    store.setString(locationNoticeKey(userId), locationNoticeVersion);

const locationNoticeTitle = 'La tua posizione durante le consegne';

/// Punti dell'informativa breve (italiano semplice). Descrivono solo ciò che l'app e il server
/// fanno davvero (decisions §16, §20.1, §30, §34).
const locationNoticePoints = [
  'Mentre porti una consegna, l\'app manda la tua posizione al locale ogni 5–30 secondi, anche '
      'quando usi Google Maps. Compare una notifica fissa «Consegna in corso».',
  'Solo con il turno aperto e una consegna in corso. Appena consegni, rilasci la consegna, chiudi '
      'il turno o esci dall\'app, smette.',
  'La vedono lo staff della tua sede e l\'amministratore. Il cliente non vede dove sei né il '
      'tuo percorso: il server non gli manda mai le tue coordinate. Riceve al massimo un messaggio '
      'di stato (per esempio «Il rider è vicino»), e solo se stai portando soltanto la sua consegna.',
  'Sul server resta solo l\'ultima posizione, cancellata a fine consegna (e comunque dopo 6 ore). '
      'Sul telefono non viene salvata.',
  'Se non vuoi o non puoi condividerla, puoi consegnare lo stesso: il locale però non vedrà dove sei.',
];

const locationNoticePlaceholder = 'Testo provvisorio, da confermare con il titolare.';

/// Pagina a tutto schermo con l'informativa breve. Chiude con `true` («Ho letto») o `false`
/// («Non ora»). «Ho letto», non «Accetto»: non è un consenso (piano D10).
class LocationNoticePage extends StatelessWidget {
  const LocationNoticePage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Posizione'), automaticallyImplyLeading: false),
      body: SafeArea(
        child: SingleChildScrollView(
          key: const Key('location-notice'),
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(header: true, child: Text(locationNoticeTitle, style: theme.textTheme.headlineSmall)),
              const SizedBox(height: 16),
              for (final p in locationNoticePoints)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const ExcludeSemantics(child: Text('•  ', style: TextStyle(fontSize: 18))),
                      Expanded(child: Text(p, style: theme.textTheme.bodyLarge)),
                    ],
                  ),
                ),
              Text(locationNoticePlaceholder, style: theme.textTheme.bodySmall),
              const SizedBox(height: 24),
              SizedBox(
                height: 64,
                child: FilledButton(
                  key: const Key('location-notice-ok'),
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('Ho letto', style: TextStyle(fontSize: 20)),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 56,
                child: OutlinedButton(
                  key: const Key('location-notice-later'),
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Non ora: consegno senza posizione'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Spiegazione subito prima della richiesta di Android (piano D4).
class LocationPermissionExplainer extends StatelessWidget {
  const LocationPermissionExplainer({super.key});

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('location-explainer'),
    title: const Text('Permesso di posizione'),
    content: const Text(
      'Per far vedere al locale dove sei durante la consegna, l\'app usa la posizione anche quando '
      'sei su Google Maps. Scegli «Mentre usi l\'app» e, se te lo chiede, «Posizione precisa». '
      'Appena consegni, smette.',
    ),
    actions: [
      TextButton(
        key: const Key('location-explainer-later'),
        onPressed: () => Navigator.of(context).pop(false),
        child: const Text('Non ora'),
      ),
      FilledButton(
        key: const Key('location-explainer-ok'),
        onPressed: () => Navigator.of(context).pop(true),
        child: const Text('Continua'),
      ),
    ],
  );
}
