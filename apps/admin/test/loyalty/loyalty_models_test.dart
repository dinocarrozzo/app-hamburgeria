import 'package:admin/loyalty/loyalty_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parsePoints', () {
    const valid = {
      '1': 1.0,
      '5': 5.0,
      '1,5': 1.5,
      '1.5': 1.5,
      '0,01': 0.01,
      '0.25': 0.25,
      '0.1': 0.1,
      '12.50': 12.5,
      ' 3 ': 3.0,
      '007': 7.0,
      '1000': 1000.0,
      '1000.00': 1000.0,
      '999,99': 999.99,
    };
    valid.forEach((input, expected) {
      test('"$input" -> $expected', () => expect(parsePoints(input), expected));
    });

    const invalid = [
      '', ' ', '0', '0,00', '0.0', '-1', '-0,5', '+1', '1e3', '1E3', '1.005', '1,005', '1000,01',
      '1000.01', '1001', '10000', '99999', 'abc', '1,', '.5', ',5', '1.2.3', '1 000', '1,000.5',
      '١', 'NaN', 'Infinity',
    ];
    for (final input in invalid) {
      test('"$input" -> null', () => expect(parsePoints(input), isNull));
    }
  });

  group('parsePointsCost', () {
    const valid = {'1': 1, '50': 50, '007': 7, '1000000': 1000000, ' 12 ': 12, '0001': 1};
    valid.forEach((input, expected) {
      test('"$input" -> $expected', () => expect(parsePointsCost(input), expected));
    });
    for (final input in ['', '0', '000', '-5', '1000001', '99999999', '1.5', '1,5', '1e3', 'abc', '1 0', '9999999999']) {
      test('"$input" -> null', () => expect(parsePointsCost(input), isNull));
    }
  });

  test('rewardNameError: 1..100 dopo il trim', () {
    expect(rewardNameError(''), 'Obbligatorio');
    expect(rewardNameError('   '), 'Obbligatorio');
    expect(rewardNameError(' \t'), 'Obbligatorio');
    expect(rewardNameError('a'), isNull);
    expect(rewardNameError('  ${'a' * 100}  '), isNull);
    expect(rewardNameError('a' * 101), 'Massimo 100 caratteri');
    expect(rewardNameError('🍔' * 100), isNull, reason: 'conta i caratteri, non le unità UTF-16');
  });

  test('anteprima della regola', () {
    expect(rulePreview(LoyaltyMode.perEuro, 1), 'Ogni 1 € speso = 1 punto');
    expect(rulePreview(LoyaltyMode.perItem, 5), 'Ogni panino ordinato = 5 punti');
    expect(rulePreview(LoyaltyMode.perEuro, 1.5), 'Ogni 1 € speso = 1,5 punti');
    expect(rulePreview(LoyaltyMode.perEuro, 0.25), 'Ogni 1 € speso = 0,25 punti');
    expect(rulePreview(LoyaltyMode.perItem, 1000), 'Ogni panino ordinato = 1000 punti');
  });

  group('LoyaltyRule', () {
    test('fromJson / toRow (numeric come stringa o numero, null = tutte)', () {
      final r = LoyaltyRule.fromJson({
        'id': 'r1',
        'mode': 'per_item',
        'points_per_unit': '2.5',
        'category_ids': ['c1', 'c2'],
        'active': true,
      });
      expect(r.mode, LoyaltyMode.perItem);
      expect(r.pointsPerUnit, 2.5);
      expect(r.toRow(), {'mode': 'per_item', 'points_per_unit': 2.5, 'category_ids': ['c1', 'c2'], 'active': true});
      final all = LoyaltyRule.fromJson(
          {'id': 'r2', 'mode': 'per_euro', 'points_per_unit': 1, 'category_ids': null, 'active': false});
      expect(all.categoryIds, isNull);
      expect(all.toRow()['category_ids'], isNull);
    });

    test('toRow rifiuta una lista di categorie vuota (mai inviata al database)', () {
      const r = LoyaltyRule(mode: LoyaltyMode.perEuro, pointsPerUnit: 1, categoryIds: [], active: true);
      expect(r.toRow, throwsStateError);
    });

    test('modalità sconosciuta -> FormatException', () {
      expect(() => LoyaltyRule.fromJson({'mode': 'x', 'points_per_unit': 1, 'active': true}),
          throwsFormatException);
    });
  });

  test('Reward: toRow con nome ripulito, copyWith', () {
    const r = Reward(id: 'a', name: '  Bibita ', pointsCost: 50, active: true);
    expect(r.toRow(), {'name': 'Bibita', 'points_cost': 50, 'active': true});
    expect(r.copyWith(active: false).active, isFalse);
    expect(Reward.fromJson({'id': 'a', 'name': 'x', 'points_cost': 50, 'active': false}).active, isFalse);
  });
}
