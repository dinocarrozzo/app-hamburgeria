import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Numero di articoli nel carrello. Segnaposto (0) finché il carrello non arriva nel
/// Blocco D, che sovrascriverà questo provider con il conteggio vero.
final cartItemCountProvider = Provider<int>((ref) => 0);

/// Pulsante del carrello con il numero di articoli (piano B4).
class CartButton extends ConsumerWidget {
  const CartButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(cartItemCountProvider);
    final label = switch (count) {
      0 => 'Carrello vuoto',
      1 => 'Carrello, 1 articolo',
      _ => 'Carrello, $count articoli',
    };
    return IconButton(
      key: const Key('cart-button'),
      tooltip: label,
      onPressed: () => context.push('/cart'),
      icon: Badge(
        isLabelVisible: count > 0,
        label: Text('$count'),
        child: const Icon(Icons.shopping_bag_outlined),
      ),
    );
  }
}
