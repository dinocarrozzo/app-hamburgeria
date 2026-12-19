import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Versione dell'informativa per i rider. Cambiandola cambiano anche l'intestazione del file
/// (`assets/legal/informativa_rider.md`, verificato da un test) e la presa visione che si chiede.
/// **Testo segnaposto da far confermare** (piano D10, domanda aperta n. 2).
const riderPrivacyVersion = 'rider-2026-12-v1';
const riderPrivacyAsset = 'assets/legal/informativa_rider.md';

/// Una riga del testo: titolo, sottotitolo, punto elenco o paragrafo.
enum PrivacyBlockKind { title, heading, bullet, paragraph }

class PrivacyBlock {
  const PrivacyBlock(this.kind, this.text);

  final PrivacyBlockKind kind;
  final String text;
}

/// Legge il piccolo formato dell'informativa: `versione: …` in testa, `# titolo`, `## sezione`,
/// `- punto`, righe vuote ignorate, il resto sono paragrafi. Nessun HTML, nessun collegamento.
({String? version, List<PrivacyBlock> blocks}) parseRiderPrivacy(
  String source,
) {
  String? version;
  final blocks = <PrivacyBlock>[];
  for (final raw in source.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (line.toLowerCase().startsWith('versione:')) {
      version = line.substring('versione:'.length).trim();
    } else if (line.startsWith('## ')) {
      blocks.add(PrivacyBlock(PrivacyBlockKind.heading, line.substring(3)));
    } else if (line.startsWith('# ')) {
      blocks.add(PrivacyBlock(PrivacyBlockKind.title, line.substring(2)));
    } else if (line.startsWith('- ')) {
      blocks.add(PrivacyBlock(PrivacyBlockKind.bullet, line.substring(2)));
    } else {
      blocks.add(PrivacyBlock(PrivacyBlockKind.paragraph, line));
    }
  }
  return (version: version, blocks: blocks);
}

/// Testo dell'informativa (sovrascrivibile nei test).
final riderPrivacyTextProvider = FutureProvider<String>(
  (ref) => rootBundle.loadString(riderPrivacyAsset),
);

/// «Informativa privacy per i rider»: cosa si condivide e quando (la posizione solo durante la
/// consegna). Solo lettura.
class RiderPrivacyPage extends ConsumerWidget {
  const RiderPrivacyPage({super.key, required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ref.watch(riderPrivacyTextProvider);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Informativa privacy'),
        leading: BackButton(key: const Key('privacy-back'), onPressed: onBack),
      ),
      body: SafeArea(
        child: text.when(
          loading: () => const Center(
            child: CircularProgressIndicator(
              semanticsLabel: 'Carico l\'informativa',
            ),
          ),
          error: (_, _) => const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Non riesco a mostrare l\'informativa. Chiedi al locale.',
              key: Key('privacy-error'),
            ),
          ),
          data: (source) {
            final parsed = parseRiderPrivacy(source);
            return SingleChildScrollView(
              key: const Key('privacy-text'),
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final b in parsed.blocks)
                    switch (b.kind) {
                      PrivacyBlockKind.title => Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Semantics(
                          header: true,
                          child: Text(
                            b.text,
                            style: theme.textTheme.headlineSmall,
                          ),
                        ),
                      ),
                      PrivacyBlockKind.heading => Padding(
                        padding: const EdgeInsets.only(top: 16, bottom: 6),
                        child: Semantics(
                          header: true,
                          child: Text(
                            b.text,
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                      ),
                      PrivacyBlockKind.bullet => Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const ExcludeSemantics(
                              child: Text(
                                '•  ',
                                style: TextStyle(fontSize: 18),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                b.text,
                                style: theme.textTheme.bodyLarge,
                              ),
                            ),
                          ],
                        ),
                      ),
                      PrivacyBlockKind.paragraph => Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(b.text, style: theme.textTheme.bodyLarge),
                      ),
                    },
                  const SizedBox(height: 16),
                  Text(
                    'Versione: ${parsed.version ?? riderPrivacyVersion}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
