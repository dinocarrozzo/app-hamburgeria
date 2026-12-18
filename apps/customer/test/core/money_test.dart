import 'package:customer/core/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parseCents da numeric (numero o stringa)', () {
    expect(parseCents(8), 800);
    expect(parseCents(12.5), 1250);
    expect(parseCents('1.10'), 110);
    expect(parseCents(0.1 + 0.2), 30);
    expect(parseOptionalCents(null), isNull);
    expect(() => parseCents('x'), throwsFormatException);
    expect(() => parseCents(null), throwsFormatException);
  });

  test('formatEuro', () {
    expect(formatEuro(850), '8,50 €');
    expect(formatEuro(1000), '10 €');
    expect(formatEuro(5), '0,05 €');
    expect(formatEuro(-150), '-1,50 €');
    expect(formatExtra(150), '+1,50 €');
  });

  test('euroSpeech', () {
    expect(euroSpeech(850), '8 euro e 50');
    expect(euroSpeech(1000), '10 euro');
    expect(euroSpeech(100), '1 euro');
    expect(euroSpeech(50), '50 centesimi');
    expect(euroSpeech(1), '1 centesimo');
    expect(euroSpeech(0), '0 centesimi');
  });
}
