import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../checkout/delivery_zones.dart';
import '../core/money.dart';
import '../core/rome_time.dart';
import '../menu/location_status.dart';
import '../menu/menu_cache.dart';
import '../menu/menu_models.dart';
import '../menu/menu_providers.dart';
import '../widgets/price_text.dart';
import '../widgets/states.dart';
import 'cart_controller.dart';
import 'cart_models.dart';

/// «CON: Doppio burger, Bacon» (null senza aggiunte).
String? optionsLine(List<String> names) => names.isEmpty ? null : 'CON: ${names.join(', ')}';

/// «SENZA: cipolla» (null senza ingredienti tolti), come nel pannello.
String? removedLine(List<String> names) => names.isEmpty ? null : 'SENZA: ${names.join(', ')}';

/// Sede del carrello tra quelle caricate (null se non c'è più o si sta caricando).
Location? cartLocation(WidgetRef ref, Cart cart) {
  final list = ref.watch(locationsProvider).value?.data ?? const <Location>[];
  for (final l in list) {
    if (l.id == cart.locationId) return l;
  }
  return null;
}

/// Riconcilia il carrello con il menu attuale della sua sede quando il menu arriva
/// (piano D2) e restituisce l'avviso da mostrare, se qualcosa è cambiato.
mixin CartReconciler<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  String? reconcileNotice;
  String? _reconciledFor;

  void watchMenuForReconcile(String? locationId) {
    if (locationId == null) return;
    ref.listen(menuProvider(locationId), (_, next) => _apply(next));
    final now = ref.read(menuProvider(locationId));
    if (_reconciledFor != locationId && now.hasValue) {
      _reconciledFor = locationId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _apply(now);
      });
    }
  }

  void _apply(AsyncValue<Cached<Menu>> value) {
    final menu = value.value?.data;
    if (menu == null) return;
    final r = reconcileCart(ref.read(cartProvider), menu);
    if (!r.changed) return;
    ref.read(cartProvider.notifier).replace(r.cart);
    final parts = <String>[
      if (r.removedNames.isNotEmpty) 'Abbiamo tolto dal carrello ciò che non è più disponibile: ${r.removedNames.join(', ')}.',
      if (r.pricesChanged) 'Alcuni prezzi sono cambiati: il carrello è aggiornato.',
    ];
    setState(() => reconcileNotice = parts.join(' '));
  }
}

/// Carrello (`/cart`, piano D2): anche per gli ospiti; la cassa chiede l'accesso.
class CartPage extends ConsumerStatefulWidget {
  const CartPage({super.key});

  @override
  ConsumerState<CartPage> createState() => _CartPageState();
}

class _CartPageState extends ConsumerState<CartPage> with CartReconciler {
  Future<void> _confirmClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Svuotare il carrello?'),
        content: const Text('Tutti i prodotti verranno tolti.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('No')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Svuota')),
        ],
      ),
    );
    if (ok == true) ref.read(cartProvider.notifier).clear();
  }

  @override
  Widget build(BuildContext context) {
    final cart = ref.watch(cartProvider);
    watchMenuForReconcile(cart.locationId);
    final theme = Theme.of(context);
    if (cart.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Carrello')),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (reconcileNotice != null) ...[NoticeCard(text: reconcileNotice!), const SizedBox(height: 16)],
                const EmptyView(message: 'Il carrello è vuoto', icon: Icons.shopping_bag_outlined, compact: true),
                FilledButton(onPressed: () => context.go('/menu'), child: const Text('Guarda il menu')),
              ],
            ),
          ),
        ),
      );
    }
    final location = cartLocation(ref, cart);
    final status = location == null ? null : locationStatus(location, ref.watch(clockProvider)());
    final canOrder = status?.canOrder ?? false;
    final zones = location == null ? null : ref.watch(deliveryZonesProvider(location.id)).value;
    final terms = location == null || zones == null
        ? null
        : deliveryTerms(location, zones, unavailable: ref.watch(deliveryUnavailableProvider).contains(location.id));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Carrello'),
        actions: [
          IconButton(
            key: const Key('cart-clear'),
            tooltip: 'Svuota il carrello',
            onPressed: _confirmClear,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Ordine a ${cart.locationName ?? location?.name ?? 'sede'}', style: theme.textTheme.titleMedium),
          if (reconcileNotice != null) ...[const SizedBox(height: 8), NoticeCard(text: reconcileNotice!)],
          if (status?.orderingNotice != null) ...[
            const SizedBox(height: 8),
            NoticeCard(key: const Key('cart-ordering-notice'), text: status!.orderingNotice!),
          ],
          const SizedBox(height: 8),
          for (var i = 0; i < cart.lines.length; i++) CartLineTile(index: i, line: cart.lines[i]),
          const Divider(height: 32),
          _TotalRow(label: 'Subtotale indicativo', cents: cart.subtotalCents, bold: true),
          const SizedBox(height: 8),
          if (terms != null) Text(_deliveryHint(terms), key: const Key('cart-delivery-hint')),
          const SizedBox(height: 4),
          const Text('Il totale definitivo te lo conferma il locale all\'invio. Paghi alla consegna o al ritiro.'),
          const SizedBox(height: 24),
          FilledButton(
            key: const Key('go-checkout'),
            onPressed: canOrder ? () => context.push('/checkout') : null,
            child: const Text('Vai alla cassa'),
          ),
        ],
      ),
    );
  }
}

