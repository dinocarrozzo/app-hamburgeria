import 'package:material_ui/material_ui.dart';

/// Immagine da indirizzo web con segnaposto (nessuna immagine, caricamento, errore). Solo
/// indirizzi http(s); il segnaposto è decorativo (escluso dai lettori di schermo), la foto
/// vera ha [semanticLabel].
class RemoteImage extends StatelessWidget {
  const RemoteImage({
    super.key,
    required this.url,
    required this.semanticLabel,
    this.width,
    this.height,
    this.borderRadius = 12,
  });

  final String? url;
  final String semanticLabel;
  final double? width;
  final double? height;
  final double borderRadius;

  static bool isUsable(String? url) {
    final uri = url == null ? null : Uri.tryParse(url.trim());
    return uri != null && (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.isNotEmpty;
  }

  @override
  Widget build(BuildContext context) {
    final placeholder = _Placeholder(width: width, height: height);
    final child = isUsable(url)
        ? Image.network(
            url!.trim(),
            width: width,
            height: height,
            fit: BoxFit.cover,
            semanticLabel: semanticLabel,
            loadingBuilder: (context, image, progress) => progress == null ? image : placeholder,
            errorBuilder: (context, error, stack) => placeholder,
          )
        : placeholder;
    return ClipRRect(borderRadius: BorderRadius.circular(borderRadius), child: child);
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({this.width, this.height});

  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: Container(
        key: const Key('image-placeholder'),
        width: width,
        height: height,
        color: scheme.surfaceContainerHighest,
        alignment: Alignment.center,
        child: Icon(Icons.lunch_dining, color: scheme.onSurfaceVariant, size: 32),
      ),
    );
  }
}
