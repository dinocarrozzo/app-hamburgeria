/// Modelli della fedeltà (tabelle `loyalty_rules` e `rewards`) e validazione dei valori.
library;

enum LoyaltyMode {
  perEuro('per_euro', 'Punti per euro speso'),
  perItem('per_item', 'Punti per panino ordinato');

  const LoyaltyMode(this.db, this.label);

  final String db;
  final String label;

  static LoyaltyMode fromDb(String value) => values.firstWhere(
        (m) => m.db == value,
        orElse: () => throw FormatException('Modalità non valida: $value'),
      );
}

double _parseNum(Object? value) => switch (value) {
      num v => v.toDouble(),
      String v => double.tryParse(v.trim()) ?? (throw FormatException('Numero non valido: $v')),
      _ => throw FormatException('Numero non valido: $value'),
    };

/// Regola di accredito. Al massimo una è attiva (indice univoco lato database).
/// [categoryIds] `null` = tutte le categorie; mai una lista vuota (il database la rifiuta).
class LoyaltyRule {
  const LoyaltyRule({
    this.id,
    required this.mode,
    required this.pointsPerUnit,
    this.categoryIds,
    required this.active,
  });

  final String? id;
  final LoyaltyMode mode;
  final double pointsPerUnit;
  final List<String>? categoryIds;
  final bool active;

  factory LoyaltyRule.fromJson(Map<String, dynamic> json) {
    final ids = json['category_ids'];
    return LoyaltyRule(
      id: json['id'] as String?,
      mode: LoyaltyMode.fromDb(json['mode'] as String),
      pointsPerUnit: _parseNum(json['points_per_unit']),
      categoryIds: ids == null ? null : [for (final c in ids as List) c as String],
      active: json['active'] == true,
    );
  }

  /// Riga da scrivere (senza id). Lista di categorie vuota -> errore di programmazione.
  Map<String, dynamic> toRow() {
    final ids = categoryIds;
    if (ids != null && ids.isEmpty) {
      throw StateError('category_ids vuoto: usare null per "tutte le categorie"');
    }
    return {
      'mode': mode.db,
      'points_per_unit': pointsPerUnit,
      'category_ids': ids,
      'active': active,
    };
  }
}

class Reward {
  const Reward({this.id, required this.name, required this.pointsCost, required this.active});

  final String? id;
  final String name;
  final int pointsCost;
  final bool active;

  factory Reward.fromJson(Map<String, dynamic> json) => Reward(
        id: json['id'] as String?,
        name: json['name'] as String,
        pointsCost: (json['points_cost'] as num).toInt(),
        active: json['active'] == true,
      );

  Map<String, dynamic> toRow() => {'name': name.trim(), 'points_cost': pointsCost, 'active': active};

  Reward copyWith({String? name, int? pointsCost, bool? active}) => Reward(
        id: id,
        name: name ?? this.name,
        pointsCost: pointsCost ?? this.pointsCost,
        active: active ?? this.active,
      );
}

/// Punti per unità inseriti a mano: "5", "1,5", "0.25" (virgola o punto, al massimo 2
/// decimali, 0 < x ≤ 1000). Niente notazione scientifica né separatori. Null se non valido.
double? parsePoints(String input) {
  final m = RegExp(r'^(\d{1,4})(?:[.,](\d{1,2}))?$').firstMatch(input.trim());
  if (m == null) return null;
  final hundredths = int.parse(m.group(1)!) * 100 + int.parse((m.group(2) ?? '0').padRight(2, '0'));
  if (hundredths <= 0 || hundredths > 100000) return null;
  return hundredths / 100;
}

/// Costo in punti di un premio: intero 1…1.000.000 (zeri iniziali ammessi, niente decimali).
int? parsePointsCost(String input) {
  final t = input.trim();
  if (!RegExp(r'^\d{1,9}$').hasMatch(t)) return null;
  final v = int.parse(t);
  return v >= 1 && v <= 1000000 ? v : null;
}

/// Nome del premio dopo il trim: 1…100 caratteri. Messaggio d'errore o null.
String? rewardNameError(String input) {
  final n = input.trim().runes.length;
  if (n == 0) return 'Obbligatorio';
  if (n > 100) return 'Massimo 100 caratteri';
  return null;
}

/// "1", "1,5", "0,25" (virgola decimale, senza zeri inutili).
String formatPoints(double v) {
  final cents = (v * 100).round();
  final whole = cents ~/ 100;
  final frac = cents % 100;
  if (frac == 0) return '$whole';
  final f = frac.toString().padLeft(2, '0');
  return '$whole,${f.endsWith('0') ? f.substring(0, 1) : f}';
}

/// Anteprima della regola: "Ogni 1 € speso = 1 punto" / "Ogni panino ordinato = 5 punti".
String rulePreview(LoyaltyMode mode, double points) {
  final unit = mode == LoyaltyMode.perEuro ? '1 € speso' : 'panino ordinato';
  return 'Ogni $unit = ${formatPoints(points)} ${points == 1 ? 'punto' : 'punti'}';
}
