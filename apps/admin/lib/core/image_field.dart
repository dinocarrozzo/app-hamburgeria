import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../promotions/campaign_models.dart'
    show describeCampaignError, imageExtension, imageFormatError, imageSizeError, pickedImageError, promoImageError, sniffImageExtension;
import 'external_actions.dart';
import 'image_shrink.dart';

/// Campo foto facoltativo di promozioni e novità: riga grande «Scegli foto» (tutta toccabile),
/// poi anteprima con «Cambia foto» e «Rimuovi». La foto scelta si carica subito con [upload];
/// [onChanged] riceve l'URL pubblico, o null se rimossa. Ogni errore compare sotto il campo.
class ImageField extends ConsumerStatefulWidget {
  const ImageField({
    super.key,
    required this.url,
    required this.upload,
    required this.onChanged,
    required this.onBusyChanged,
  });

  final String? url;
  final Future<String> Function(Uint8List bytes, String extension) upload;
  final ValueChanged<String?> onChanged;

  /// Caricamento in corso: chi ospita il campo blocca il salvataggio.
  final ValueChanged<bool> onBusyChanged;

  @override
  ConsumerState<ImageField> createState() => _ImageFieldState();
}

class _ImageFieldState extends ConsumerState<ImageField> {
  bool _picking = false;
  bool _uploading = false;
  bool _preparing = false;
  String? _error;

  Future<void> _pick() async {
    if (_picking || _uploading) return;
    _picking = true;
    final PickedImage? picked;
    try {
      picked = await ref.read(imagePickerSourceProvider).pick();
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Impossibile aprire la galleria o leggere la foto. Riprova, oppure riavvia l\'app.');
      }
      return;
    } finally {
      _picking = false;
    }
    if (picked == null || !mounted) return;

    // formato e dimensione noti PRIMA di leggere il file (un file enorme non entra in memoria)
    final named = picked.name.contains('.');
    final size = picked.length ?? 1;
    final early = named ? promoImageError(picked.name, size) : pickedImageError(size);
    if (early != null) {
      setState(() => _error = early);
      return;
    }
    setState(() {
      _uploading = true;
      _error = null;
    });
    widget.onBusyChanged(true);
    try {
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      final extension = named ? imageExtension(picked.name) : sniffImageExtension(bytes);
      final error = pickedImageError(bytes.length) ?? (extension == null ? imageFormatError : null);
      if (error != null) {
        setState(() => _error = error);
        return;
      }
      // foto della fotocamera: si rimpicciolisce (in un isolate) prima del caricamento
      setState(() => _preparing = true);
      final ShrunkImage ready;
      try {
        ready = await shrinkImage(bytes, extension!);
      } on ImageShrinkException catch (e) {
        if (mounted) setState(() => _error = e.message);
        return;
      }
      if (!mounted) return;
      final finalError = imageSizeError(ready.bytes.length);
      if (finalError != null) {
        setState(() => _error = finalError);
        return;
      }
      setState(() => _preparing = false);
      final url = await widget.upload(ready.bytes, ready.extension);
      if (mounted) widget.onChanged(url);
    } catch (e) {
      if (mounted) setState(() => _error = describeCampaignError(e));
    } finally {
      if (mounted) {
        setState(() {
          _uploading = false;
          _preparing = false;
        });
        widget.onBusyChanged(false);
      }
    }
  }

  void _remove() {
    setState(() => _error = null);
    widget.onChanged(null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final url = widget.url;
    final error = _error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Foto (facoltativa, JPG/PNG/WEBP; le foto grandi si rimpiccioliscono da sole)', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        _frame(
          key: ValueKey(url == null ? 'upload-image' : 'image-preview'),
          label: url == null ? null : 'Foto scelta: tocca per cambiarla',
          child: _uploading
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 12),
                    Text(_preparing ? 'Sto preparando la foto…' : 'Caricamento…'),
                  ],
                )
              : url == null
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.add_photo_alternate_outlined, size: 32, color: theme.colorScheme.primary),
                        const SizedBox(width: 12),
                        Text('Scegli foto',
                            style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.primary)),
                      ],
                    )
                  : Image.network(
                      url,
                      width: double.infinity,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const Center(child: Text('Anteprima non disponibile')),
                    ),
        ),
        if (url != null) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('change-image'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: _uploading ? null : _pick,
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Cambia foto'),
              ),
              TextButton.icon(
                key: const ValueKey('remove-image'),
                style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: _uploading ? null : _remove,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Rimuovi'),
              ),
            ],
          ),
        ],
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(error,
                key: const ValueKey('image-error'), style: TextStyle(color: theme.colorScheme.error)),
          ),
      ],
    );
  }

  /// Riquadro largo quanto la finestra, tutto toccabile.
  Widget _frame({required Key key, required String? label, required Widget child}) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: scheme.surfaceContainerHighest,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: scheme.outline),
        ),
        child: InkWell(
          key: key,
          onTap: _uploading ? null : _pick,
          child: SizedBox(height: widget.url == null ? 88 : 180, width: double.infinity, child: child),
        ),
      ),
    );
  }
}
