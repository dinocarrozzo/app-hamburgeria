import 'package:material_ui/material_ui.dart';

/// Stati comuni (caricamento, errore, vuoto) con testi italiani; mai testo del server.
class LoadingView extends StatelessWidget {
  const LoadingView({super.key, this.label = 'Caricamento'});

  final String label;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: CircularProgressIndicator(semanticsLabel: label),
        ),
      );
}

class ErrorView extends StatelessWidget {
  const ErrorView({super.key, required this.message, this.onRetry, this.compact = false});

  final String message;
  final VoidCallback? onRetry;

  /// Dentro una sezione della home invece che a pagina intera.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!compact) Icon(Icons.cloud_off, size: 48, color: Theme.of(context).colorScheme.error),
        if (!compact) const SizedBox(height: 12),
        Text(message, textAlign: TextAlign.center),
        if (onRetry != null) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: const Text('Riprova'),
          ),
        ],
      ],
    );
    if (compact) return Padding(padding: const EdgeInsets.all(16), child: content);
    return Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: content));
  }
}

class EmptyView extends StatelessWidget {
  const EmptyView({super.key, required this.message, this.icon = Icons.inbox_outlined, this.compact = false});

  final String message;
  final IconData icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!compact) ExcludeSemantics(child: Icon(icon, size: 48, color: Theme.of(context).colorScheme.primary)),
        if (!compact) const SizedBox(height: 12),
        Text(message, textAlign: TextAlign.center),
      ],
    );
    if (compact) return Padding(padding: const EdgeInsets.all(16), child: content);
    return Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: content));
  }
}

/// Avviso fisso (sede solo da consultare, ordini sospesi, copia offline). Il significato
/// sta nel testo, non nel colore.
class NoticeCard extends StatelessWidget {
  const NoticeCard({super.key, required this.text, this.icon = Icons.info_outline});

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.secondaryContainer,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            ExcludeSemantics(child: Icon(icon, color: scheme.onSecondaryContainer)),
            const SizedBox(width: 12),
            Expanded(child: Text(text, style: TextStyle(color: scheme.onSecondaryContainer))),
          ],
        ),
      ),
    );
  }
}
