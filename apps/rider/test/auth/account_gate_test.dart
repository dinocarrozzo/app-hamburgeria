import 'package:flutter_test/flutter_test.dart';
import 'package:rider/auth/account_gate.dart';
import 'package:rider/auth/rider_access.dart';

void main() {
  String? redirect(String location, SessionStatus s, [RiderAccessStatus a = RiderAccessStatus.loading]) =>
      riderRedirect(uri: Uri.parse(location), session: s, access: a);

  group('senza sessione', () {
    test('ogni schermata riservata porta all\'accesso, con ritorno', () {
      expect(redirect('/shift', SessionStatus.guest), '/login?next=%2Fshift');
      expect(redirect('/deliveries/abc', SessionStatus.guest), '/login?next=%2Fdeliveries%2Fabc');
      expect(redirect('/profile', SessionStatus.guest), '/login?next=%2Fprofile');
      expect(redirect('/notifications', SessionStatus.guest), '/login?next=%2Fnotifications');
      expect(redirect('/', SessionStatus.guest), '/login');
      expect(redirect(notRiderPath, SessionStatus.guest), '/login');
    });

    test('accesso, recupero e splash restano aperti', () {
      for (final p in ['/login', '/login?next=%2Fshift', '/reset', '/splash']) {
        expect(redirect(p, SessionStatus.guest), isNull, reason: p);
      }
    });

    test('sessione in lettura: le schermate riservate vanno allo splash che poi torna', () {
      expect(redirect('/deliveries', SessionStatus.loading), '/splash?next=%2Fdeliveries');
      expect(redirect('/splash', SessionStatus.loading), isNull);
    });
  });

  group('con sessione: il ruolo decide', () {
    test('rider: pagina iniziale «Turno»; resto libero', () {
      expect(redirect('/', SessionStatus.signedIn, RiderAccessStatus.ok), '/shift');
      for (final p in ['/shift', '/deliveries', '/deliveries/x', '/profile', '/notifications', '/reset']) {
        expect(redirect(p, SessionStatus.signedIn, RiderAccessStatus.ok), isNull, reason: p);
      }
    });

    test('rider su accesso o pagine di blocco: va a next se sicuro, altrimenti all\'inizio', () {
      expect(redirect('/login?next=%2Fdeliveries', SessionStatus.signedIn, RiderAccessStatus.ok), '/deliveries');
      expect(redirect('/login', SessionStatus.signedIn, RiderAccessStatus.ok), '/');
      expect(redirect('/login?next=https%3A%2F%2Fevil.example', SessionStatus.signedIn, RiderAccessStatus.ok), '/');
      expect(redirect(notRiderPath, SessionStatus.signedIn, RiderAccessStatus.ok), '/');
      expect(redirect(accessErrorPath, SessionStatus.signedIn, RiderAccessStatus.ok), '/');
    });

    test('account di un altro ruolo: SOLO la pagina «non abilitato», da qualsiasi schermata', () {
      for (final p in ['/', '/shift', '/deliveries', '/deliveries/x', '/profile', '/login', '/reset', '/splash', '/notifications']) {
        expect(redirect(p, SessionStatus.signedIn, RiderAccessStatus.notRider), notRiderPath, reason: p);
      }
      expect(redirect(notRiderPath, SessionStatus.signedIn, RiderAccessStatus.notRider), isNull);
    });

    test('profilo non letto: pagina con «Riprova»', () {
      expect(redirect('/shift', SessionStatus.signedIn, RiderAccessStatus.error), accessErrorPath);
      expect(redirect(accessErrorPath, SessionStatus.signedIn, RiderAccessStatus.error), isNull);
    });

    test('profilo in lettura: splash, ma il recupero della password resta aperto', () {
      expect(redirect('/deliveries', SessionStatus.signedIn, RiderAccessStatus.loading), '/splash?next=%2Fdeliveries');
      expect(redirect('/login', SessionStatus.signedIn, RiderAccessStatus.loading), '/splash');
      expect(redirect('/reset', SessionStatus.signedIn, RiderAccessStatus.loading), isNull);
      expect(redirect('/splash', SessionStatus.signedIn, RiderAccessStatus.loading), isNull);
    });
  });

  test('safeNext: solo percorsi interni, mai accesso, pagine di blocco o radice', () {
    expect(safeNext('/deliveries'), '/deliveries');
    expect(safeNext('/deliveries?notice=cancelled&order=x'), '/deliveries?notice=cancelled&order=x');
    for (final bad in [null, '', '/', '//evil.example', 'https://evil.example', '/a://b', r'/a\b', '/login', '/login?next=/x', '/splash', '/reset', notRiderPath, accessErrorPath, 'shift']) {
      expect(safeNext(bad), isNull, reason: '$bad');
    }
  });
}
