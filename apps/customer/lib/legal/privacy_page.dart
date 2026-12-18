import 'package:material_ui/material_ui.dart';

/// Testo dell'informativa privacy (segnaposto in `assets/legal/informativa_privacy.md`,
/// da sostituire con il testo definitivo preparato dal titolare).
class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key});

  static const asset = 'assets/legal/informativa_privacy.md';

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Informativa privacy')),
        body: FutureBuilder<String>(
          future: DefaultAssetBundle.of(context).loadString(asset),
          builder: (context, snap) {
            if (snap.hasError) {
              return const Center(child: Text('Informativa non disponibile: riprova più tardi.'));
            }
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            return SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: SelectableText(snap.data!),
            );
          },
        ),
      );
}
