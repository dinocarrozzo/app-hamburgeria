import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Pagine fuori dalla barra in basso (prodotto, promozione, novità, punti) aperte da un
/// collegamento o da una notifica non hanno nulla sotto di sé: senza questo il cliente
/// resterebbe senza via d'uscita (su iOS non c'è il tasto Indietro di sistema).

/// Pulsante «Torna alla home» al posto della freccia quando non si può tornare indietro.
Widget? homeLeading(BuildContext context) {
  final router = GoRouter.maybeOf(context);
  if (router == null || router.canPop()) return null;
  return IconButton(
    key: const Key('go-home'),
    tooltip: 'Torna alla home',
    icon: const Icon(Icons.home_outlined),
    onPressed: () => context.go('/'),
  );
}

/// Il tasto Indietro di Android, senza pagine sotto, porta alla home invece di chiudere l'app.
class HomeOnBack extends StatelessWidget {
  const HomeOnBack({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    if (router == null || router.canPop()) return child;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go('/');
      },
      child: child,
    );
  }
}
