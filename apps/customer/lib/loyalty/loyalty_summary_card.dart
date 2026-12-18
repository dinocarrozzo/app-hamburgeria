import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/account_gate.dart';
import '../auth/session.dart';
import 'loyalty_models.dart';
import 'loyalty_repository.dart';

/// Riquadro fedeltà della home: ospite -> regola e premi; registrato -> saldo e prossimo
/// premio. Un errore qui non blocca la home.
class LoyaltySummaryCard extends ConsumerWidget {
  const LoyaltySummaryCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(sessionStatusProvider) == SessionStatus.signedIn;
    final program = ref.watch(loyaltyProgramProvider);
    final balance = signedIn ? ref.watch(loyaltyBalanceProvider) : null;
    final theme = Theme.of(context);

    String line;
    String? detail;
    final p = program.value;
    final b = balance?.value;
    if (program.hasError && p == null) {
      line = 'Punti e premi';
      detail = 'Tocca per vedere come funziona';
    } else if (p == null || (signedIn && b == null && balance!.isLoading)) {
      line = 'Punti e premi';
      detail = 'Caricamento…';
    } else if (signedIn && b != null) {
      line = 'Hai ${pointsText(b)}';
      final next = nextReward(p.rewards, b);
      detail = next == null
          ? (p.rewards.isEmpty ? null : 'Puoi già riscattare un premio nel prossimo ordine')
          : 'Ti mancano ${pointsText(next.pointsCost - b)} per «${next.name}»';
    } else {
      line = ruleText(p.rule) ?? 'Il programma punti è in pausa';
      detail = p.rewards.isEmpty
          ? null
          : 'Premi da ${pointsText(p.rewards.first.pointsCost)}: registrati per accumulare punti';
    }

    return Card(
      key: const Key('loyalty-card'),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: const ExcludeSemantics(child: Icon(Icons.stars_outlined)),
        title: Text(line, style: theme.textTheme.titleMedium),
        subtitle: detail == null ? null : Text(detail),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push('/loyalty'),
      ),
    );
  }
}
