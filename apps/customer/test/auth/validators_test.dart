import 'package:customer/auth/validators.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('email', () {
    expect(validateEmail(''), "Inserisci l'email");
    expect(validateEmail('  '), "Inserisci l'email");
    expect(validateEmail('mario'), 'Email non valida');
    expect(validateEmail('mario@'), 'Email non valida');
    expect(validateEmail('mario@posta'), 'Email non valida');
    expect(validateEmail('ma rio@posta.it'), 'Email non valida');
    expect(validateEmail('mario@posta.it'), isNull);
    expect(validateEmail(' mario@posta.it '), isNull);
  });

  test('password nuova almeno 8 caratteri', () {
    expect(validatePassword(''), 'Inserisci la password');
    expect(validatePassword('1234567'), 'La password deve avere almeno 8 caratteri');
    expect(validatePassword('12345678'), isNull);
    expect(validatePasswordPresent(''), 'Inserisci la password');
    expect(validatePasswordPresent('1'), isNull);
  });

  test('nome 1..100 caratteri ripuliti', () {
    expect(validateFullName(''), 'Inserisci nome e cognome');
    expect(validateFullName(' \u200B '), 'Inserisci nome e cognome');
    expect(validateFullName('A'), isNull);
    expect(validateFullName('a' * 100), isNull);
    expect(validateFullName('a' * 101), 'Massimo 100 caratteri');
    expect(validateFullName('  ${'a' * 100}  '), isNull);
  });

  test('telefono', () {
    expect(validatePhone(''), 'Inserisci il numero di telefono');
    expect(validatePhone('12345'), isNotNull);
    expect(validatePhone('123456'), isNull);
    expect(validatePhone('+39 333 1234567'), isNull);
    expect(validatePhone('333-1234567'), isNotNull);
    expect(validatePhone('39+3331234'), isNotNull);
    expect(validatePhone('1 2 3 4 5'), isNotNull, reason: 'meno di 6 cifre');
    expect(validatePhone('+${'1' * 20}'), isNull);
    expect(validatePhone('1' * 21), isNotNull);
    expect(validatePhone('abc123456'), isNotNull);
  });

  test('codice di 6 cifre', () {
    expect(validateCode('12345'), 'Il codice ha 6 cifre');
    expect(validateCode('1234567'), 'Il codice ha 6 cifre');
    expect(validateCode('12a456'), 'Il codice ha 6 cifre');
    expect(validateCode('123456'), isNull);
  });

  test('cleanText', () {
    expect(cleanText('\u200B Mario Rossi \uFEFF'), 'Mario Rossi');
  });
}
