/// Programma fedeltà per l'app (RPC `loyalty_program` di 0019, `loyalty_balance`, righe
/// di `loyalty_ledger`). I punti li decide il server; qui solo testi e anteprime.
library;

import '../core/rome_time.dart';

class LoyaltyRule {
  const LoyaltyRule({required this.mode, required this.pointsPerUnit, this.categories});

  /// `per_euro` o `per_item`.
  final String mode;
  final num pointsPerUnit;

  /// null = tutte le categorie; vuoto = nessuna categoria esiste più.
  final List<String>? categories;

  factory LoyaltyRule.fromJson(Map<String, dynamic> json) => LoyaltyRule(
        mode: json['mode'] as String,
        pointsPerUnit: json['points_per_unit'] is String
            ? num.parse(json['points_per_unit'] as String)
            : json['points_per_unit'] as num,
        categories: json['categories'] == null
            ? null
            : [for (final c in json['categories'] as List) c as String],
      );
}

class Reward {
  const Reward({required this.id, required this.name, required this.pointsCost});

  final String id;
  final String name;
  final int pointsCost;

  factory Reward.fromJson(Map<String, dynamic> json) => Reward(
        id: json['id'] as String,
        name: json['name'] as String,
        pointsCost: (json['points_cost'] as num).toInt(),
      );
}

class LoyaltyProgram {
  const LoyaltyProgram({this.rule, this.rewards = const []});

  /// null = nessuna regola attiva (non si accumulano punti).
  final LoyaltyRule? rule;

  /// Premi attivi, dal meno caro.
  final List<Reward> rewards;

  factory LoyaltyProgram.fromJson(Map<String, dynamic> json) => LoyaltyProgram(
        rule: json['rule'] == null ? null : LoyaltyRule.fromJson(Map<String, dynamic>.from(json['rule'] as Map)),
        rewards: [
          for (final r in (json['rewards'] as List? ?? const []))
            Reward.fromJson(Map<String, dynamic>.from(r as Map)),
        ]..sort((a, b) => a.pointsCost.compareTo(b.pointsCost)),
      );
}

class LoyaltyMovement {
  const LoyaltyMovement({required this.id, required this.delta, required this.reason, required this.createdAt});

  final String id;
  final int delta;

  /// `order_earn`, `reward_redeem`, `reward_refund`.
  final String reason;
  final DateTime createdAt;

  factory LoyaltyMovement.fromJson(Map<String, dynamic> json) => LoyaltyMovement(
        id: json['id'] as String,
        delta: (json['delta'] as num).toInt(),
        reason: json['reason'] as String,
        createdAt: DateTime.parse(json['created_at'] as String).toUtc(),
      );
}

String _points(num n) {
  final text = n == n.roundToDouble() ? n.toInt().toString() : n.toString().replaceAll('.', ',');
  return n == 1 ? '1 punto' : '$text punti';
}

/// «1 punto», «12 punti».
String pointsText(int n) => _points(n);

/// Come funziona: «Ogni 1 € speso = 1 punto», «Ogni prodotto acquistato = 2 punti».
/// Null senza regola attiva.
String? ruleText(LoyaltyRule? rule) {
  if (rule == null) return null;
  return switch (rule.mode) {
    'per_euro' => 'Ogni 1 € speso = ${_points(rule.pointsPerUnit)}',
    'per_item' => 'Ogni prodotto acquistato = ${_points(rule.pointsPerUnit)}',
    _ => 'Accumuli punti con ogni ordine',
  };
}

/// Su quali prodotti vale la regola.
String? categoriesText(LoyaltyRule? rule) {
  if (rule == null) return null;
  final c = rule.categories;
  if (c == null) return 'Valido su tutti i prodotti';
  if (c.isEmpty) return 'Al momento nessun prodotto accumula punti';
  return 'Valido su: ${c.join(', ')}';
}

/// Primo premio non ancora raggiungibile con [balance] punti (null se li raggiungi tutti
/// o non ci sono premi).
Reward? nextReward(List<Reward> rewards, int balance) {
  for (final r in rewards) {
    if (r.pointsCost > balance) return r;
  }
  return null;
}

/// Avanzamento verso un premio, 0..1.
double rewardProgress(Reward reward, int balance) =>
    reward.pointsCost <= 0 ? 1 : (balance / reward.pointsCost).clamp(0, 1).toDouble();

/// Descrizione di un movimento: «Punti dall'ordine del 12/12», «Premio riscattato»,
/// «Punti restituiti».
String movementText(LoyaltyMovement m) => switch (m.reason) {
      'order_earn' => "Punti dall'ordine del ${formatRomeDayMonth(m.createdAt)}",
      'reward_redeem' => 'Premio riscattato',
      'reward_refund' => 'Punti restituiti',
      _ => 'Movimento punti',
    };

/// «+12», «-50».
String deltaText(int delta) => delta > 0 ? '+$delta' : '$delta';