String _deliveryHint(DeliveryTerms terms) => switch (terms) {
      DeliveryUnavailable() => "Consegne sospese in questo momento: puoi ordinare d'asporto.",
      FlatDelivery(:final feeCents) => 'Consegna a domicilio: ${formatEuro(feeCents)}.',
      ZonedDelivery() => terms.lowestMinimumCents > 0
          ? 'Consegna a domicilio secondo il comune, ordine minimo da ${formatEuro(terms.lowestMinimumCents)}. '
              "L'asporto non ha minimo."
          : 'Consegna a domicilio secondo il comune.',
    };

class _TotalRow extends StatelessWidget {
  const _TotalRow({required this.label, required this.cents, this.bold = false});

  final String label;
  final int cents;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final style = bold ? Theme.of(context).textTheme.titleMedium : null;
    return Row(
      children: [
        Expanded(child: Text(label, style: style)),
        PriceText(cents, style: style),
      ],
    );
  }
}

/// Riga del carrello con quantità e «Togli».
class CartLineTile extends ConsumerWidget {
  const CartLineTile({super.key, required this.index, required this.line, this.highlighted = false, this.editable = true});

  final int index;
  final CartLine line;
  final bool highlighted;
  final bool editable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final n = ref.read(cartProvider.notifier);
    final withLine = optionsLine([for (final o in line.options) o.name]);
    final withoutLine = removedLine([for (final i in line.removedIngredients) i.name]);
    return Card(
      key: Key('cart-line-$index'),
      // Pulsanti della riga raggiungibili uno per uno dai lettori di schermo.
      semanticContainer: false,
      shape: highlighted
          ? RoundedRectangleBorder(
              side: BorderSide(color: theme.colorScheme.error, width: 2),
              borderRadius: BorderRadius.circular(12),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Text(line.name, style: theme.textTheme.titleSmall)),
                PriceText(line.totalCents),
              ],
            ),
            if (withLine != null) Text(withLine),
            if (withoutLine != null) Text(withoutLine, style: const TextStyle(fontWeight: FontWeight.bold)),
            if (highlighted)
              Text('Da togliere: non si può ordinare così',
                  style: TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.bold)),
            if (editable)
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  IconButton(
                    key: Key('line-minus-$index'),
                    tooltip: line.quantity == 1 ? 'Togli ${line.name}' : 'Uno in meno',
                    onPressed: () => n.setQuantity(index, line.quantity - 1),
                    icon: const Icon(Icons.remove),
                  ),
                  Text('${line.quantity}',
                      semanticsLabel: 'Quantità ${line.quantity}', style: theme.textTheme.titleMedium),
                  IconButton(
                    key: Key('line-plus-$index'),
                    tooltip: 'Uno in più',
                    onPressed: line.quantity >= CartLine.maxQuantity ? null : () => n.setQuantity(index, line.quantity + 1),
                    icon: const Icon(Icons.add),
                  ),
                  TextButton(
                    key: Key('line-remove-$index'),
                    onPressed: () => n.remove(index),
                    child: const Text('Togli'),
                  ),
                ],
              )
            else
              Text('Quantità ${line.quantity}'),
          ],
        ),
      ),
    );
  }
}
