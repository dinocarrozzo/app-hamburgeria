import 'package:customer/loyalty/loyalty_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('LoyaltyProgram.fromJson: regola, categorie, premi ordinati', () {
    final p = LoyaltyProgram.fromJson({
      'rule': {'mode': 'per_euro', 'points_per_unit': 1, 'categories': null},
      'rewards': [
        {'id': 'b', 'name': 'Panino omaggio', 'points_cost': 100},
        {'id': 'a', 'name': 'Bibita omaggio', 'points_cost': 30},
      ],
    });
    expect(p.rule!.categories, isNull);
    expect(p.rewards.map((r) => r.id), ['a', 'b']);
    expect(LoyaltyProgram.fromJson({'rule': null, 'rewards': []}).rule, isNull);
    final s = LoyaltyRule.fromJson({'mode': 'per_item', 'points_per_unit': '0.5', 'categories': []});
    expect(s.pointsPerUnit, 0.5);
    expect(s.categories, isEmpty);
  });

  test('ruleText e categoriesText', () {
    expect(ruleText(const LoyaltyRule(mode: 'per_euro', pointsPerUnit: 1)), 'Ogni 1 € speso = 1 punto');
    expect(ruleText(const LoyaltyRule(mode: 'per_euro', pointsPerUnit: 2)), 'Ogni 1 € speso = 2 punti');
    expect(ruleText(const LoyaltyRule(mode: 'per_item', pointsPerUnit: 0.5)),
        'Ogni prodotto acquistato = 0,5 punti');
    expect(ruleText(null), isNull);
    expect(categoriesText(const LoyaltyRule(mode: 'per_euro', pointsPerUnit: 1)), 'Valido su tutti i prodotti');
    expect(categoriesText(const LoyaltyRule(mode: 'per_euro', pointsPerUnit: 1, categories: [])),
        'Al momento nessun prodotto accumula punti');
    expect(categoriesText(const LoyaltyRule(mode: 'per_euro', pointsPerUnit: 1, categories: ['Dolci', 'Patatine'])),
        'Valido su: Dolci, Patatine');
  });

  test('nextReward e rewardProgress (soglie)', () {
    const rewards = [
      Reward(id: 'a', name: 'Bibita', pointsCost: 30),
      Reward(id: 'b', name: 'Panino', pointsCost: 100),
    ];
    expect(nextReward(rewards, 0)!.id, 'a');
    expect(nextReward(rewards, 29)!.id, 'a');
    expect(nextReward(rewards, 30)!.id, 'b'); // a 30 la bibita è raggiunta
    expect(nextReward(rewards, 100), isNull);
    expect(rewardProgress(rewards[1], 50), 0.5);
    expect(rewardProgress(rewards[1], 150), 1);
  });

  test('movementText e deltaText', () {
    final at = DateTime.utc(2026, 12, 12, 23, 30); // 13/12 a Roma
    expect(movementText(LoyaltyMovement(id: '1', delta: 12, reason: 'order_earn', createdAt: at)),
        "Punti dall'ordine del 13/12");
    expect(movementText(LoyaltyMovement(id: '2', delta: -30, reason: 'reward_redeem', createdAt: at)),
        'Premio riscattato');
    expect(movementText(LoyaltyMovement(id: '3', delta: 30, reason: 'reward_refund', createdAt: at)),
        'Punti restituiti');
    expect(deltaText(12), '+12');
    expect(deltaText(-30), '-30');
    expect(pointsText(1), '1 punto');
    expect(pointsText(0), '0 punti');
  });
}
