import 'package:customer/auth/account_gate.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String? redirect(String location, SessionStatus status) =>
      accountRedirect(uri: Uri.parse(location), status: status);

  group('schermate riservate', () {
    test('elenco', () {
      for (final p in ['/checkout', '/orders', '/orders/abc', '/profile/delete']) {
        expect(requiresAccount(p), isTrue, reason: p);
      }
      for (final p in ['/', '/menu', '/profile', '/cart', '/ordersx', '/promo/x', '/login']) {
        expect(requiresAccount(p), isFalse, reason: p);
      }
    });

    test('ospite -> accesso con next', () {
      expect(redirect('/checkout', SessionStatus.guest), '/login?next=%2Fcheckout');
      expect(redirect('/orders/abc', SessionStatus.guest), '/login?next=%2Forders%2Fabc');
      expect(redirect('/profile/delete', SessionStatus.guest), '/login?next=%2Fprofile%2Fdelete');
      expect(redirect('/orders', SessionStatus.guest), '/login?next=%2Forders');
    });

    test('sessione in lettura -> splash con next', () {
      expect(redirect('/orders/abc', SessionStatus.loading), '/splash?next=%2Forders%2Fabc');
    });

    test('registrato: nessun redirect', () {
      for (final p in ['/checkout', '/orders', '/orders/abc', '/profile/delete']) {
        expect(redirect(p, SessionStatus.signedIn), isNull, reason: p);
      }
    });

    test('schermate libere: nessun redirect per nessuno', () {
      for (final s in SessionStatus.values) {
        for (final p in ['/', '/menu?location=x', '/profile', '/cart', '/verify', '/reset']) {
          expect(redirect(p, s), isNull, reason: '$p $s');
        }
      }
    });
  });

  group('registrato su accesso o registrazione', () {
    test('va a next se sicuro, altrimenti home', () {
      expect(redirect('/login?next=%2Fcheckout', SessionStatus.signedIn), '/checkout');
      expect(redirect('/signup?next=%2Forders%2Fabc', SessionStatus.signedIn), '/orders/abc');
      expect(redirect('/login', SessionStatus.signedIn), '/');
      expect(redirect('/login?next=https%3A%2F%2Fevil.example', SessionStatus.signedIn), '/');
    });

    test('ospite resta sulla pagina di accesso', () {
      expect(redirect('/login?next=%2Fcheckout', SessionStatus.guest), isNull);
      expect(redirect('/signup', SessionStatus.guest), isNull);
    });
  });

  test('safeNext', () {
    expect(safeNext('/checkout'), '/checkout');
    expect(safeNext('/menu?location=x'), '/menu?location=x');
    expect(safeNext(null), isNull);
    expect(safeNext(''), isNull);
    expect(safeNext('checkout'), isNull);
    expect(safeNext('//evil.example/x'), isNull);
    expect(safeNext('https://evil.example'), isNull);
    expect(safeNext('/x?u=https://evil'), isNull);
    expect(safeNext('/\\evil'), isNull);
    expect(safeNext('/login'), isNull);
    expect(safeNext('/login?next=/x'), isNull);
    expect(safeNext('/signup'), isNull);
    expect(safeNext('/verify'), isNull);
    expect(safeNext('/reset'), isNull);
    expect(safeNext('/splash'), isNull);
  });
}
