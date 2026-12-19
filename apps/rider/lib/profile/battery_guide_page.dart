import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../tracking/position_source.dart';

/// I passi della guida, in italiano semplice. L'app **non** chiede di togliere il risparmio
/// batteria da sola (permesso vietato dal piano): lo fa il rider dalle impostazioni.
const batteryGuideSteps = <String>[
  'Tocca «Apri le impostazioni dell\'app» qui sotto.',
  'Vai su «Batteria» e scegli «Nessuna limitazione» (su alcuni telefoni si chiama «Non ottimizzare» o «Senza restrizioni»). Così Android non spegne l\'app durante la consegna.',
  'Vai su «Posizione» e scegli «Consenti solo mentre l\'app è in uso». Lascia attiva la posizione precisa.',
  'Vai su «Notifiche» e lasciale attive. Nel canale «Nuove consegne» metti il volume al massimo: è l\'allarme che ti avvisa.',
  'Nel telefono controlla che «Non disturbare» sia spento, o che lasci passare questa app. Tieni alto anche il volume della sveglia.',
  'Su alcuni telefoni (Xiaomi, Huawei, Oppo, Samsung) c\'è anche «Avvio automatico» o «App protette»: attivalo per questa app.',
  'Durante la consegna non chiudere l\'app scorrendola via dalle app recenti: la posizione si fermerebbe.',
  'Il GPS consuma batteria: se puoi, tieni il telefono in carica in auto o nello scooter.',
];

/// «Batteria: come far funzionare bene l'app»: guida con il pulsante che apre le impostazioni
/// dell'app.
class BatteryGuidePage extends ConsumerWidget {
  const BatteryGuidePage({super.key, required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Batteria e impostazioni'),
        leading: BackButton(key: const Key('battery-back'), onPressed: onBack),
      ),
      body: SafeArea(
        // Non una lista pigra: tutti i passi esistono sempre.
        child: SingleChildScrollView(
          key: const Key('battery-guide'),
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(
                  'Per non perdere nessuna consegna',
                  style: theme.textTheme.headlineSmall,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'L\'app non va messa in risparmio batteria. I nomi delle voci cambiano un po\' da telefono a telefono.',
              ),
              const SizedBox(height: 16),
              for (var i = 0; i < batteryGuideSteps.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ExcludeSemantics(
                        child: Text(
                          '${i + 1}.  ',
                          style: theme.textTheme.bodyLarge,
                        ),
                      ),
                      Expanded(
                        child: Semantics(
                          label: 'Passo ${i + 1}. ${batteryGuideSteps[i]}',
                          excludeSemantics: true,
                          child: Text(
                            batteryGuideSteps[i],
                            style: theme.textTheme.bodyLarge,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              SizedBox(
                height: 56,
                child: FilledButton.icon(
                  key: const Key('battery-open-settings'),
                  onPressed: () =>
                      ref.read(positionSourceProvider).openAppSettings(),
                  icon: const Icon(Icons.settings_outlined),
                  label: const Text('Apri le impostazioni dell\'app'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
