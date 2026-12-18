import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/account_gate.dart';
import '../auth/session.dart';
import '../core/load_errors.dart';
import '../core/rome_time.dart';
import '../widgets/home_fallback.dart';
import '../widgets/states.dart';
import 'loyalty_models.dart';
import 'loyalty_repository.dart';

/// Punti e premi (`/loyalty`, piano C2): come funziona (regola da `loyalty_program`),
/// premi a soglia con barra di avanzamento, saldo e movimenti per i registrati.
class LoyaltyPage extends ConsumerWidget {
  const LoyaltyPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(sessionStatusProvider) == SessionStatus.signedIn;
    final program = ref.watch(loyaltyProgramProvider);
    return HomeOnBack(
      child: Scaffold(
        appBar: AppBar(leading: homeLeading(context), title: const Text('Punti e premi')),
        body: program.when(
          loading: () => const LoadingView(label: 'Caricamento dei premi'),
          error: (e, _) =>
              ErrorView(message: describeLoadError(e), onRetry: () => ref.invalidate(loyaltyProgramProvider)),
          data: (p) => RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(loyaltyProgramProvider);
              ref.invalidate(loyaltyBalanceProvider);
              ref.invalidate(loyaltyMovementsProvider);
              try {
                await ref.read(loyaltyProgramProvider.future);
              } catch (_) {}
            },
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _HowItWorks(program: p),
                const SizedBox(height: 16),
                if (signedIn) _Balance(program: p) else const _GuestInvite(),
                const SizedBox(height: 16),
                Text('Premi', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                if (p.rewards.isEmpty)
                  const EmptyView(compact: true, message: 'Nessun premio disponibile al momento')
                else
                  _Rewards(rewards: p.rewards, balance: signedIn ? ref.watch(loyaltyBalanceProvider).value : null),
                if (signedIn) ...[
                  const SizedBox(height: 16),
                  Text('Movimenti recenti', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  const _Movements(),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HowItWorks extends StatelessWidget {
  const _HowItWorks({required this.program});

  final LoyaltyProgram program;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rule = ruleText(program.rule);
    return Card(
      key: const Key('loyalty-rule'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Come funziona', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            if (rule == null)
              const Text('Il programma punti è in pausa: al momento gli ordini non accumulano punti.')
            else ...[
              Text(rule, style: theme.textTheme.bodyLarge),
              const SizedBox(height: 4),
              Text(categoriesText(program.rule)!),
              const SizedBox(height: 8),
              const Text('I punti arrivano quando l’ordine è completato. Puoi usare un premio per ordine.'),
            ],
          ],
        ),
      ),
    );
  }
}

class _GuestInvite extends StatelessWidget {
  const _GuestInvite();

  @override
  Widget build(BuildContext context) => Card(
    color: Theme.of(context).colorScheme.primaryContainer,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Registrati per accumulare punti con i tuoi ordini',
            style: TextStyle(color: Theme.of(context).colorScheme.onPrimaryContainer),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(onPressed: () => context.go('/signup?next=%2Floyalty'), child: const Text('Registrati')),
              OutlinedButton(onPressed: () => context.go('/login?next=%2Floyalty'), child: const Text('Accedi')),
            ],
          ),
        ],
      ),
    ),
  );
}

class _Balance extends ConsumerWidget {
  const _Balance({required this.program});

  final LoyaltyProgram program;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final balance = ref.watch(loyaltyBalanceProvider);
    final theme = Theme.of(context);
    return Card(
      key: const Key('loyalty-balance'),
      child: balance.when(
        loading: () => const LoadingView(label: 'Caricamento dei punti'),
        error: (e, _) => ErrorView(
          compact: true,
          message: describeLoadError(e),
          onRetry: () => ref.invalidate(loyaltyBalanceProvider),
        ),
        data: (b) {
          final points = b ?? 0;
          final next = nextReward(program.rewards, points);
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Il tuo saldo', style: theme.textTheme.titleMedium),
                Text(pointsText(points), style: theme.textTheme.headlineMedium),
                if (next != null)
                  Text('Ti mancano ${pointsText(next.pointsCost - points)} per «${next.name}»')
                else if (program.rewards.isNotEmpty)
                  const Text('Puoi riscattare un premio nel prossimo ordine'),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Rewards extends StatelessWidget {
  const _Rewards({required this.rewards, required this.balance});

  final List<Reward> rewards;
  final int? balance;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final r in rewards)
        Card(
          key: Key('reward-${r.id}'),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(r.name, style: Theme.of(context).textTheme.titleSmall),
                Text(pointsText(r.pointsCost)),
                if (balance != null) ...[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: rewardProgress(r, balance!),
                    semanticsLabel: 'Avanzamento verso ${r.name}',
                  ),
                  const SizedBox(height: 4),
                  Text(
                    balance! >= r.pointsCost
                        ? 'Raggiunto: puoi usarlo nel prossimo ordine'
                        : 'Ti mancano ${pointsText(r.pointsCost - balance!)}',
                  ),
                ],
              ],
            ),
          ),
        ),
    ],
  );
}

class _Movements extends ConsumerWidget {
  const _Movements();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final movements = ref.watch(loyaltyMovementsProvider);
    return movements.when(
      loading: () => const LoadingView(label: 'Caricamento dei movimenti'),
      error: (e, _) => ErrorView(
        compact: true,
        message: describeLoadError(e),
        onRetry: () => ref.invalidate(loyaltyMovementsProvider),
      ),
      data: (items) => items.isEmpty
          ? const EmptyView(
              compact: true,
              message: 'Ancora nessun movimento: i punti arrivano con il primo ordine completato',
            )
          : Card(
              child: Column(
                children: [
                  for (final m in items)
                    ListTile(
                      key: Key('movement-${m.id}'),
                      title: Text(movementText(m)),
                      subtitle: Text(formatRomeDate(m.createdAt)),
                      trailing: Text(
                        deltaText(m.delta),
                        semanticsLabel: m.delta > 0 ? 'più ${pointsText(m.delta)}' : 'meno ${pointsText(-m.delta)}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}
