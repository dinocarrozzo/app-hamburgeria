import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/role_provider.dart';
import '../menu/menu_dialogs.dart' show confirmMenuAction;
import '../menu/menu_models.dart' show Category;
import 'loyalty_dialogs.dart';
import 'loyalty_models.dart';
import 'loyalty_repository.dart';
import 'loyalty_rule_form.dart';

/// Sezione "Fedeltà" (registrata in `main.dart`). Solo admin: per gli altri profili
/// nessun controllo, solo "Non autorizzato".
class LoyaltyPage extends ConsumerWidget {
  const LoyaltyPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider).value;
    if (profile == null) return const Center(child: CircularProgressIndicator());
    if (profile.role != AppRole.admin) return const Center(child: Text('Non autorizzato'));
    return LoyaltyView(key: ValueKey(profile.id));
  }
}

class LoyaltyView extends ConsumerStatefulWidget {
  const LoyaltyView({super.key});

  @override
  ConsumerState<LoyaltyView> createState() => _LoyaltyViewState();
}

class _LoyaltyViewState extends ConsumerState<LoyaltyView> {
  late final LoyaltyRepository _repo;
  bool _loading = true;
  bool _loadError = false;
  bool _busy = false;
  LoyaltyRule? _rule;
  List<Category> _categories = const [];
  List<Reward> _rewards = const [];

  @override
  void initState() {
    super.initState();
    _repo = ref.read(loyaltyRepositoryProvider);
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = false;
    });
    try {
      final results = await Future.wait<Object?>([_repo.activeRule(), _repo.categories(), _repo.rewards()]);
      if (!mounted) return;
      setState(() {
        _rule = results[0] as LoyaltyRule?;
        _categories = results[1] as List<Category>;
        _rewards = results[2] as List<Reward>;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = true;
      });
    }
  }

  /// Ricarica solo la regola: i premi e il resto restano com'erano.
  Future<void> _reloadRule() async {
    try {
      final rule = await _repo.activeRule();
      if (mounted) setState(() => _rule = rule);
    } catch (_) {
      if (mounted) _snack('Impossibile aggiornare la regola. Riprova.');
    }
  }

  /// Ricarica solo i premi: il modulo della regola non viene toccato (modifiche non
  /// salvate comprese).
  Future<void> _reloadRewards() async {
    try {
      final rewards = await _repo.rewards();
      if (mounted) setState(() => _rewards = rewards);
    } catch (_) {
      if (mounted) _snack('Impossibile aggiornare i premi. Riprova.');
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _saveRule(LoyaltyRule rule) async {
    if (_busy) return false;
    setState(() => _busy = true);
    try {
      final savedId = await _repo.saveRule(rule);
      // Da qui la regola ha un id: anche se la ricarica fallisce, un nuovo salvataggio è un update.
      if (mounted) {
        setState(() => _rule = LoyaltyRule(
            id: savedId,
            mode: rule.mode,
            pointsPerUnit: rule.pointsPerUnit,
            categoryIds: rule.categoryIds,
            active: rule.active));
        _snack('Regola salvata');
      }
      await _reloadRule();
      return true;
    } catch (e) {
      if (mounted) _snack(describeLoyaltyError(e));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Un'azione sui premi alla volta; poi si ricaricano solo i premi.
  Future<void> _runReward(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) _snack(describeLoyaltyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
      await _reloadRewards();
    }
  }

  Future<void> _editReward([Reward? existing]) async {
    final reward = await RewardDialog.show(context, existing: existing);
    if (reward == null || !mounted) return;
    await _runReward(() => _repo.saveReward(reward));
  }

  Future<void> _deleteReward(Reward reward) async {
    final ok = await confirmMenuAction(context,
        title: 'Eliminare il premio "${reward.name}"?', yes: 'Elimina');
    if (!ok || !mounted) return;
    await _runReward(() => _repo.deleteReward(reward.id!));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_loadError) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Impossibile caricare la fedeltà'),
            const SizedBox(height: 8),
            FilledButton(onPressed: _load, child: const Text('Riprova')),
          ],
        ),
      );
    }
    final text = Theme.of(context).textTheme;
    final rule = _rule;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Fedeltà', style: text.headlineMedium?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        if (rule == null || !rule.active)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('Nessuna regola attiva — i clienti non accumulano punti',
                key: const ValueKey('no-active-rule'),
                style: text.titleMedium?.copyWith(color: Theme.of(context).colorScheme.error)),
          ),
        // La chiave cambia solo con l'identità della riga: ricaricare la regola dopo un
        // salvataggio o i premi non cancella le modifiche non salvate.
        LoyaltyRuleForm(
          key: ValueKey('rule-form-${rule?.id ?? 'new'}'),
          rule: rule,
          categories: _categories,
          onSave: _saveRule,
          busy: _busy,
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(child: Text('Premi', style: text.headlineSmall?.copyWith(fontWeight: FontWeight.bold))),
            FilledButton.icon(
              key: const ValueKey('add-reward'),
              onPressed: _busy ? null : () => _editReward(),
              icon: const Icon(Icons.add),
              label: const Text('Nuovo premio'),
            ),
          ],
        ),
        if (_rewards.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Nessun premio')),
        for (final r in _rewards) _rewardTile(r),
      ],
    );
  }

  Widget _rewardTile(Reward r) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: ValueKey('reward-${r.id}'),
      child: ListTile(
        title: Text(r.name),
        subtitle: Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('${r.pointsCost} punti'),
            Chip(
              label: Text(r.active ? 'Attivo' : 'Non attivo'),
              backgroundColor: r.active ? scheme.primaryContainer : scheme.surfaceContainerHighest,
            ),
          ],
        ),
        trailing: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Semantics(
              label: '${r.name}: ${r.active ? 'attivo' : 'non attivo'}',
              child: Switch(
                key: ValueKey('reward-active-${r.id}'),
                value: r.active,
                onChanged: _busy ? null : (v) => _runReward(() => _repo.saveReward(r.copyWith(active: v))),
              ),
            ),
            IconButton(
              key: ValueKey('edit-reward-${r.id}'),
              tooltip: 'Modifica',
              onPressed: _busy ? null : () => _editReward(r),
              icon: const Icon(Icons.edit),
            ),
            IconButton(
              key: ValueKey('delete-reward-${r.id}'),
              tooltip: 'Elimina',
              onPressed: _busy ? null : () => _deleteReward(r),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
      ),
    );
  }
}
