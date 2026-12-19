import 'package:material_ui/material_ui.dart';

/// Segnaposto di una sezione che arriva con i blocchi successivi (C–E).
class _SectionPlaceholder extends StatelessWidget {
  const _SectionPlaceholder({required this.title, required this.icon, required this.text});

  final String title;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ExcludeSemantics(child: Icon(icon, size: 56, color: Theme.of(context).colorScheme.primary)),
                  const SizedBox(height: 16),
                  Text(title, style: Theme.of(context).textTheme.headlineSmall, textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  Text(text, textAlign: TextAlign.center),
                ],
              ),
            ),
          ),
        ),
      );
}

/// Pagina iniziale dopo l'accesso: segnaposto «Turno» (aprire e chiudere il turno: Blocco C).
class ShiftPlaceholderPage extends StatelessWidget {
  const ShiftPlaceholderPage({super.key});

  @override
  Widget build(BuildContext context) => const _SectionPlaceholder(
        title: 'Turno',
        icon: Icons.schedule,
        text: 'In arrivo: qui aprirai e chiuderai il turno.',
      );
}

/// Segnaposto «Consegne» (elenco e dettaglio: Blocchi C e D).
class DeliveriesPlaceholderPage extends StatelessWidget {
  const DeliveriesPlaceholderPage({super.key});

  @override
  Widget build(BuildContext context) => const _SectionPlaceholder(
        title: 'Consegne',
        icon: Icons.delivery_dining,
        text: 'In arrivo: qui vedrai le consegne libere e quelle che stai portando.',
      );
}
