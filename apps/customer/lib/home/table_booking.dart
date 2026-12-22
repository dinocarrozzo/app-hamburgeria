import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../core/link_opener.dart';
import '../menu/menu_models.dart';

/// Cifre del telefono (e «+» iniziale), senza spazi né segni; null se non sembra un numero.
String? _cleanPhone(String? phone) {
  if (phone == null) return null;
  final t = phone.trim();
  final digits = t.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.length < 6) return null;
  return t.startsWith('+') ? '+$digits' : digits;
}

/// `tel:` per telefonare alla sede; null senza un numero valido.
Uri? telUri(String? phone) {
  final p = _cleanPhone(phone);
  return p == null ? null : Uri(scheme: 'tel', path: p);
}

/// Collegamento WhatsApp (`wa.me`, numero internazionale senza «+»). Un numero senza prefisso
/// internazionale è italiano (+39). Null senza un numero valido.
Uri? whatsappUri(String? phone, {String? text}) {
  final p = _cleanPhone(phone);
  if (p == null) return null;
  var digits = p.startsWith('+') ? p.substring(1) : p;
  if (!p.startsWith('+')) {
    digits = digits.startsWith('00') ? digits.substring(2) : '39$digits';
  }
  return Uri(
    scheme: 'https',
    host: 'wa.me',
    path: digits,
    queryParameters: text == null ? null : {'text': text},
  );
}

/// Fascia larga «PRENOTA UN TAVOLO». Senza telefono della sede (`locations.phone`, 0028) non
/// compare. Il tocco apre la scelta fra chiamata e WhatsApp.
class BookTableButton extends ConsumerWidget {
  const BookTableButton({super.key, required this.location});

  final Location location;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (telUri(location.phone) == null) return const SizedBox.shrink();
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: 'Prenota un tavolo a ${location.name}',
      hint: 'Scegli se chiamare o scrivere su WhatsApp',
      onTap: () => _open(context, ref),
      child: Material(
        key: const Key('home-book-table'),
        color: BrandColors.white,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _open(context, ref),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 76),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.table_restaurant, size: 36, color: BrandColors.orange),
                  const SizedBox(width: 12),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'PRENOTA UN TAVOLO',
                        maxLines: 1,
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                              color: BrandColors.black,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1,
                            ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _open(BuildContext context, WidgetRef ref) async {
    final choice = await showModalBottomSheet<_Contact>(
      context: context,
      showDragHandle: true,
      builder: (_) => _ContactSheet(location: location),
    );
    if (choice == null || !context.mounted) return;
    final uri = switch (choice) {
      _Contact.call => telUri(location.phone),
      _Contact.whatsapp =>
        whatsappUri(location.phone, text: 'Buongiorno, vorrei prenotare un tavolo da ${location.name}.'),
    };
    if (uri == null) return;
    final ok = await ref.read(linkOpenerProvider).open(uri);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Non riesco ad aprirlo: chiama ${location.phone}')),
      );
    }
  }
}

enum _Contact { call, whatsapp }

class _ContactSheet extends StatelessWidget {
  const _ContactSheet({required this.location});

  final Location location;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text('Prenota un tavolo da ${location.name}', style: theme.textTheme.titleLarge),
            ),
            const SizedBox(height: 4),
            Text(location.phone ?? '', style: theme.textTheme.bodyLarge),
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('book-call'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              onPressed: () => Navigator.of(context).pop(_Contact.call),
              icon: const Icon(Icons.call),
              label: const Text('Chiama'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('book-whatsapp'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              onPressed: () => Navigator.of(context).pop(_Contact.whatsapp),
              icon: const Icon(Icons.chat),
              label: const Text('Scrivi su WhatsApp'),
            ),
          ],
        ),
      ),
    );
  }
}
