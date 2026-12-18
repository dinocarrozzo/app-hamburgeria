import 'package:material_ui/material_ui.dart';

/// Schermata segnaposto con struttura pronta: il contenuto arriva nei Blocchi C, D ed E.
class ComingSoonPage extends StatelessWidget {
  const ComingSoonPage({super.key, required this.title, this.message, this.showAppBar = true});

  final String title;
  final String? message;
  final bool showAppBar;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: showAppBar ? AppBar(title: Text(title)) : null,
        body: ComingSoonBody(message: message ?? 'Questa sezione arriverà presto.'),
      );
}

class ComingSoonBody extends StatelessWidget {
  const ComingSoonBody({super.key, required this.message, this.icon = Icons.lunch_dining});

  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 56, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 16),
              Text(message, textAlign: TextAlign.center),
            ],
          ),
        ),
      );
}

/// Percorso sconosciuto.
class NotFoundPage extends StatelessWidget {
  const NotFoundPage({super.key, required this.onHome});

  final VoidCallback onHome;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Pagina non trovata')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Questa pagina non esiste.', textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton(onPressed: onHome, child: const Text('Torna alla home')),
              ],
            ),
          ),
        ),
      );
}
