// Adattato da apps/admin/lib/config_error_page.dart (piano Fase 2, D1).
import 'package:material_ui/material_ui.dart';

import 'brand.dart';

/// Mostrata quando la build non ha `SUPABASE_URL` / `SUPABASE_ANON_KEY` validi. Il testo per
/// il cliente è semplice; i nomi delle impostazioni servono a chi ha preparato l'app.
class ConfigErrorPage extends StatelessWidget {
  const ConfigErrorPage({super.key, this.missing = const []});

  final List<String> missing;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const BrandWordmark(height: 140),
                  const SizedBox(height: 24),
                  Text("L'app non è configurata",
                      style: Theme.of(context).textTheme.headlineSmall, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  const Text(
                    "Questa versione dell'app non può collegarsi al locale. "
                    "Scarica l'app aggiornata o avvisa il locale.",
                    textAlign: TextAlign.center,
                  ),
                  if (missing.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Per chi prepara l\'app: mancano ${missing.join(' e ')} '
                      '(da indicare con --dart-define).',
                      style: Theme.of(context).textTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
